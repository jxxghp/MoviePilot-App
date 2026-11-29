package com.moviepilot.app

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.moviepilot.feature.settings.AppUpdateRepository
import com.moviepilot.feature.settings.AppReleaseInfo
import java.util.concurrent.TimeUnit

/** 管理 Android 客户端稳定版后台检查任务与更新提醒。 */
object AndroidAppUpdateSyncManager {
    private const val WORK_UNIQUE_NAME = "moviepilot_periodic_app_update_check"
    private const val CHANNEL_ID = "moviepilot_app_updates"
    private const val NOTIFICATION_ID = 20_015

    /** 按用户偏好注册或取消每日联网检查；后台只通知，不下载、不启动安装。 */
    fun syncBackgroundWork(context: Context, enabled: Boolean) {
        val appContext = context.applicationContext
        val workManager = runCatching { WorkManager.getInstance(appContext) }.getOrNull() ?: return
        if (!enabled) {
            workManager.cancelUniqueWork(WORK_UNIQUE_NAME)
            return
        }
        val request = PeriodicWorkRequestBuilder<MoviePilotAppUpdateWorker>(24, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        workManager.enqueueUniquePeriodicWork(WORK_UNIQUE_NAME, ExistingPeriodicWorkPolicy.KEEP, request)
    }

    /** 发出单条稳定版更新通知；点击后仅打开 GitHub Release 页面供用户查看。 */
    internal fun postUpdateNotification(context: Context, release: AppReleaseInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "客户端版本更新", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        val intent = Intent(Intent.ACTION_VIEW, android.net.Uri.parse(release.releaseUrl))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val pendingIntent = PendingIntent.getActivity(
            context,
            NOTIFICATION_ID,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val body = release.notes.lineSequence().firstOrNull().orEmpty().ifBlank { "新版本已发布，点击查看更新说明" }
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle("MoviePilot 客户端有新版本 v${release.version}")
            .setContentText(body.take(160))
            .setStyle(NotificationCompat.BigTextStyle().bigText(body.take(500)))
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .build()
        NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
        return true
    }
}

/** 定期检查 GitHub 稳定版；新版本只发通知，安装操作必须由用户在前台确认。 */
class MoviePilotAppUpdateWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result {
        val repository = AppUpdateRepository(applicationContext)
        if (!repository.automaticChecksEnabled) return Result.success()
        return try {
            val release = repository.fetchLatestRelease()
            val currentVersion = applicationContext.packageManager
                .getPackageInfo(applicationContext.packageName, 0).versionName.orEmpty().removePrefix("v")
            if (AppUpdateRepository.isNewerVersion(release.version, currentVersion)) {
                val preferences = applicationContext.getSharedPreferences("moviepilot_app_update_v1", Context.MODE_PRIVATE)
                val alreadyNotified = preferences.getString("last_notified_release", null) == release.version
                if (!alreadyNotified) {
                    val notified = AndroidAppUpdateSyncManager.postUpdateNotification(applicationContext, release)
                    if (notified) preferences.edit().putString("last_notified_release", release.version).apply()
                }
            }
            Result.success()
        } catch (_: Exception) {
            Result.retry()
        }
    }
}
