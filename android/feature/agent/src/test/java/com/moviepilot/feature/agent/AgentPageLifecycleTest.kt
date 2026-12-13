package com.moviepilot.feature.agent

import com.moviepilot.rustbridge.AgentConversationController
import com.moviepilot.rustbridge.AgentConversationHistory
import com.moviepilot.rustbridge.AgentConversationPresentation
import com.moviepilot.rustbridge.AgentConversationService
import com.moviepilot.rustbridge.NativeAgentSseFrame
import com.moviepilot.rustcore.SseEventFfi
import java.util.concurrent.Executors
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.flow
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test

/** 使用生产 Controller 与页面系统返回门禁，核对真实生命周期代次而非字符串身份。 */
class AgentPageLifecycleTest {
    /** 文件选择器停止宿主后可返回同一页面，同时必须领取全新秘密展示周期。 */
    @Test fun systemPickerWaitsForSamePageToBecomeVisibleAgain() = scenario {
        val original = controller.state.value
        controller.detachPresentation(owner)
        val result = async { gate.awaitPresentation(original.conversationEpoch) }
        yield()
        assertFalse(result.isCompleted)
        assertFalse(controller.isPresentationCurrent(original.presentationEpoch))
        owner = controller.attachPresentation()
        val resumed = withTimeout(1_000) { result.await() }
        assertNotNull(resumed)
        assertNotEquals(original.presentationEpoch, resumed)
        assertTrue(controller.isPresentationCurrent(requireNotNull(resumed)))
    }

    /** 后台主流合法 start 规范化别名仍属原会话，返回后使用当前 canonical 路由。 */
    @Test fun confirmedStartAliasRemainsEligibleForTheOriginalSystemReturn() = scenario {
        assertTrue(controller.send(buildJsonObject { put("text", "问题") }))
        val original = controller.state.value
        controller.detachPresentation(owner)
        val result = async { gate.awaitPresentation(original.conversationEpoch) }
        yield()
        service.frames.send(NativeAgentSseFrame(SseEventFfi("message",
            """{"type":"start","session_id":"canonical","assistant_message_id":"wire"}""", null, false), null))
        withTimeout(1_000) { while (controller.sessionId != "canonical") yield() }
        assertEquals(original.conversationEpoch, controller.state.value.conversationEpoch)
        assertFalse(result.isCompleted)
        owner = controller.attachPresentation()
        val resumed = withTimeout(1_000) { result.await() }
        assertNotNull(resumed)
        assertEquals("canonical", controller.sessionId)
        assertTrue(controller.isPresentationCurrent(requireNotNull(resumed)))
    }

    /** 不停止宿主的权限窗口可立即返回当前展示，避免无必要地丢失授权结果。 */
    @Test fun permissionResultCanResumeAnAlreadyVisiblePage() = scenario {
        val current = controller.state.value
        assertEquals(current.presentationEpoch, gate.awaitPresentation(current.conversationEpoch))
    }

    /** 会话切走再切回相同字符串仍撤销旧选择结果，不能仅比较 session_id。 */
    @Test fun switchingAwayAndBackRejectsTheOriginalPickerResult() = scenario {
        val original = controller.state.value
        controller.detachPresentation(owner)
        val result = async { gate.awaitPresentation(original.conversationEpoch) }
        yield()
        controller.newSession("other")
        controller.newSession(original.sessionId)
        owner = controller.attachPresentation()
        assertNull(withTimeout(1_000) { result.await() })
        assertNull(gate.awaitPresentation(original.conversationEpoch))
    }

    /** 真正离页即使复用同一缓存 Controller 再次进入，也不能接收旧系统返回。 */
    @Test fun disposedPageCannotClaimANewPagesVisibleEpoch() = scenario {
        val original = controller.state.value
        controller.detachPresentation(owner)
        val result = async { gate.awaitPresentation(original.conversationEpoch) }
        yield()
        gate.dispose()
        owner = controller.attachPresentation()
        val nextPage = AgentPageActivityReturnGate(controller)
        assertNull(withTimeout(1_000) { result.await() })
        assertNull(gate.awaitPresentation(original.conversationEpoch))
        assertNotNull(nextPage.awaitPresentation(original.conversationEpoch))
        nextPage.dispose()
    }

    /** 认证撤销使后台等待终止，不能因同页面重新可见接收旧账号附件。 */
    @Test fun revokedAuthenticationTerminatesPendingSystemReturn() = scenario {
        val original = controller.state.value
        controller.detachPresentation(owner)
        val result = async { gate.awaitPresentation(original.conversationEpoch) }
        yield()
        service.current = false
        controller.dispose()
        assertNull(withTimeout(1_000) { result.await() })
    }

    /** 首次随机草稿既不读取不存在的历史，也不提前覆盖已保存会话偏好。 */
    @Test fun freshRandomDraftIsNeitherRestoredNorPersisted() = scenario {
        val startup = AgentPageSessionStartup(null) { "random-uncreated" }
        val state = AgentConversationPresentation(sessionId = startup.initialSessionId, attached = true)
        assertNull(startup.sessionToRestore(state, messagesEmpty = true, initialPromptBlank = true))
        assertTrue(service.remembered.isEmpty())
        controller.newSession(startup.initialSessionId)
        assertEquals(listOf<String?>(null), service.remembered)
        assertTrue(controller.send(buildJsonObject { put("text", "问题") }))
        assertEquals("random-uncreated", service.remembered.last())
    }

