package com.simplytools.simplyphoto

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.PowerManager

/** Keeps the app alive while a long task runs, and shows how far it is. The work itself is done in Dart. */
class TaskService : Service() {
    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            CANCEL -> onCancel?.invoke()
            else -> intent?.extras?.let(::show) ?: stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun show(values: Bundle) {
        val notification = build(this, values)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, notification)
        }
        isRunning = true
        keepAwake(this)
        if (isStopping) stopSelf()
    }

    /** Android 15 ends such services after some hours. The task goes on as long as the system lets it. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onDestroy() {
        isRunning = false
        awake?.release()
        awake = null
        super.onDestroy()
    }

    companion object {
        private const val ID = 1
        private const val CHANNEL = "tasks"
        private const val CANCEL = "com.simplytools.simplyphoto.CANCEL_TASK"

        /** Called on the main thread when the user taps the cancel button. */
        var onCancel: (() -> Unit)? = null

        var isRunning = false
            private set

        /** Whether the task ended before the service had begun. Stopping it then would crash the app. */
        private var isStopping = false

        /** Without it the phone would sleep while the screen is off, and the task would stand still (OPS-11). */
        private var awake: PowerManager.WakeLock? = null

        /** Longer than the pause between two steps of a task. If the task hangs, the phone may sleep again. */
        private const val AWAKE_TIME = 10 * 60 * 1000L

        private fun keepAwake(context: Context) {
            val lock = awake ?: context.getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SimplyPhoto:task")
                .apply { setReferenceCounted(false) }
            awake = lock
            lock.acquire(AWAKE_TIME)
        }

        fun update(context: Context, values: Bundle) {
            isStopping = false
            if (isRunning) {
                keepAwake(context)
                context.getSystemService(NotificationManager::class.java).notify(ID, build(context, values))
            } else {
                context.startForegroundService(Intent(context, TaskService::class.java).putExtras(values))
            }
        }

        fun stop(context: Context) {
            isStopping = true
            if (isRunning) context.stopService(Intent(context, TaskService::class.java))
        }

        private fun build(context: Context, values: Bundle): Notification {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, values.getString("channel"), NotificationManager.IMPORTANCE_LOW),
            )
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE,
            )
            val cancel = PendingIntent.getService(
                context, 1, Intent(context, TaskService::class.java).setAction(CANCEL), PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_task)
                .setContentTitle(values.getString("title"))
                .setContentText(values.getString("progress"))
                .setProgress(values.getInt("total"), values.getInt("done"), false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setContentIntent(open)
                .addAction(Notification.Action.Builder(null, values.getString("cancel"), cancel).build())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            }
            return builder.build()
        }
    }
}
