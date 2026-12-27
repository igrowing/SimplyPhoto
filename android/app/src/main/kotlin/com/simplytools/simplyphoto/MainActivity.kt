package com.simplytools.simplyphoto

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var library: LibraryChannels? = null
    private var actions: ActionsChannel? = null
    private var tasks: TasksChannel? = null
    private var places: PlacesChannel? = null
    private var pinning: PinningChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        library = LibraryChannels(applicationContext, messenger, this).also { BackgroundChannel.setApp(it.background) }
        actions = ActionsChannel(this, messenger)
        tasks = TasksChannel(this, messenger)
        places = PlacesChannel(this, messenger)
        pinning = PinningChannel(this, messenger)
        CheckJob.schedulePeriodic(applicationContext)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        library?.dispose()
        library = null
        actions?.dispose()
        actions = null
        tasks?.dispose()
        tasks = null
        places?.dispose()
        places = null
        pinning?.dispose()
        pinning = null
        super.cleanUpFlutterEngine(flutterEngine)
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

    /** Leaving with Back would end the Dart side, and with it a running task (OPS-11). */
    override fun popSystemNavigator(): Boolean = TaskService.isRunning && moveTaskToBack(true)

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