    /** 页面销毁后才收到 start，重开仍展示这次提问、后台回复和未发送的追问。 */
    @Test fun newPageResumesCanonicalSessionWithoutReplayingTheQuestion() = scenario {
        assertTrue(controller.send(buildJsonObject { put("text", "问题") }))
        controller.updateDraft("还想问", owner)
        controller.detachPresentation(owner)
        gate.dispose()
        service.frames.send(NativeAgentSseFrame(SseEventFfi("message",
            """{"type":"start","session_id":"canonical","assistant_message_id":"wire"}""", null, false), null))
        service.frames.send(NativeAgentSseFrame(SseEventFfi("message",
            """{"type":"delta","content":"正在回答"}""", null, false), null))
        withTimeout(1_000) { while (controller.messages.last().content != "正在回答") yield() }
        assertEquals(listOf("s", "canonical"), service.remembered)
        val nextPage = AgentPageSessionStartup(service.remembered.last()) { error("不应新建") }
        val previousOwner = owner
        owner = controller.attachPresentation()
        controller.updateDraft("旧页面", previousOwner)
        assertEquals("还想问", controller.draft)
        assertNull(nextPage.sessionToRestore(controller.state.value, controller.messages.isEmpty(), true))
        assertEquals(listOf("问题", "正在回答"), controller.messages.map { it.content })
        assertTrue(controller.state.value.busy)
        service.frames.send(NativeAgentSseFrame(SseEventFfi("message",
            """{"type":"done","assistant_message_id":"wire"}""", null, false), null))
        withTimeout(1_000) { while (controller.state.value.busy) yield() }
        assertEquals("还想问", controller.draft)
        assertTrue(controller.send(buildJsonObject { put("text", controller.draft) }))
        assertEquals("", controller.draft)
        controller.updateDraft("新问题", owner)
        controller.newSession("fresh")
        assertEquals("", controller.draft)
        assertTrue(controller.messages.isEmpty())
        assertNull(service.remembered.last())
    }

    /** 恢复来源在写偏好之前捕获；已缓存、用户切换或正在加载均不重复打开旧历史。 */
    @Test fun onlyCapturedSavedSessionCanBeRestoredBeforeUserActivity() {
        val startup = AgentPageSessionStartup("saved") { error("should not create a random ID") }
        val state = AgentConversationPresentation(sessionId = "saved")
        assertEquals("saved", startup.sessionToRestore(state, true, true))
        assertNull(startup.sessionToRestore(state.copy(sessionId = "another"), true, true))
        assertNull(startup.sessionToRestore(state.copy(conversationEpoch = 2), true, true))
        assertNull(startup.sessionToRestore(state.copy(sessionEstablished = true), true, true))
        assertNull(startup.sessionToRestore(state.copy(loading = true), true, true))
        assertNull(startup.sessionToRestore(state.copy(busy = true), true, true))
        assertNull(startup.sessionToRestore(state, false, true))
        assertNull(startup.sessionToRestore(state, true, false))
    }

    /** 系统返回已进入新周期后，延迟的重组同步不能再次取消这次新上传。 */
    @Test fun delayedCompositionCleanupCannotCancelTheResumedUpload() {
        val cleanup = AgentPageVisibleOperationCleanup()
        val initial = AgentConversationPresentation(sessionId = "s", attached = true, presentationEpoch = 1)
        var clears = 0
        cleanup.synchronize(initial) { clears++ }
        cleanup.synchronize(initial.copy(attached = false, presentationEpoch = 2)) { clears++ }
        val resumed = initial.copy(presentationEpoch = 3)
        cleanup.synchronize(resumed) { clears++ }
        var currentUploadCancelled = false
        cleanup.synchronize(resumed.copy(sessionId = "canonical")) { currentUploadCancelled = true }
        assertEquals(3, clears)
        assertFalse(currentUploadCancelled)
        cleanup.synchronize(resumed.copy(conversationEpoch = 1)) { currentUploadCancelled = true }
        assertTrue(currentUploadCancelled)
    }

    /** 场景所有命令、生命周期及异步等待均在同一串行 owner 上执行。 */
    private fun scenario(block: suspend Environment.() -> Unit) = runBlocking {
        Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            withContext(dispatcher) {
                val environment = Environment(dispatcher, currentCoroutineContext())
                try { environment.block() } finally { environment.gate.dispose(); environment.controller.dispose() }
            }
        }
    }

    /** 不替代 Controller；仅提供未被这些场景调用的网络效果。 */
    private class Environment(
        dispatcher: CoroutineDispatcher, override val coroutineContext: kotlin.coroutines.CoroutineContext,
    ) : CoroutineScope {
        val service = Service()
        val controller = AgentConversationController(service, "scope", "s", dispatcher)
        val gate = AgentPageActivityReturnGate(controller)
        var owner = controller.attachPresentation()
    }

    /** 生命周期与别名回归仅控制 FFI 事件，意外读取历史或提交回调应直接失败。 */
    private class Service : AgentConversationService {
        var current = true
        val remembered = mutableListOf<String?>()
        /** 记录控制器实际写入的会话偏好。 */
        override fun rememberSession(sessionId: String?) { remembered.add(sessionId) }
        val frames = Channel<NativeAgentSseFrame>(Channel.UNLIMITED)
        /** 认证替身仅控制固定作用域是否仍有效。 */
        override fun isCurrentScope(): Boolean = current
        /** 测试不得因生命周期变化而读取任何历史。 */
        override suspend fun history(sessionId: String): AgentConversationHistory = error("unexpected history")
        /** 测试不得因系统窗口返回而执行回调。 */
        override suspend fun callback(payload: JsonObject): JsonElement = error("unexpected callback")
        /** 测试不需要停止后台任务。 */
        override suspend fun stop(sessionId: String): Boolean = error("unexpected stop")
        /** 仅转交合成 FFI 帧，仍由生产 Controller 与规范 adapter 验证身份。 */
        override fun stream(payload: JsonObject): Flow<NativeAgentSseFrame> = flow {
            for (frame in frames) emit(frame)
        }
    }
}
