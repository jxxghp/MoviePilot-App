package com.moviepilot.app

import com.moviepilot.feature.settings.AppReleaseInfo
import com.moviepilot.feature.settings.AppUpdateRepository
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** 串行执行前台与周期更新检查，共享通知去重状态，不缓存检查结果或限制前台检查频率。 */
internal class AutomaticAppUpdateChecker(
    private val isEnabled: () -> Boolean,
    private val currentVersion: () -> String,
    private val fetchLatestRelease: suspend () -> AppReleaseInfo,
    private val lastNotifiedVersion: () -> String?,
    private val postNotification: (AppReleaseInfo) -> Boolean,
    private val recordNotifiedVersion: (String) -> Unit,
) {
    private val mutex = Mutex()

    /** 每次触发都重新查询；关闭开关、取消任务或通知未送达时不写入提醒水位。 */
    suspend fun check() = mutex.withLock {
        if (!isEnabled()) return@withLock
        val release = fetchLatestRelease()
        currentCoroutineContext().ensureActive()
        if (!isEnabled() || !AppUpdateRepository.isNewerVersion(release.version, currentVersion())) return@withLock
        if (lastNotifiedVersion() == release.version) return@withLock
        if (postNotification(release)) recordNotifiedVersion(release.version)
    }
}
