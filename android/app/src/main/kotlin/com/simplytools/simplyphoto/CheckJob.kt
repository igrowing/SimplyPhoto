package com.simplytools.simplyphoto

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Looks for new photos every few hours, also after a restart of the phone (AUT-13). The work itself is done in Dart. */
class CheckJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        BackgroundChannel.check(applicationContext) { isLeft ->
            if (isLeft) scheduleCharging(this)
            jobFinished(params, false)
        }
        return true
    }

    /** The time is over, or the phone is not charging any more. The system starts the same job again later. */
    override fun onStopJob(params: JobParameters): Boolean {
        BackgroundChannel.stop()
        return true
    }

    companion object {
        private const val PERIODIC = 1
        private const val CHARGING = 2
        private const val INTERVAL = 6 * 60 * 60 * 1000L

        private fun schedule(context: Context, id: Int, conditions: JobInfo.Builder.() -> Unit) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            // Scheduling it again would begin the interval anew, and end the job if it runs.
            if (scheduler.getPendingJob(id) != null) return
            scheduler.schedule(
                JobInfo.Builder(id, ComponentName(context, CheckJob::class.java)).setPersisted(true).apply(conditions)
                    .build(),
            )
        }

        fun schedulePeriodic(context: Context) = schedule(context, PERIODIC) {
            setPeriodic(INTERVAL)
            setRequiresBatteryNotLow(true)
        }

        fun scheduleCharging(context: Context) = schedule(context, CHARGING) { setRequiresCharging(true) }
    }
}

/** Connects the jobs with Dart: with the app if it runs, otherwise with a Dart side of their own, without a screen. */
class BackgroundChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "simplyphoto/background")
    private var isReady = false
    private var waiting: ((Boolean) -> Unit)? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    isReady = true
                    result.success(null)
                    waiting?.let(::ask)
                }
                "continueWhileCharging" -> {
                    CheckJob.scheduleCharging(context)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun ask(onDone: (Boolean) -> Unit) {
        waiting = onDone
        if (!isReady) return
        channel.invokeMethod("check", null, object : MethodChannel.Result {
            override fun success(result: Any?) = finish(result == true)
            override fun error(code: String, message: String?, details: Any?) = finish(false)
            override fun notImplemented() = finish(false)
        })
    }

    private fun finish(isLeft: Boolean) {
        waiting?.invoke(isLeft)
        waiting = null
    }

    fun dispose() {
        if (app === this) app = null
        finish(false)
    }

    companion object {
        private var app: BackgroundChannel? = null

        /** What runs without a screen, only while a job runs. */
        private var hidden: Hidden? = null

        private class Hidden(context: Context) {
            val engine: FlutterEngine
            val channels: LibraryChannels

            init {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(context)
                loader.ensureInitializationComplete(context, null)
                engine = FlutterEngine(context)
                channels = LibraryChannels(context, engine.dartExecutor.binaryMessenger, null)
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "backgroundMain"),
                )
            }

            fun close() {
                channels.dispose()
                engine.destroy()
            }
        }

        /** The app has a screen now and takes over. */
        fun setApp(channel: BackgroundChannel) {
            app = channel
            stop()
        }

        fun check(context: Context, onDone: (Boolean) -> Unit) {
            app?.let { return it.ask(onDone) }
            // Two jobs at the same time: the one that runs does the work of both.
            if (hidden != null) return onDone(false)
            val own = Hidden(context)
            hidden = own
            own.channels.background.ask { isLeft ->
                onDone(isLeft)
                hidden = null
                // Not inside the answer of the engine that is closed.
                android.os.Handler(context.mainLooper).post(own::close)
            }
        }

        /** Ends the work after the photo that is being looked at. The check then answers. */
        fun stop() {
            val channel = hidden?.channels?.background ?: app ?: return
            if (channel.waiting != null) channel.channel.invokeMethod("stop", null)
        }
    }
}
