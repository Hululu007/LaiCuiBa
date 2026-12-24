package app.laicuiba

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Keeps the app process alive while Node.js projects are running, so their
 * child processes survive the activity going to the background. Started when
 * the first project launches, stopped when the last one exits.
 */
class NodeProjectService : Service() {
    override fun onCreate() {
        super.onCreate()
        createChannel()
        val notification = buildNotification(NodeProjectRuntime.runningCount())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val running = NodeProjectRuntime.runningCount()
        if (running <= 0) {
            stopForeground(true)
            stopSelf()
            return START_NOT_STICKY
        }
        getSystemService(NotificationManager::class.java)
            .notify(NOTIFICATION_ID, buildNotification(running))
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Node.js 项目",
                NotificationManager.IMPORTANCE_LOW,
            ),
        )
    }

    private fun buildNotification(running: Int): Notification {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            flags,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("Node.js 项目运行中")
            .setContentText("$running 个本机项目正在运行")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(contentIntent)
            .build()
    }

    companion object {
        private const val TAG = "LcbNodeProject"
        private const val CHANNEL_ID = "node_projects"
        private const val NOTIFICATION_ID = 44122

        /** 按当前运行中的项目数启动/更新或停止前台服务。 */
        fun sync(context: Context, running: Int) {
            val app = context.applicationContext
            val intent = Intent(app, NodeProjectService::class.java)
            if (running <= 0) {
                app.stopService(intent)
                return
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
            } catch (t: Throwable) {
                // 后台限制等导致保活失败时，项目进程本身仍在运行。
                Log.w(TAG, "foreground service unavailable: ${t.message}")
            }
        }
    }
}
