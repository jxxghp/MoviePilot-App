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
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.compose.runtime.snapshotFlow
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.moviepilot.designsystem.AndroidKeepAlivePreferencesStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * 可选的锁屏通知同步服务：在可见前台预启动，前台暂停轮询，退后台后接管 30 秒同步。
 * Activity、服务和 Worker 共享进程会话；进程重建仍遵循用户的“保持登录”选择。
 * Android 15+ dataSync 后台累计配额为每 24 小时 6 小时；耗尽即停止，WorkManager 尽力兜底，
 * 不自动重启规避配额，也不保证绕过 Doze、强停或厂商后台限制。
 */
class MoviePilotKeepAliveService : Service() {
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var pollJob: Job? = null
    private var ready = false

    /** 创建常驻通知并观察共享偏好、认证代次与进程前后台状态。 */
    override fun onCreate() {
        super.onCreate()
        val appContext = applicationContext
        val repository = (application as MoviePilotApplication).repository
        if (!isEligible(appContext)) {
            stopSelf()
            return
        }
        ensureKeepAliveChannel(appContext)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    buildKeepAliveNotification(appContext),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else {
                @Suppress("Deprecation")
                startForeground(NOTIFICATION_ID, buildKeepAliveNotification(appContext))
            }
        } catch (_: RuntimeException) {
            // 系统配额/启动限制或运行时撤权不能变成进程崩溃；不在后台反复重试。
            stopSelf()
            return
        }
        ready = true
        val keepAlivePrefs = AndroidKeepAlivePreferencesStore(appContext)
        pollJob = serviceScope.launch {
            combine(
                snapshotFlow { keepAlivePrefs.backgroundKeepAliveEnabled && AndroidPushProvider.canReadNotifications(appContext) },
                repository.notificationSyncSession,
                ProcessLifecycleOwner.get().lifecycle.currentStateFlow,
            ) { enabled, session, lifecycleState ->
                session to notificationPollOwner(
                    authenticated = session != null,
                    enabled = enabled,
                    foreground = lifecycleState.isAtLeast(Lifecycle.State.STARTED),
                )
            }.distinctUntilChanged().collectLatest { (_, owner) ->
                when (owner) {
                    NotificationPollOwner.None -> stopSafely()
                    NotificationPollOwner.Foreground -> awaitCancellation()
                    NotificationPollOwner.KeepAlive -> {
                        while (isActive) {
                            if (!isEligible(appContext)) {
                                stopSafely()
                                break
                            }
                            try {
                                AndroidNotificationSyncManager.pollAndPostOnce(appContext, repository)
                            } catch (cancelled: CancellationException) {
                                throw cancelled
                            } catch (_: Exception) {
                                // 网络失败保留旧水位，下轮重试；不记录地址、消息或凭据。
                            }
                            delay(30_000L)
                        }
                    }
                }
            }
        }
    }

    /** 仅有效服务请求普通进程回收后的恢复；恢复后重新核验资格，超时由 stopSelf 明确停止。 */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!ready || !isEligible(applicationContext)) {
            stopSafely()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    /** 本服务不提供绑定接口。 */
    override fun onBind(intent: Intent?): IBinder? = null

    /** dataSync 前台服务配额耗尽（Android 15 起回调）时必须数秒内停止，不能依赖 START_STICKY 绕过配额。 */
    @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSafely()
    }

    /** 取消在途轮询并移除常驻通知，确保超时或资格失效后服务及时退出。 */
    private fun stopSafely() {
        ready = false
        pollJob?.cancel()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    /** 释放轮询与观察任务，阻止停机后的迟到投递。 */
    override fun onDestroy() {
        serviceScope.cancel()
        super.onDestroy()
    }

    companion object {
        private const val NOTIFICATION_ID = 0x4B31
        private const val CHANNEL_ID = "moviepilot_keepalive"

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

        /** 仅开启保活、通知同步有效且已有认证会话时允许服务继续运行。 */
        private fun isEligible(context: Context): Boolean =
            AndroidKeepAlivePreferencesStore(context).backgroundKeepAliveEnabled &&
                AndroidPushProvider.canReadNotifications(context) &&
                (context.applicationContext as? MoviePilotApplication)?.repository?.notificationSyncSession?.value != null

        /** 仅在用户可见前台按有效会话和偏好启动；系统拒绝启动时保留 Worker 兜底。 */
        fun startIfEnabled(context: Context) {
            val appContext = context.applicationContext
            if (!isEligible(appContext)) return
            if (!ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return
            try {
                ContextCompat.startForegroundService(appContext, Intent(appContext, MoviePilotKeepAliveService::class.java))
            } catch (_: RuntimeException) {
                // 包括 Android 12+ 后台启动限制或 dataSync 配额耗尽；不崩溃、不后台自旋重启。
            }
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
