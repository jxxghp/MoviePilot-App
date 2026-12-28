package com.moviepilot.media

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * 外部播放器取流的前台托管服务：切至其他应用后继续本机转发，不占用音频焦点或伪造观看进度。
 * 通知可立即停止；五分钟无取流、登出、切换实例或任务移除时撤销端口与内存中的鉴权。
 */
class ExternalPlaybackService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var hostedSessionId: String? = null
    private val expiryCheck = object : Runnable {
        /** 定期回收未起播或已停止取流的会话，正在传输的长连接不受空闲窗口影响。 */
        override fun run() {
            val session = currentSession
            if (session == null || session.isIdleFor(IDLE_TIMEOUT_MS)) {
                stop(this@ExternalPlaybackService)
                stopSelf()
            } else {
                handler.postDelayed(this, 30_000L)
            }
        }
    }

    /** 在前台通知发出前准备独立的低打扰通知渠道。 */
    override fun onCreate() {
        super.onCreate()
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "外部播放器取流", NotificationManager.IMPORTANCE_LOW),
        )
    }

    /** 仅托管当前进程已准备的会话；进程重启后不从 Intent 恢复地址、Cookie 或 Token。 */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val session = currentSession
        if (session == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_STOP && intent.getStringExtra(EXTRA_SESSION_ID) == session.id) {
            stop(this)
            return START_NOT_STICKY
        }
        hostedSessionId = session.id
        val stopIntent = Intent(this, ExternalPlaybackService::class.java)
            .setAction(ACTION_STOP).putExtra(EXTRA_SESSION_ID, session.id)
        val stopAction = PendingIntent.getService(
            this, session.id.hashCode(), stopIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle("外部播放器正在播放")
            .setContentText(session.request.title)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .addAction(0, "停止转发", stopAction)
        packageManager.getLaunchIntentForPackage(packageName)?.let { launchIntent ->
            notification.setContentIntent(PendingIntent.getActivity(
                this, 0, launchIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            ))
        }
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            @Suppress("Deprecation")
            startForeground(NOTIFICATION_ID, notification.build())
        }
        handler.removeCallbacks(expiryCheck)
        handler.postDelayed(expiryCheck, 30_000L)
        return START_NOT_STICKY
    }

    /** 服务不提供跨进程 Binder，外部应用只能访问受令牌保护的本机媒体路径。 */
    override fun onBind(intent: Intent?): IBinder? = null

    /** 用户从最近任务移除 MoviePilot 时同步终止本机转发。 */
    override fun onTaskRemoved(rootIntent: Intent?) {
        stop(this)
        super.onTaskRemoved(rootIntent)
    }

    /** 只释放本实例实际托管的会话，避免旧服务销毁误伤刚创建的新会话。 */
    override fun onDestroy() {
        handler.removeCallbacks(expiryCheck)
        synchronized(SESSION_LOCK) {
            if (currentSession?.id == hostedSessionId) {
                currentSession?.close()
                currentSession = null
            }
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    /** 当前进程的会话所有权与启动入口；Intent 只携带不含凭据的随机会话标识。 */
    companion object {
        private const val CHANNEL_ID = "mp_external_playback"
        private const val NOTIFICATION_ID = 7402
        private const val ACTION_STOP = "com.moviepilot.media.STOP_EXTERNAL_PLAYBACK"
        private const val EXTRA_SESSION_ID = "external_playback_session_id"
        private const val IDLE_TIMEOUT_MS = 5 * 60_000L
        private val SESSION_LOCK = Any()
        @Volatile private var currentSession: ExternalPlaybackSession? = null

        /** 从可见播放入口启动前台托管，新会话替换时立即撤销旧地址。 */
        internal fun start(context: Context, session: ExternalPlaybackSession) {
            synchronized(SESSION_LOCK) {
                currentSession?.close()
                currentSession = session
            }
            try {
                ContextCompat.startForegroundService(context, Intent(context, ExternalPlaybackService::class.java))
            } catch (error: Throwable) {
                stopIfMatching(context, session)
                throw error
            }
        }

        /** 主播放入口或登出路径撤销外播；本机离线媒体不随账号状态变化被误停止。 */
        fun stop(context: Context, onlySessionBound: Boolean = false) {
            val session = synchronized(SESSION_LOCK) {
                val active = currentSession ?: return
                if (onlySessionBound && !active.request.isSessionBound) return
                currentSession = null
                active
            }
            session.close()
            context.stopService(Intent(context, ExternalPlaybackService::class.java))
        }

        /** 交接失败或取消时只回收本次准备的资源，不撤销后来创建的播放会话。 */
        internal fun stopIfMatching(context: Context, session: ExternalPlaybackSession) {
            val wasCurrent = synchronized(SESSION_LOCK) {
                if (currentSession === session) {
                    currentSession = null
                    true
                } else false
            }
            session.close()
            if (wasCurrent) context.stopService(Intent(context, ExternalPlaybackService::class.java))
        }
    }
}
