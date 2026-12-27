package com.simplytools.simplyphoto

import android.app.ActivityManager
import android.app.Application
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import org.json.JSONObject

private const val MOST_REPORTS = 5
private const val MOST_CAUSES = 5
private const val MOST_FRAMES = 60

/** Keeps a report when an error ends the app, also while there is no screen (STA-6). */
class SimplyPhotoApp : Application() {
    override fun onCreate() {
        super.onCreate()
        val system = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            // Nothing may keep the system from ending the app.
            runCatching { save(error) }
            system?.uncaughtException(thread, error)
        }
    }

    /** In the form that `ProblemReport` in photo_core reads. */
    private fun save(error: Throwable) {
        val folder = reportFolder(this).apply { mkdirs() }
        // The app may end again and again before its Dart side can look after the reports.
        folder.listFiles { file -> file.name.endsWith(".json") }?.sortedBy { it.name }?.dropLast(MOST_REPORTS - 1)
            ?.forEach { it.delete() }
        val time = System.currentTimeMillis()
        val report = JSONObject(phone(this)).put("version", 1).put("time", time).put("kind", "crash")
            .put("error", describe(error)).put("trace", traceOf(error))
        File(folder, "$time.json").writeText(report.toString())
    }

    /** Messages often quote a file, a position or a query. Only those that tell about the code are taken. */
    private fun describe(error: Throwable): String {
        val isSafe = error is NullPointerException || error is ClassCastException ||
            error is IndexOutOfBoundsException || error is OutOfMemoryError
        return listOfNotNull(error.javaClass.name, error.message.takeIf { isSafe }).joinToString(": ")
    }

    private fun traceOf(error: Throwable): String =
        generateSequence(error) { it.cause }.take(MOST_CAUSES).withIndex().joinToString("\n") { (index, cause) ->
            val frames = cause.stackTrace.take(MOST_FRAMES).map { "at $it" }
            (if (index == 0) frames else listOf("Caused by: ${describe(cause)}") + frames).joinToString("\n")
        }
}

private fun reportFolder(context: Context) = File(context.noBackupFilesDir, "reports")

/** What every report says about the app and the phone. */
private fun phone(context: Context): Map<String, String> {
    val app = context.packageManager.getPackageInfo(context.packageName, 0)
    return mapOf(
        "app" to "${app.versionName} (${app.longVersionCode})",
        "system" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
        "phone" to "${Build.MANUFACTURER} ${Build.MODEL}",
    )
}

/** Tells Dart where the reports are, and how the app ended before. No permission is needed for that (STA-7). */
class ProblemsChannel(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    init {
        MethodChannel(messenger, "simplyphoto/problems").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        val work: () -> Any = when (call.method) {
            "phone" -> { { phone(context) + ("folder" to reportFolder(context).path) } }
            "exits" -> {
                val after = (call.arguments as Number).toLong()
                ({ if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) exits(after) else emptyList<Any>() })
            }
            else -> return result.notImplemented()
        }
        worker.execute {
            val answer = runCatching(work)
            main.post {
                answer.fold({ result.success(it) }, { result.error(it.javaClass.simpleName, "No answer", null) })
            }
        }
    }

    /** Ends that [SimplyPhotoApp] cannot notice: a crash in machine code, and an app that did not react. */
    @RequiresApi(Build.VERSION_CODES.R)
    private fun exits(after: Long): List<Map<String, Any?>> =
        context.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(null, 0, 0)
            .filter { it.timestamp > after }
            .mapNotNull { exit ->
                val kind = when (exit.reason) {
                    ApplicationExitInfo.REASON_CRASH_NATIVE -> "native"
                    ApplicationExitInfo.REASON_ANR -> "notResponding"
                    else -> return@mapNotNull null
                }
                mapOf(
                    "time" to exit.timestamp,
                    "kind" to kind,
                    "description" to exit.description,
                    "trace" to runCatching { exit.traceInputStream?.use { it.readBytes() } }.getOrNull(),
                )
            }

    fun dispose() = worker.shutdown()
}
