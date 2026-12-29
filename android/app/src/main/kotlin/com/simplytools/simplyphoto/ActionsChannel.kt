package com.simplytools.simplyphoto

import android.app.Activity
import android.app.WallpaperManager
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ComponentName
import android.content.Intent
import android.graphics.Rect
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Parcel
import android.provider.DocumentsContract
import android.provider.Settings
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * How large the request for the share list may be, in bytes. It holds each photo twice. Above about 500 KB the system
 * does not open the list, and does not say so.
 */
private const val MAX_INTENT = 400_000

/** The system can hand over only [possible] photos at once (BAK-19). */
class TooManyPhotos(val possible: Int) : Exception()

/** Fails with [TooManyPhotos] if the system cannot pass on [intent], which holds [count] photos. */
fun checkSize(intent: Intent, count: Int) {
    val parcel = Parcel.obtain()
    val size = try {
        intent.writeToParcel(parcel, 0)
        parcel.dataSize()
    } finally {
        parcel.recycle()
    }
    // Rounded down, as some addresses are longer than others.
    if (size > MAX_INTENT) throw TooManyPhotos((count.toLong() * MAX_INTENT / size).toInt() / 100 * 100)
}

/** Hands a photo to other apps and to the system: share, edit, wallpaper, screen saver. */
class ActionsChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val audio get() = activity.getSystemService(AudioManager::class.java)

    init {
        MethodChannel(messenger, "simplyphoto/actions").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        // Whatever goes wrong is reported to Dart, which logs and shows it.
        fun answer(work: () -> Any?) = runCatching(work).fold(
            { result.success(if (it is Unit) null else it) },
            { result.error(it.javaClass.simpleName, "The action failed", (it as? TooManyPhotos)?.possible) },
        )
        when (call.method) {
            "share" -> answer {
                share(call.argument<List<String>>("uris")!!.map(Uri::parse), call.argument<String>("mimeType")!!)
            }
            "shareText" -> answer {
                val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text")!!)
                    .putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject")!!)
                activity.startActivity(Intent.createChooser(send, null))
            }
            "edit" -> answer { edit(uriOf(call), call.argument<String>("mimeType")!!) }
            "keepScreenOn" -> answer { keepScreenOn(call.arguments as Boolean) }
            "volume" -> answer { volume() }
            "setVolume" -> answer { setVolume(call.arguments as Double) }
            "view" -> answer { view(Uri.parse(call.arguments as String)) }
            "hasFileManager" -> answer { hasFileManager() }
            "openFolder" -> answer {
                openFolder(call.argument<String>("volume")!!, call.argument<String>("path")!!)
            }
            "hasScreenSaver" -> answer { dreamSettings().resolveActivity(activity.packageManager) != null }
            "setScreenSaver" -> answer {
                PhotoDream.choose(activity, uriOf(call))
                activity.startActivity(dreamSettings())
            }
            "screenSaverPhoto" -> answer { PhotoDream.chosen(activity) }
            "clearScreenSaver" -> answer { PhotoDream.choose(activity, null) }
            "setWallpaper" -> worker.execute {
                val done = runCatching { setWallpaper(call) }
                main.post {
                    done.fold({ result.success(null) }, { result.error(it.javaClass.simpleName, "No wallpaper", null) })
                }
            }
            else -> result.notImplemented()
        }
    }

    /** The steps of the media volume. On some phones it cannot be switched off. */
    private fun volumeSteps() = audio.getStreamMinVolume(AudioManager.STREAM_MUSIC)..
        audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)

    private fun volume(): Double {
        val steps = volumeSteps()
        return (audio.getStreamVolume(AudioManager.STREAM_MUSIC) - steps.first).toDouble() / (steps.last - steps.first)
    }

    private fun setVolume(volume: Double) {
        val steps = volumeSteps()
        val step = steps.first + (volume * (steps.last - steps.first)).roundToInt()
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, step.coerceIn(steps), 0)
    }

    private fun uriOf(call: MethodCall) = Uri.parse(call.argument<String>("uri")!!)

    private fun dreamSettings() = Intent(Settings.ACTION_DREAM_SETTINGS)

    /** Fails with [TooManyPhotos] if the system cannot pass on so many. */
    private fun share(uris: List<Uri>, mimeType: String) {
        val send = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris.first())
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
        }
        send.setType(mimeType).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri(null, uris.first())
            .apply { for (uri in uris.drop(1)) addItem(ClipData.Item(uri)) }
        val chooser = othersOf(send)
        checkSize(chooser, uris.size)
        activity.startActivity(chooser)
    }

    /** The list of apps for [intent], without this one, which can do some of that too (25.1). */
    private fun othersOf(intent: Intent): Intent = Intent.createChooser(intent, null)
        .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(activity, MainActivity::class.java)))

    private fun hasOthers(intent: Intent) =
        activity.packageManager.queryIntentActivities(intent, 0).any { it.activityInfo.packageName != activity.packageName }

    /** False if no app can edit the photo. */
    private fun edit(uri: Uri, mimeType: String): Boolean {
        val edit = Intent(Intent.ACTION_EDIT).setDataAndType(uri, mimeType)
        if (!hasOthers(edit)) return false
        val read = Intent.FLAG_GRANT_READ_URI_PERMISSION
        try {
            edit.flags = read or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            activity.startActivity(othersOf(edit))
        } catch (_: SecurityException) {
            // Without all-files access the app cannot pass on the right to write. The editor then saves a copy.
            edit.flags = read
            activity.startActivity(othersOf(edit))
        }
        return true
    }

    /** Opens a position or a page. False if no app can. */
    private fun view(address: Uri): Boolean {
        val view = Intent(Intent.ACTION_VIEW, address)
        // This app shows positions too, but was asked for another one.
        val isPosition = address.scheme == "geo"
        if (isPosition && !hasOthers(view)) return false
        return try {
            activity.startActivity(if (isPosition) othersOf(view) else view)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    /** Asks for the files of a folder. The system names its storages by "primary" or the number of the card. */
    private fun folderView(volume: String, path: String): Intent {
        val storage = if (volume == "primary") volume else volume.uppercase(Locale.ROOT)
        val folder = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "$storage:$path")
        return Intent(Intent.ACTION_VIEW).setDataAndType(folder, DocumentsContract.Document.MIME_TYPE_DIR)
    }

    private fun hasFileManager() = hasOthers(folderView("primary", ""))

    /** False if no app can show the folder. */
    private fun openFolder(volume: String, path: String): Boolean {
        val view = folderView(volume, path)
        if (!hasFileManager()) return false
        // This app opens folders too, but was asked for another one.
        activity.startActivity(othersOf(view))
        return true
    }

    private fun keepScreenOn(on: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (on) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }

    private fun setWallpaper(call: MethodCall) {
        val manager = WallpaperManager.getInstance(activity)
        if (!manager.isWallpaperSupported || !manager.isSetWallpaperAllowed) throw IOException("Not allowed")
        val (left, top, right, bottom) = call.argument<List<Double>>("part")!!
        val pixels = call.argument<Int>("width")!!
        val bitmap = decodeUpright(
            activity, uriOf(call),
            crop = { width, height ->
                val x = min((left * width).toInt(), width - 1)
                val y = min((top * height).toInt(), height - 1)
                Rect(x, y, min(width, max(x + 1, (right * width).toInt())), min(height, max(y + 1, (bottom * height).toInt())))
            },
        ) { width, _ -> min(1.0, pixels / ((right - left) * width)) }
        val which = (if (call.argument<Boolean>("home")!!) WallpaperManager.FLAG_SYSTEM else 0) or
            (if (call.argument<Boolean>("lock")!!) WallpaperManager.FLAG_LOCK else 0)
        if (manager.setBitmap(bitmap, null, false, which) == 0) throw IOException("Refused")
    }

    fun dispose() = worker.shutdown()
}
