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
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.moviepilot.feature.settings.AppUpdateRepository
import com.moviepilot.feature.settings.AppReleaseInfo
import com.moviepilot.feature.settings.AppUpdatePromptCoordinator
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** 管理 Android 客户端稳定版后台检查任务与更新提醒。 */
object AndroidAppUpdateSyncManager {
    private const val WORK_UNIQUE_NAME = "moviepilot_periodic_app_update_check"
    private const val CHANNEL_ID = "moviepilot_app_updates"
    private const val NOTIFICATION_ID = 20_015
    private const val PREFERENCES = "moviepilot_app_update_v1"
    private const val KEY_CACHED_RELEASE = "trusted_release_cache"
    private const val KEY_LAST_NOTIFIED = "last_notified_release"
    private const val KEY_LAST_FOREGROUND_PROMPT = "last_foreground_prompt_release"
    private var foregroundObserver: DefaultLifecycleObserver? = null
    private var foregroundCheckJob: Job? = null
    private var automaticChecker: AutomaticAppUpdateChecker? = null

    /** 在主线程注册一次进程级监听；冷启动与后台回前台都会检查，旋转和页面切换不会重复注册。 */
    fun observeForeground(context: Context) {
        if (foregroundObserver != null) return
        val appContext = context.applicationContext
        val observer = object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                val enabled = AppUpdateRepository(appContext).automaticChecksEnabled
                syncBackgroundWork(appContext, enabled)
                if (!enabled) return
                foregroundCheckJob?.cancel()
                foregroundCheckJob = owner.lifecycleScope.launch {
                    try {
                        checkForUpdates(appContext)
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (_: Exception) {
                        // 自动检查失败不打扰用户；下次前台切换和每日后台任务仍可重试。
                    }
                }
            }

            override fun onStop(owner: LifecycleOwner) {
                // 前台离开后取消本次查询，不能以迟到的前台结果在后台拉起弹窗或发通知。
                foregroundCheckJob?.cancel()
                foregroundCheckJob = null
            }
        }
        foregroundObserver = observer
        ProcessLifecycleOwner.get().lifecycle.addObserver(observer)
    }

    /** 前台和 WorkManager 共用在途门控与短冷却，在主线程串行复查开关后决定弹窗或通知。 */
    internal suspend fun checkForUpdates(context: Context) = withContext(Dispatchers.Main.immediate) {
        val checker = synchronized(this@AndroidAppUpdateSyncManager) {
            automaticChecker ?: run {
                val appContext = context.applicationContext
                val repository = AppUpdateRepository(appContext)
                val preferences = appContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
                AutomaticAppUpdateChecker(
                    isEnabled = { repository.automaticChecksEnabled },
                    currentVersion = {
                        appContext.packageManager.getPackageInfo(appContext.packageName, 0).versionName.orEmpty().removePrefix("v")
                    },
                    fetchLatestRelease = { repository.fetchLatestRelease() },
                    lastNotifiedVersion = { preferences.getString(KEY_LAST_NOTIFIED, null) },
                    postNotification = { postUpdateNotification(appContext, it) },
                    recordNotifiedVersion = { preferences.edit().putString(KEY_LAST_NOTIFIED, it).apply() },
                    nowMs = { android.os.SystemClock.elapsedRealtime() },
                    isForeground = { ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) },
                    lastForegroundPromptVersion = { preferences.getString(KEY_LAST_FOREGROUND_PROMPT, null) },
                    requestForegroundPrompt = { release, isAllowed, onShown ->
                        AppUpdatePromptCoordinator.requestAutomatic(release, isAllowed, onShown)
                    },
                    recordForegroundPromptVersion = { preferences.edit().putString(KEY_LAST_FOREGROUND_PROMPT, it).apply() },
                    readCachedRelease = { readTrustedCachedRelease(preferences.getString(KEY_CACHED_RELEASE, null)) },
                    recordCachedRelease = {
                        preferences.edit().putString(KEY_CACHED_RELEASE, encodeTrustedCachedRelease(it)).apply()
                    },
                ).also { automaticChecker = it }
            }
        }
        checker.check()
    }

    /** 按用户偏好注册或取消每日联网检查；后台只通知，不下载、不启动安装。 */
    fun syncBackgroundWork(context: Context, enabled: Boolean) {
        if (!enabled) {
            automaticChecker?.invalidateAutomaticRequests()
            foregroundCheckJob?.cancel()
            foregroundCheckJob = null
        }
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

    /** 发出单条稳定版更新通知；点击仅显式打开客户端并重新查询可信元数据，不下载或信任通知 URL。 */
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
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager.getNotificationChannel(CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE
        ) return false
        val intent = Intent(context, MainActivity::class.java)
            .setAction(AppUpdateNotificationRoute.ACTION_CHECK_UPDATE)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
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
        return try {
            NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
            true
        } catch (_: SecurityException) {
            // 通知权限可能在检查和投递之间被撤销；不能因此写入通知成功水位。
            false
        }
    }

    private fun encodeTrustedCachedRelease(cached: CachedAppUpdateRelease): String = JSONObject().apply {
        put("elapsed_ms", cached.fetchedAtMs)
        // elapsedRealtime 只在同一次启动有效，开机时间标识防止重启后错误命中五分钟冷却。
        put("boot_epoch_ms", System.currentTimeMillis() - android.os.SystemClock.elapsedRealtime())
        put("version", cached.release.version)
        put("notes", cached.release.notes)
        put("release_url", cached.release.releaseUrl)
        put("apk_name", cached.release.apkName)
        put("apk_url", cached.release.apkUrl)
        put("checksums_url", cached.release.checksumsUrl)
    }.toString()

    private fun readTrustedCachedRelease(raw: String?): CachedAppUpdateRelease? = runCatching {
        if (raw == null) return null
        val json = JSONObject(raw)
        val bootEpochMs = System.currentTimeMillis() - android.os.SystemClock.elapsedRealtime()
        if (kotlin.math.abs(bootEpochMs - json.getLong("boot_epoch_ms")) > 5_000L) return null
        CachedAppUpdateRelease(
            release = AppReleaseInfo(
                version = json.getString("version"),
                notes = json.getString("notes"),
                releaseUrl = json.getString("release_url"),
                apkName = json.getString("apk_name"),
                apkUrl = json.getString("apk_url"),
                checksumsUrl = json.getString("checksums_url"),
            ),
            fetchedAtMs = json.getLong("elapsed_ms"),
        ).takeIf { AppUpdateCachedReleasePolicy.isTrusted(it.release) }
    }.getOrNull()
}

/** 定期检查 GitHub 稳定版；新版本只发通知，安装操作必须由用户在前台确认。 */
class MoviePilotAppUpdateWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result {
        return try {
            AndroidAppUpdateSyncManager.checkForUpdates(applicationContext)
            Result.success()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            Result.retry()
        }
    }
}
