package com.simplytools.simplyphoto

import android.Manifest
import android.app.Activity
import android.os.Build
import android.os.Bundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Connects the notification of long tasks with Dart. */
class TasksChannel(private val activity: Activity, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "simplyphoto/tasks").setMethodCallHandler(::onCall)
        EventChannel(messenger, "simplyphoto/task_cancelled").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                TaskService.onCancel = { events.success(null) }
            }

            override fun onCancel(arguments: Any?) {
                TaskService.onCancel = null
            }
        })
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        // Android refuses to start a service while the app is in the background. Dart logs that.
        fun answer(work: () -> Unit) = runCatching(work).fold(
            { result.success(null) },
            { result.error(it.javaClass.simpleName, "The notification failed", null) },
        )
        when (call.method) {
            "askPermission" -> answer {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST)
                }
            }
            "show" -> answer {
                TaskService.update(activity.applicationContext, Bundle().apply {
                    for (key in arrayOf("channel", "title", "cancel", "progress")) putString(key, call.argument(key))
                    for (key in arrayOf("done", "total")) putInt(key, call.argument<Int>(key)!!)
                })
            }
            "hide" -> answer { TaskService.stop(activity.applicationContext) }
            else -> result.notImplemented()
        }
    }

    /** The task ends with the Dart side. */
    fun dispose() {
        TaskService.onCancel = null
        TaskService.stop(activity.applicationContext)
    }

    private companion object {
        const val REQUEST = 40
    }
}
