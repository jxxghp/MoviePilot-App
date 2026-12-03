package com.moviepilot.app

import com.moviepilot.feature.settings.AppReleaseInfo
import com.moviepilot.feature.settings.AppUpdateRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex

/** 前台与周期任务共用在途门控、短冷却和通知水位，弱网下不排队积压自动检查。 */
internal class AutomaticAppUpdateChecker(
    private val isEnabled: () -> Boolean,
    private val currentVersion: () -> String,
    private val fetchLatestRelease: suspend () -> AppReleaseInfo,
    private val lastNotifiedVersion: () -> String?,
    private val postNotification: (AppReleaseInfo) -> Boolean,
    private val recordNotifiedVersion: (String) -> Unit,
    private val nowMs: () -> Long,
) {
    private val mutex = Mutex()
    private var nextCheckAtMs: Long? = null
    private var failureBackoffMs = INITIAL_FAILURE_BACKOFF_MS

    /** 在途或冷却期间直接跳过；成功冷却五分钟，普通失败按一至十五分钟指数退避，取消不计失败。 */
    suspend fun check() {
        if (!mutex.tryLock()) return
        try {
            currentCoroutineContext().ensureActive()
            if (!isEnabled()) return
            if (nextCheckAtMs?.let { nowMs() < it } == true) return
            val release = try {
                fetchLatestRelease().also { currentCoroutineContext().ensureActive() }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                currentCoroutineContext().ensureActive()
                nextCheckAtMs = nowMs() + failureBackoffMs
                failureBackoffMs = (failureBackoffMs * 2).coerceAtMost(MAX_FAILURE_BACKOFF_MS)
                throw error
            }
            nextCheckAtMs = nowMs() + SUCCESS_COOLDOWN_MS
            failureBackoffMs = INITIAL_FAILURE_BACKOFF_MS
            if (!isEnabled() || !AppUpdateRepository.isNewerVersion(release.version, currentVersion())) return
            if (lastNotifiedVersion() == release.version) return
            if (postNotification(release)) recordNotifiedVersion(release.version)
        } finally {
            mutex.unlock()
        }
    }

    private companion object {
        const val SUCCESS_COOLDOWN_MS = 5 * 60_000L
        const val INITIAL_FAILURE_BACKOFF_MS = 60_000L
        const val MAX_FAILURE_BACKOFF_MS = 15 * 60_000L
    }
}
