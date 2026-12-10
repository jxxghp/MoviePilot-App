package com.moviepilot.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.app.PendingIntent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.moviepilot.designsystem.AndroidKeepAlivePreferencesStore
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.isActive

/**
 * 锁屏 / 退后台消息保活前台服务：
 * - 用户在设置中开启「锁屏后台保活」后持有 dataSync 前台服务常驻通知，
 *   在 App 退后台或被系统冻结期间持续执行 30s 增量通知轮询，
 *   弥补纯轮询方案（前台 LaunchedEffect 随进程死亡而停、WorkManager 15m 兜底在国产 ROM 不可靠）
 *   在锁屏场景下消息中断的问题；
 * - 会话由 [MoviePilotRepository] 进程单例在构造时从加密存储恢复，未登录时轮询自动跳过；
 * - Android 14+ dataSync 前台服务有约 6 小时系统超时，超时后由既有 WorkManager
 *   周期任务重拉兜底，并在下次打开 App 时按偏好重新拉起本服务。
 */
class MoviePilotKeepAliveService : Service() {

    private var pollJob: Job? = null
    private var serviceScope: CoroutineScope? = null

    override fun onCreate() {
        super.onCreate()
        val appContext = applicationContext
        if (!AndroidKeepAlivePreferencesStore(appContext).backgroundKeepAliveEnabled) {
            stopSelf()
            return
        }
        ensureKeepAliveChannel(appContext)
        startForeground(
            NOTIFICATION_ID,
            buildKeepAliveNotification(appContext),
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            } else {
                0
            },
        )
        serviceScope = CoroutineScope(Dispatchers.IO)
        pollJob = serviceScope?.launch {
            while (isActive) {
                runCatching {
                    pollOnce(appContext)
                }
                delay(POLL_INTERVAL_MS)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 被系统回收后按 START_STICKY 重建（Android 14 6 小时超时后的兜底重启路径）。
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private suspend fun pollOnce(appContext: Context) {
        if (!AndroidPushProvider.canReadNotifications(appContext)) return
        val repository = MoviePilotRepository(appContext)
        if (repository.session.value !is SessionState.Authenticated) return
        AndroidNotificationSyncManager.pollAndPostOnce(appContext, repository)
    }

    override fun onDestroy() {
        pollJob?.cancel()
        serviceScope?.cancel()
        super.onDestroy()
    }

    companion object {
        private const val NOTIFICATION_ID = 0x4B31
        private const val CHANNEL_ID = "moviepilot_keepalive"
        private const val POLL_INTERVAL_MS = 30_000L

        /** 确保锁屏保活常驻通知渠道存在（低优先级：不响不弹，仅在通知栏静默显示）。 */
        fun ensureKeepAliveChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val manager = context.getSystemService(NotificationManager::class.java) ?: return
                if (manager.getNotificationChannel(CHANNEL_ID) != null) return
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "MoviePilot 消息保活",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "锁屏或后台期间持续同步消息的常驻通知，可在设置中关闭锁屏后台保活后移除"
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }

        /** 构建常驻保活通知（低优先级，点击拉起 App 消息中心）。 */
        private fun buildKeepAliveNotification(context: Context): Notification {
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(AndroidPushProvider.EXTRA_NOTIFICATION_ROUTE, "/?shotcut=message")
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val pendingIntent = PendingIntent.getActivity(context, NOTIFICATION_ID, launchIntent, pendingFlags)
            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_menu_recent_history)
                .setContentTitle("MoviePilot 消息保活运行中")
                .setContentText("锁屏或后台期间持续同步消息，可在设置中关闭")
                .setOngoing(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setSilent(true)
                .setContentIntent(pendingIntent)
                .build()
        }

        /** 按当前偏好启动保活服务；未开启或通知总开关关闭时不做任何事。 */
        fun startIfEnabled(context: Context) {
            val appContext = context.applicationContext
            if (!AndroidKeepAlivePreferencesStore(appContext).backgroundKeepAliveEnabled) return
            if (!AndroidPushProvider.canReadNotifications(appContext)) return
            val intent = Intent(appContext, MoviePilotKeepAliveService::class.java)
            ContextCompat.startForegroundService(appContext, intent)
        }

        /** 停止保活服务（用户关闭开关、登出、通知总开关关闭时调用）。 */
        fun stopIfRunning(context: Context) {
            val appContext = context.applicationContext
            runCatching {
                appContext.stopService(Intent(appContext, MoviePilotKeepAliveService::class.java))
            }
        }
    }
}
