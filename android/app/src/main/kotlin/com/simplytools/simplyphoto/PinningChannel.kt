package com.simplytools.simplyphoto

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.WindowInsets
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

private const val INTERVAL = 500L

/**
 * Tells whether the app is pinned to the screen.
 *
 * Android has no message for that, so the state is read regularly while the app is in front.
 */
class PinningChannel(private val activity: Activity, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private val manager = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
    private var events: EventChannel.EventSink? = null
    private var told: Boolean? = null

    private val look = object : Runnable {
        override fun run() {
            tell()
            main.postDelayed(this, INTERVAL)
        }
    }

    init {
        EventChannel(messenger, "simplyphoto/pinning.states").setStreamHandler(this)
        MethodChannel(messenger, "simplyphoto/pinning").setMethodCallHandler { call, result ->
            if (call.method == "hasGestures") result.success(hasGestures()) else result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        events = sink
        told = null
        tell()
    }

    override fun onCancel(arguments: Any?) {
        events = null
    }

    fun onResume() {
        main.removeCallbacks(look)
        look.run()
    }

    fun onPause() = main.removeCallbacks(look)

    /** Reads the state now. */
    fun tell() {
        val sink = events ?: return
        val isPinned = manager.lockTaskModeState != ActivityManager.LOCK_TASK_MODE_NONE
        if (isPinned == told) return
        told = isPinned
        sink.success(isPinned)
    }

    /** Whether the phone is used with gestures instead of buttons: then nothing at its edges can be tapped. */
    private fun hasGestures(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val insets = activity.window.decorView.rootWindowInsets ?: return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // The bars may be hidden now. Only a bar with buttons takes taps.
            val bar = insets.getInsetsIgnoringVisibility(WindowInsets.Type.navigationBars())
            val gestures = insets.getInsets(WindowInsets.Type.systemGestures())
            return gestures.left > bar.left && gestures.right > bar.right
        }
        @Suppress("DEPRECATION") // The way of Android 10.
        return insets.tappableElementInsets.bottom == 0
    }

    fun dispose() {
        onPause()
        events = null
    }
}
