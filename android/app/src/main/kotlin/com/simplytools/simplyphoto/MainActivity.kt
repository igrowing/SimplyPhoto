package com.simplytools.simplyphoto

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** A screen of the app with what its Dart side needs. */
abstract class LibraryActivity : FlutterActivity() {
    protected var library: LibraryChannels? = null
        private set
    private var actions: ActionsChannel? = null
    private var places: PlacesChannel? = null
    private var pinning: PinningChannel? = null
    private var requests: RequestsChannel? = null
    private var videos: VideoChannel? = null

    /** The one that opened this screen anew, not the memory of an earlier one. */
    private var request: Intent? = null

    protected abstract val isApp: Boolean

    override fun onCreate(savedInstanceState: Bundle?) {
        val isOld = savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        request = if (isOld && isApp) null else intent
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        library = LibraryChannels(applicationContext, messenger, this)
        actions = ActionsChannel(this, messenger)
        places = PlacesChannel(this, messenger)
        pinning = PinningChannel(this, messenger)
        videos = VideoChannel(applicationContext, messenger, flutterEngine.renderer)
        requests = RequestsChannel(this, messenger, isApp).also { channel -> request?.let(channel::receive) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        library?.dispose()
        library = null
        actions?.dispose()
        actions = null
        places?.dispose()
        places = null
        pinning?.dispose()
        pinning = null
        requests?.dispose()
        requests = null
        videos?.dispose()
        videos = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Pages in the app are not opened by addresses of other apps. */
    override fun shouldHandleDeeplinking() = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        requests?.receive(intent)
    }

    override fun onResume() {
        super.onResume()
        pinning?.onResume()
    }

    override fun onPause() {
        pinning?.onPause()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        pinning?.tell()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        library?.access?.onPermissionResult(requestCode)
        places?.onPermissionResult(requestCode)
    }

    @Deprecated("Replaced by an API that FlutterActivity does not offer")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION") // FlutterActivity is no ComponentActivity, so there is no other way.
        super.onActivityResult(requestCode, resultCode, data)
        library?.access?.onActivityResult(requestCode)
    }
}

/** The app. There is only one, also when another app shows a photo with it. */
class MainActivity : LibraryActivity() {
    private var tasks: TasksChannel? = null

    override val isApp = true

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        library?.let { BackgroundChannel.setApp(it.background) }
        tasks = TasksChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        CheckJob.schedulePeriodic(applicationContext)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        tasks?.dispose()
        tasks = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Leaving with Back would end the Dart side, and with it a running task (OPS-11). */
    override fun popSystemNavigator(): Boolean = TaskService.isRunning && moveTaskToBack(true)
}

/**
 * Chooses photos or a position for another app (GAL-33). It belongs to the task of that app, as the system passes an
 * answer on only then. So it is a screen of its own beside the app.
 */
class PickActivity : LibraryActivity() {
    override val isApp = false

    override fun getDartEntrypointFunctionName() = "pickMain"
}
