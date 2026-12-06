package com.moviepilot.feature.settings

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** 单个前台更新请求；回调仅由处于前台的全局弹窗宿主确认展示后调用。 */
internal data class AppUpdatePrompt(
    val id: Long,
    val release: AppReleaseInfo? = null,
    val message: String? = null,
    internal val isAllowed: () -> Boolean = { true },
    internal val onShown: () -> Unit = {},
)

/** 单个活动窗口配合有界等待队列，避免更新入口叠窗或丢失后到的显式查询结果。 */
internal class AppUpdatePromptQueue {
    private val mutablePending = MutableStateFlow<AppUpdatePrompt?>(null)
    val pending: StateFlow<AppUpdatePrompt?> = mutablePending.asStateFlow()
    private var nextId = 0L
    private var shownId: Long? = null
    // 当前窗口不会被替换；至多保留一个最新版本及一条显式检查消息，关闭后续投递。
    private val waiting = mutableListOf<AppUpdatePrompt>()

    @Synchronized
    fun request(
        release: AppReleaseInfo? = null,
        message: String? = null,
        isAllowed: () -> Boolean = { true },
        onShown: () -> Unit = {},
        manual: Boolean = false,
    ): Boolean {
        if (!isAllowed()) return false
        val existing = mutablePending.value
        if (existing != null) {
            if (release != null && existing.release?.version == release.version) {
                // 保持窗口/下载身份；新代请求不能沿用已失效旧代的唯一守卫。
                if (shownId == existing.id) {
                    // 同版本已经实际展示，可以立即确认新请求，而不再排第二个窗口。
                    onShown()
                } else mutablePending.value = merge(existing, isAllowed, onShown, manual)
                return true
            }
            val request = AppUpdatePrompt(++nextId, release, message, isAllowed, onShown)
            if (release != null) {
                val queued = waiting.firstOrNull { it.release != null }
                if (queued?.release?.version == release.version) {
                    waiting[waiting.indexOf(queued)] = merge(queued, isAllowed, onShown, manual)
                    return true
                }
                if (queued?.release != null && !AppUpdateRepository.isNewerVersion(release.version, queued.release.version)) return true
                waiting.removeAll { it.release != null }
            } else waiting.removeAll { it.message != null }
            waiting += request
            return true
        }
        mutablePending.value = AppUpdatePrompt(++nextId, release, message, isAllowed, onShown)
        return true
    }

    private fun merge(
        existing: AppUpdatePrompt,
        isAllowed: () -> Boolean,
        onShown: () -> Unit,
        manual: Boolean,
    ): AppUpdatePrompt {
        val previousAllowed = existing.isAllowed
        return existing.copy(
            isAllowed = { manual || previousAllowed() || isAllowed() },
            onShown = {
                // 仅对仍有效的请求回执，不能复活开关关闭前的自动检查水位。
                if (previousAllowed()) existing.onShown()
                if (isAllowed()) onShown()
            },
        )
    }

    @Synchronized
    fun isAllowed(id: Long): Boolean = mutablePending.value?.let { it.id == id && it.isAllowed() } == true

    @Synchronized
    fun markShown(id: Long): Boolean {
        val prompt = mutablePending.value ?: return false
        if (prompt.id != id) return false
        // 已经展示并由用户操作的窗口不再依附短命的自动检查 Job。
        if (shownId == id) return true
        if (!prompt.isAllowed()) return false
        shownId = id
        prompt.onShown()
        return true
    }

    @Synchronized
    fun dismiss(id: Long) {
        if (mutablePending.value?.id == id) {
            shownId = null
            var next: AppUpdatePrompt? = null
            while (waiting.isNotEmpty() && next == null) {
                next = waiting.removeAt(0).takeIf { it.isAllowed() }
            }
            mutablePending.value = next
        }
    }
}

/** 全应用共用更新窗口入口；仅传递受信任查询结果，不接受来自通知的 APK 地址。 */
object AppUpdatePromptCoordinator {
    private val queue = AppUpdatePromptQueue()
    internal val pending: StateFlow<AppUpdatePrompt?> = queue.pending

    /** 手动检查始终可提示同一版本，但不会覆盖另一个正在处理的更新。 */
    fun requestManual(release: AppReleaseInfo): Boolean = queue.request(release = release, manual = true)

    /** 自动检查只排队，不在此处写入已展示水位。 */
    fun requestAutomatic(release: AppReleaseInfo, isAllowed: () -> Boolean, onShown: () -> Unit): Boolean =
        queue.request(release = release, isAllowed = isAllowed, onShown = onShown)

    /** 通知点击等入口的检查结果使用同一前台宿主显示，避免在后台拉起界面。 */
    fun reportMessage(message: String): Boolean = queue.request(message = message)

    internal fun isAllowed(id: Long): Boolean = queue.isAllowed(id)
    internal fun markShown(id: Long): Boolean = queue.markShown(id)
    internal fun dismiss(id: Long) = queue.dismiss(id)
}
