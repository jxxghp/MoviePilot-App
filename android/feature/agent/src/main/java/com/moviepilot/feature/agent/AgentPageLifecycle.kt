package com.moviepilot.feature.agent

import com.moviepilot.rustbridge.AgentConversationController
import com.moviepilot.rustbridge.AgentConversationPresentation
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first

/** 区分组合页面寿命与短暂后台，系统选择器返回只能续接原页面、原会话。 */
internal class AgentPageActivityReturnGate(private val controller: AgentConversationController) {
    private val alive = MutableStateFlow(true)
    /** 页面被移出组合后永不重新激活，重新进入必须创建新的 gate。 */
    val isActive: Boolean get() = alive.value

    /** 真正离页或认证替换立即撤销所有尚未返回的系统请求。 */
    fun dispose() { alive.value = false }

    /** 后台不沿用旧秘密展示周期；等待同一会话重新可见后领取新展示代次。 */
    suspend fun awaitPresentation(conversationEpoch: Long): Long? {
        val (active, state) = combine(alive, controller.state) { active, state -> active to state }.first { (active, state) ->
            !active || !controller.isConversationCurrent(conversationEpoch) || state.attached
        }
        return state.presentationEpoch.takeIf {
            active && controller.isConversationCurrent(conversationEpoch) &&
                controller.isPresentationCurrent(it)
        }
    }
}

/** 启动时只捕获一次已保存身份，后续偏好写入不能把随机草稿伪装成可恢复历史。 */
internal class AgentPageSessionStartup(savedSessionId: String?, newSessionId: () -> String) {
    private val savedSessionId = savedSessionId?.takeIf { it.isNotBlank() }
    /** 尚未发送的随机身份只用于当前草稿，不据此请求服务端历史。 */
    val initialSessionId: String = this.savedSessionId ?: newSessionId()

    /** 已缓存、已发送、用户切换或已有内容的 Controller 不重新恢复旧偏好。 */
    fun sessionToRestore(state: AgentConversationPresentation, messagesEmpty: Boolean, initialPromptBlank: Boolean): String? =
        savedSessionId?.takeIf {
            state.sessionId == initialSessionId && state.conversationEpoch == 0L && !state.sessionEstablished &&
                !state.busy && !state.loading && !state.disposed && messagesEmpty && initialPromptBlank
        }
}

/** 仅已读取成功或已接受发送的会话可持久化，未创建的随机草稿不覆盖偏好。 */
internal fun agentSessionIdToPersist(state: AgentConversationPresentation): String? =
    state.sessionId.takeIf { state.sessionEstablished && !state.disposed }

/** 清理以当前归属执行一次，延迟重组不得误取消刚在新可见周期开始的上传。 */
internal class AgentPageVisibleOperationCleanup {
    private var identity: Pair<Long, Long>? = null

    /** 捕获动作与生命周期同步都先领取当前归属，再清理先前代次的临时状态。 */
    fun synchronize(state: AgentConversationPresentation, clear: () -> Unit) {
        val current = state.conversationEpoch to state.presentationEpoch
        if (identity == current) return
        identity = current
        clear()
    }
}
