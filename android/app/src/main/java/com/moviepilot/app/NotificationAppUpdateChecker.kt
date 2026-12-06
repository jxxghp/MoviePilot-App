package com.moviepilot.app

import com.moviepilot.feature.settings.AppReleaseInfo
import com.moviepilot.feature.settings.AppUpdateRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex

/** 通知点击等同显式手动检查：忽略自动开关、普通冷却和水位，但仍走仓库的可信查询及持久限流。 */
internal class NotificationAppUpdateChecker(
    private val currentVersion: () -> String,
    private val fetchLatestRelease: suspend () -> AppReleaseInfo,
    private val requestManualPrompt: (AppReleaseInfo) -> Boolean,
    private val reportMessage: (String) -> Boolean,
) {
    private val mutex = Mutex()

    /** 连续点击不排队；取消后不再交付弹窗或错误，且不会发起下载、安装或外部链接。 */
    suspend fun check(): Boolean {
        if (!mutex.tryLock()) return false
        try {
            currentCoroutineContext().ensureActive()
            return try {
                val release = fetchLatestRelease()
                currentCoroutineContext().ensureActive()
                if (AppUpdateRepository.isNewerVersion(release.version, currentVersion())) {
                    requestManualPrompt(release)
                } else {
                    reportMessage("当前已是最新版本（v${currentVersion()}）")
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                currentCoroutineContext().ensureActive()
                // 网络异常可能包含更新代理地址和认证信息，不把原始异常展示到全局界面。
                reportMessage("检查更新失败，请检查更新代理或网络设置，稍后重试（如遇 GitHub 限流需等待恢复）")
            }
        } finally {
            mutex.unlock()
        }
    }
}
