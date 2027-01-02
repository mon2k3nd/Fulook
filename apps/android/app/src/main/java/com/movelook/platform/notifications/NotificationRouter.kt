package com.movelook.platform.notifications

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleService
import com.movelook.app.MainActivity
import com.movelook.app.R

/**
 * V31 Privacy-preserving Notification Router (docs/03-ENGINE.md section 07 & N01..N12):
 * - Separate channels for silent progress, user action required, and completion report.
 * - Rate-limits progress updates to at most 1 per second.
 * - Lockscreen privacy (N09): VISIBILITY_PRIVATE with redacted publicVersion ("MoveLook đang hoạt động").
 */
object NotificationRouter {
    const val CHANNEL_PROGRESS = "movelook_progress"
    const val CHANNEL_ACTION = "movelook_action"
    const val CHANNEL_RESULT = "movelook_result"

    const val NOTIF_ID_PROGRESS = 3101
    const val NOTIF_ID_RESULT = 3102

    const val EXTRA_SESSION_ID = "com.movelook.app.SESSION_ID"
    const val EXTRA_OPEN_REPORT = "com.movelook.app.OPEN_REPORT"

    @Volatile
    private var lastProgressPostMs: Long = 0L

    fun ensureChannels(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val progress = NotificationChannel(
            CHANNEL_PROGRESS,
            "Tiến độ chuyển dữ liệu",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Hiển thị tiến độ gửi và nhận dữ liệu không phát âm thanh"
            setShowBadge(false)
        }
        val action = NotificationChannel(
            CHANNEL_ACTION,
            "Cần thao tác",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "Thông báo khi mất kết nối, thiếu dung lượng hoặc cần xác nhận"
        }
        val result = NotificationChannel(
            CHANNEL_RESULT,
            "Kết quả chuyển dữ liệu",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "Thông báo khi đã gửi xong hoặc báo cáo đã sẵn sàng"
        }
        nm.createNotificationChannels(listOf(progress, action, result))
    }

    fun buildProgressNotification(
        context: Context,
        sessionId: String,
        title: String,
        subtitle: String,
        percent: Int,
    ): Notification {
        ensureChannels(context)
        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_SESSION_ID, sessionId)
        }
        val pi = PendingIntent.getActivity(
            context,
            3101,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        // N09 Lockscreen redacted notification (hides peer name, file names, accounts, counts)
        val publicLockscreen = NotificationCompat.Builder(context, CHANNEL_PROGRESS)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("MoveLook đang hoạt động")
            .setContentText("Mở khóa để xem chi tiết.")
            .setOngoing(true)
            .setSilent(true)
            .build()

        return NotificationCompat.Builder(context, CHANNEL_PROGRESS)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setProgress(100, percent.coerceIn(0, 100), false)
            .setContentIntent(pi)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicLockscreen)
            .build()
    }

    fun updateProgressThrottled(
        context: Context,
        sessionId: String,
        title: String,
        subtitle: String,
        percent: Int,
        force: Boolean = false,
    ) {
        val now = System.currentTimeMillis()
        if (!force && now - lastProgressPostMs < 1000L) return
        lastProgressPostMs = now
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        try {
            nm.notify(
                NOTIF_ID_PROGRESS,
                buildProgressNotification(context, sessionId, title, subtitle, percent),
            )
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS denied — transfer continues cleanly in-app
        }
    }

    fun postCompletionNotification(
        context: Context,
        sessionId: String,
        title: String,
        subtitle: String,
        openReport: Boolean,
    ) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        nm.cancel(NOTIF_ID_PROGRESS)

        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_SESSION_ID, sessionId)
            putExtra(EXTRA_OPEN_REPORT, openReport)
        }
        val pi = PendingIntent.getActivity(
            context,
            3102,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val publicLockscreen = NotificationCompat.Builder(context, CHANNEL_RESULT)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("MoveLook")
            .setContentText("Mở MoveLook để xem kết quả.")
            .setAutoCancel(true)
            .build()

        val notif = NotificationCompat.Builder(context, CHANNEL_RESULT)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setContentIntent(pi)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicLockscreen)
            .build()

        try {
            nm.notify(NOTIF_ID_RESULT, notif)
        } catch (_: SecurityException) {
        }
    }

    fun cancelAll(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        nm.cancel(NOTIF_ID_PROGRESS)
    }
}

class TransferForegroundService : LifecycleService() {
    private var cpuWakeLock: PowerManager.WakeLock? = null
    private var wifiLowLatencyLock: WifiManager.WifiLock? = null

    private fun acquireHardwareLocks() {
        try {
            if (cpuWakeLock == null) {
                val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                cpuWakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MoveLook::ActiveTransferWakeLock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (cpuWakeLock?.isHeld != true) {
                cpuWakeLock?.acquire(60L * 60L * 1000L) // Max 60 min auto-release safety bound
            }
        } catch (_: Exception) {
        }
        try {
            if (wifiLowLatencyLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                @Suppress("DEPRECATION")
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLowLatencyLock = wm?.createWifiLock(mode, "MoveLook::ActiveTransferWifiLock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wifiLowLatencyLock?.isHeld != true) {
                wifiLowLatencyLock?.acquire()
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseHardwareLocks() {
        try {
            if (wifiLowLatencyLock?.isHeld == true) wifiLowLatencyLock?.release()
        } catch (_: Exception) {
        }
        wifiLowLatencyLock = null
        try {
            if (cpuWakeLock?.isHeld == true) cpuWakeLock?.release()
        } catch (_: Exception) {
        }
        cpuWakeLock = null
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        val action = intent?.action
        if (action == ACTION_STOP) {
            releaseHardwareLocks()
            StopForegroundCompat.stop(this)
            stopSelf()
            return START_NOT_STICKY
        }
        val sessionId = intent?.getStringExtra(NotificationRouter.EXTRA_SESSION_ID) ?: "active"
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "MoveLook đang hoạt động"
        val subtitle = intent?.getStringExtra(EXTRA_SUBTITLE) ?: "Đang xử lý phiên chuyển dữ liệu"
        val notif = NotificationRouter.buildProgressNotification(this, sessionId, title, subtitle, 0)
        try {
            ServiceCompat.startForeground(
                this,
                NotificationRouter.NOTIF_ID_PROGRESS,
                notif,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                } else {
                    0
                },
            )
            acquireHardwareLocks()
        } catch (_: Exception) {
            releaseHardwareLocks()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        releaseHardwareLocks()
        StopForegroundCompat.stop(this)
        stopSelf()
    }

    override fun onDestroy() {
        releaseHardwareLocks()
        super.onDestroy()
    }

    override fun onBind(intent: Intent): IBinder? = super.onBind(intent)

    private object StopForegroundCompat {
        fun stop(service: TransferForegroundService) {
            ServiceCompat.stopForeground(service, ServiceCompat.STOP_FOREGROUND_REMOVE)
        }
    }

    companion object {
        const val ACTION_START = "com.movelook.app.FG_START"
        const val ACTION_STOP = "com.movelook.app.FG_STOP"
        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE = "subtitle"

        fun start(context: Context, sessionId: String, title: String, subtitle: String) {
            val intent = Intent(context, TransferForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(NotificationRouter.EXTRA_SESSION_ID, sessionId)
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_SUBTITLE, subtitle)
            }
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (_: Exception) {
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, TransferForegroundService::class.java))
            } catch (_: Exception) {
            }
        }
    }
}
