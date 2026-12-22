package com.moviepilot.app

import com.moviepilot.feature.settings.AppReleaseInfo
import com.moviepilot.feature.settings.AppUpdateRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex

/** 已从可信仓库获取的元数据及成功时间，用于后台发现版本后在冷却期内交给前台。 */
internal data class CachedAppUpdateRelease(val release: AppReleaseInfo, val fetchedAtMs: Long)

/** 前后台共用在途门控与退避；前台展示和后台通知分别维护水位，互不压制。 */
internal class AutomaticAppUpdateChecker(
    private val isEnabled: () -> Boolean,
    private val currentVersion: () -> String,
    private val fetchLatestRelease: suspend () -> AppReleaseInfo,
    private val lastNotifiedVersion: () -> String?,
    private val postNotification: (AppReleaseInfo) -> Boolean,
    private val recordNotifiedVersion: (String) -> Unit,
    private val nowMs: () -> Long,
    private val isForeground: () -> Boolean = { false },
    private val lastForegroundPromptVersion: () -> String? = { null },
    private val requestForegroundPrompt: (AppReleaseInfo, () -> Boolean, () -> Unit) -> Boolean = { _, _, _ -> false },
    private val recordForegroundPromptVersion: (String) -> Unit = {},
    private val readCachedRelease: () -> CachedAppUpdateRelease? = { null },
    private val recordCachedRelease: (CachedAppUpdateRelease) -> Unit = {},
) {
    private val mutex = Mutex()
    private val automaticGeneration = java.util.concurrent.atomic.AtomicLong()
    private var nextCheckAtMs: Long? = null
    private var failureBackoffMs = INITIAL_FAILURE_BACKOFF_MS
    private var cachedRelease: CachedAppUpdateRelease? = null

    /** 关闭开关时撤销本次在途结果及尚未真正展示的请求；重新开启不会复活旧请求。 */
    fun invalidateAutomaticRequests() {
        automaticGeneration.incrementAndGet()
    }

    /** 在途不排队；成功冷却五分钟，普通失败一至十五分钟退避，前台可直接展示冷却内缓存。 */
    suspend fun check() {
        if (!mutex.tryLock()) return
        try {
            val context = currentCoroutineContext()
            context.ensureActive()
            if (!isEnabled()) return
            val generation = automaticGeneration.get()
            // 投递前由本协程复查取消；Host 接纳后的 pending 已转交 UI，不绑定已结束的查询 Job。
            val isAllowed = { isEnabled() && automaticGeneration.get() == generation }
            val cached = cachedRelease ?: readCachedRelease()?.also { cachedRelease = it }
            val freshCache = cached?.takeIf { nowMs() - it.fetchedAtMs in 0 until SUCCESS_COOLDOWN_MS }
            if (freshCache != null) {
                // 已后台通知不等于已前台展示；冷启动和回前台都无需再发请求。
                if (isForeground()) deliver(freshCache.release, isAllowed)
                return
            }
            if (nextCheckAtMs?.let { nowMs() < it } == true) return
            val release = try {
                fetchLatestRelease().also { context.ensureActive() }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                context.ensureActive()
                if (!isAllowed()) return
                nextCheckAtMs = nowMs() + failureBackoffMs
                failureBackoffMs = (failureBackoffMs * 2).coerceAtMost(MAX_FAILURE_BACKOFF_MS)
                throw error
            }
            context.ensureActive()
            if (!isAllowed()) return
            val successfulRelease = CachedAppUpdateRelease(release, nowMs())
            cachedRelease = successfulRelease
            recordCachedRelease(successfulRelease)
            nextCheckAtMs = successfulRelease.fetchedAtMs + SUCCESS_COOLDOWN_MS
            failureBackoffMs = INITIAL_FAILURE_BACKOFF_MS
            deliver(release, isAllowed)
        } finally {
            mutex.unlock()
        }
    }

    private suspend fun deliver(release: AppReleaseInfo, isAllowed: () -> Boolean) {
        currentCoroutineContext().ensureActive()
        if (!isAllowed() || !AppUpdateRepository.isNewerVersion(release.version, currentVersion())) return
        if (isForeground()) {
            if (lastForegroundPromptVersion() == release.version) return
            val mayShow = {
                isAllowed() && AppUpdateRepository.isNewerVersion(release.version, currentVersion())
            }
            val recorded = java.util.concurrent.atomic.AtomicBoolean()
            requestForegroundPrompt(release, mayShow) {
                // 接纳 pending 不代表可见，只有全局 Host 真正展示后才写入前台水位。
                if (mayShow() && recorded.compareAndSet(false, true)) recordForegroundPromptVersion(release.version)
            }
        } else if (lastNotifiedVersion() != release.version && isAllowed() && postNotification(release)) {
            recordNotifiedVersion(release.version)
        }
    }

    private companion object {
        const val SUCCESS_COOLDOWN_MS = 5 * 60_000L
        const val INITIAL_FAILURE_BACKOFF_MS = 60_000L
        const val MAX_FAILURE_BACKOFF_MS = 15 * 60_000L
    }
}
