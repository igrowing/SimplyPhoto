package com.simplytools.simplyphoto

import android.Manifest.permission
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

private const val MEDIA_REQUEST = 4101
private const val SETTINGS_REQUEST = 4102

/** Reports and asks for permissions. What they mean is decided in Dart (`AccessState`). */
class AccessChannel(private val context: Context, messenger: BinaryMessenger, private val activity: Activity?) {
    private var waiting: MethodChannel.Result? = null
    private var askedAt = 0L

    init {
        MethodChannel(messenger, "simplyphoto/access").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "state" -> result.success(state())
            "requestMedia" -> start(result) { activity ->
                askedAt = System.nanoTime()
                activity.requestPermissions(mediaPermissions(), MEDIA_REQUEST)
            }
            "openAllFiles" -> start(result, ::openAllFiles)
            else -> result.notImplemented()
        }
    }

    private fun start(result: MethodChannel.Result, action: (Activity) -> Unit) {
        if (activity == null) {
            result.error("hidden", "There is no screen to ask on", null)
            return
        }
        if (waiting != null) {
            result.error("busy", "A permission is being asked for already", null)
            return
        }
        waiting = result
        action(activity)
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != MEDIA_REQUEST) return
        // The system refuses at once, without a question, after the user refused twice. Its settings page is then
        // the only way.
        val unasked = System.nanoTime() - askedAt < 400_000_000L
        if (activity != null && unasked && !anyMediaGranted()) {
            open(activity, Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri()))
        } else {
            finish()
        }
    }

    fun onActivityResult(requestCode: Int) {
        if (requestCode == SETTINGS_REQUEST) finish()
    }

    private fun finish() {
        waiting?.success(state())
        waiting = null
    }

    private fun packageUri() = Uri.fromParts("package", context.packageName, null)

    private fun openAllFiles(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return finish()
        try {
            open(activity, Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, packageUri()))
        } catch (_: ActivityNotFoundException) {
            // Some phones have only the page that lists all apps.
            open(activity, Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
        }
    }

    @Suppress("DEPRECATION") // FlutterActivity is no ComponentActivity, so there is no other way.
    private fun open(activity: Activity, intent: Intent) = activity.startActivityForResult(intent, SETTINGS_REQUEST)

    private fun mediaPermissions(): Array<String> = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> arrayOf(
            permission.READ_MEDIA_IMAGES, permission.READ_MEDIA_VIDEO,
            permission.READ_MEDIA_VISUAL_USER_SELECTED, permission.ACCESS_MEDIA_LOCATION,
        )
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ->
            arrayOf(permission.READ_MEDIA_IMAGES, permission.READ_MEDIA_VIDEO, permission.ACCESS_MEDIA_LOCATION)
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
            arrayOf(permission.READ_EXTERNAL_STORAGE, permission.ACCESS_MEDIA_LOCATION)
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> arrayOf(
            permission.READ_EXTERNAL_STORAGE, permission.WRITE_EXTERNAL_STORAGE, permission.ACCESS_MEDIA_LOCATION,
        )
        else -> arrayOf(permission.READ_EXTERNAL_STORAGE, permission.WRITE_EXTERNAL_STORAGE)
    }

    private fun granted(name: String) = context.checkSelfPermission(name) == PackageManager.PERMISSION_GRANTED

    private fun anyMediaGranted() = mediaPermissions().any { it != permission.ACCESS_MEDIA_LOCATION && granted(it) }

    private fun state(): Map<String, Any> {
        val sdk = Build.VERSION.SDK_INT
        return mapOf(
            "sdk" to sdk,
            "storage" to (sdk < 33 && granted(permission.READ_EXTERNAL_STORAGE)),
            "images" to (sdk >= 33 && granted(permission.READ_MEDIA_IMAGES)),
            "videos" to (sdk >= 33 && granted(permission.READ_MEDIA_VIDEO)),
            "selectedOnly" to (sdk >= 34 && granted(permission.READ_MEDIA_VISUAL_USER_SELECTED)),
            "allFiles" to (sdk >= 30 && Environment.isExternalStorageManager()),
        )
    }
}
