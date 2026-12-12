package com.moviepilot.rustbridge

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

/** 执行生产归约器的身份、顺序、原子性及终态边界，不代替 HTTP 和设备交互。 */
class AgentConversationAdapterTest {
    /** 固定小数时钟，所有正常状态只存于生产 adapter.messages。 */
    private fun adapter(vararg messages: AgentConversationMessage) =
        AgentConversationAdapter("scope", "session", messages.toList()) { 1000.25 }

    /** 构造独立合法 wire 消息，缺省只由生产 codec 规范化。 */
    private fun message(id: String, role: String = "assistant", extra: String = ""): AgentConversationMessage =
        AgentConversationCodec.message(Json.parseToJsonElement(
            """{"id":"$id","role":"$role","createdAt":1.5,"content":""$extra}""",
        ))

    /** 将 JSON 经过生产事件入口，测试不直接修改归约器内部请求状态。 */
    private fun apply(
        adapter: AgentConversationAdapter, context: AgentConversationRunContext,
        event: String, header: String? = null, name: String = "message",
    ): AgentConversationApplyResult = adapter.apply(name, event, header, context)

    /** 建立不同的稳定 UI 身份和服务端 wire 身份。 */
    private fun start(
        adapter: AgentConversationAdapter, run: String = "main", ui: String = "local",
        wire: String = "wire", user: String = "",
    ): AgentConversationRunContext = adapter.registerRequest(run, ui, user).also {
        apply(adapter, it, """{"type":"start","session_id":"session","assistant_message_id":"$wire"}""")
    }

    /** 生成完整补充输入，显示消息和工具续答身份由服务端提供。 */
    private fun steering(id: String = "stable", continuation: String = "after"): String =
        """{"type":"steering","status":"applied","message_id":"$id","assistant_message_id":"wire","continuation_message_id":"$continuation","display_message":{"id":"server-user","role":"user","createdAt":500.5,"content":"补充","steering_message_id":"$id","segments":[{"type":"text","content":"补充"}]}}"""

    /** 合法替换快照明确包含六个被替换字段。 */
    private fun replacement(content: String = "new"): String =
        """{"id":"wire","content":"$content","status":"done","tools":[],"attachments":[],"choices":[],"segments":[]}"""

    /** 获取独立 wire 快照以比较失败前后的可观察状态。 */
    private fun encoded(adapter: AgentConversationAdapter): JsonArray =
        AgentConversationCodec.encodeMessages(adapter.messages)

    /** 完整解码历史，测试不使用宽松手工对象绕过生产合同。 */
    private fun history(content: String = "历史", processing: Boolean = false, session: String = "session") =
        AgentConversationCodec.history(Json.parseToJsonElement(
            """{"session_id":"$session","is_processing":$processing,"messages":[{"id":"wire","role":"assistant","createdAt":1.5,"content":"$content"}]}""",
        ))

    /** 各种已知坏帧在空状态和已有助手中均不得创建半次消息或改终态。 */
    @Test fun malformedKnownFramesRejectAtomicallyBeforeRouting() {
        val malformed = listOf(
            """{"type":"delta","content":123}""",
            """{"type":"delta","content":null}""",
            """{"type":"delta"}""",
            """{"type":"delta","content":false,"delta":"valid alias"}""",
            """{"type":"tool","tool_id":"t","status":"not-a-state"}""",
            """{"type":"tool","message":false}""",
            """{"type":"tool","tool_id":"","status":"running"}""",
            """{"type":"thinking","status":"done","elapsed_ms":-1}""",
            """{"type":"thinking","status":"running","started_at":true}""",
            """{"type":"thinking","status":"error"}""",
            """{"type":"thinking","elapsed_ms":1}""",
            """{"type":"start","assistant_message_id":"wire"}""",
            """{"type":"start","session_id":5}""",
            """{"type":"attachment","attachment":{"kind":"file","url":"url","size":-1}}""",
            """{"type":"attachment","attachment":{"kind":"file","url":"url","size":true}}""",
            """{"type":"attachment","attachment":{"kind":"file","url":"url","sha256":"wrong"}}""",
            """{"type":"choice","choice":{"id":"c","prompt":7}}""",
            """{"type":"choice","choice":{"id":"c","buttons":[{"label":"","callback_data":"data"}]}}""",
            """{"type":"message_update","target_message":${replacement().replace("\"new\"", "123")}}""",
            """{"type":"message_update","target_message":${replacement().replace("\"tools\":[]", "\"tools\":[{\"id\":\"t\",\"message\":false}]")}}""",
            """{"type":"steering","status":"applied","message_id":"stable","continuation_message_id":"after"}""",
            steering().replace("\"createdAt\":500.5", "\"createdAt\":\"bad\""),
            steering().replace("\"role\":\"user\"", "\"role\":\"assistant\""),
            """{"type":"interaction-protected","content":123}""",
            """{"type":"done","content":false}""",
            """{"type":"error","message":false}""",
            """{"type":123,"content":"text"}""",
            """{"type":"delta","content":"text","unknown":true}""",
        )
        for (populated in listOf(false, true)) for (frame in malformed) {
            val a = if (populated) adapter(message("local", extra = ",\"status\":\"streaming\",\"thinking\":true")) else adapter()
            a.setProtectedPresentationActive(true)
            val c = a.registerRequest("main", "local")
            val before = encoded(a)
            assertThrows("populated=$populated frame=$frame", IllegalArgumentException::class.java) {
                apply(a, c, frame, "steering")
            }
            assertEquals(before, encoded(a))
            assertTrue(a.isRequestOpen(c))
            assertTrue(a.protectedDeliveries.isEmpty())
            // 坏帧携带 steering 头也不能提前把请求路由改成 ACK 通道。
            apply(a, c, """{"type":"delta","content":"normal"}""")
            assertEquals("normal", a.messages.last().content)
        }
    }

    /** 未知扩展可忽略，坏 JSON 明确失败；明确终态后拒绝迟到正文。 */
    @Test fun unknownMalformedAndLateFramesHaveDistinctOutcomes() {
        val a = adapter()
        val c = a.registerRequest("main", "local")
        assertEquals("ignored", apply(a, c, """{"type":"future","assistant_message_id":false,"content":[1,2]}""").kind)
        assertThrows(IllegalArgumentException::class.java) { apply(a, c, "{broken}") }
        assertTrue(a.messages.isEmpty())
        apply(a, c, """{"type":"delta","content":"partial"}""")
        a.apply("message", "[DONE]", null, c)
        assertEquals("done", a.messages.single().status)
        assertEquals("ignored", apply(a, c, """{"type":"delta","content":"late"}""").kind)
        assertEquals("partial", a.messages.single().content)
        assertEquals("ignored", a.finishRequest(c).kind)
    }

    /** 默认 message 使用 JSON type，命名事件也支持旧版省略 type 的合法帧。 */
    @Test fun defaultAndNamedEventsUseTheSameValidatedReducer() {
        val a = adapter()
        val c = a.registerRequest("main", "local")
        apply(a, c, """{"content":"中文🙂"}""", name = "delta")
        apply(a, c, """{"type":"delta","delta":"after"}""")
        assertEquals("中文🙂after", a.messages.single().content)
        assertEquals(1000.25, a.messages.single().createdAt, 0.0)
        assertEquals("ignored", apply(a, c, """{"type":"future"}""", name = "delta").kind)
    }

    /** wire 身份与 UI 身份互不冒充，也不能抢占另一会话历史气泡。 */
    @Test fun explicitAssistantMustBelongToItsRequest() {
        val a = adapter(message("history"))
        val c = start(a)
        val before = encoded(a)
        assertEquals("recoveryRequired", apply(a, c, """{"type":"delta","assistant_message_id":"local","content":"wrong"}""").kind)
        assertEquals("recoveryRequired", apply(a, c, """{"type":"delta","assistant_message_id":"history","content":"wrong"}""").kind)
        assertEquals("recoveryRequired", apply(a, c, """{"type":"start","session_id":"other","assistant_message_id":"history"}""").kind)
        assertEquals("session", a.sessionId)
        assertEquals(before, encoded(a))
        apply(a, c, """{"type":"delta","assistant_message_id":"wire","content":"right"}""")
        assertEquals("local", a.currentMessage(c)?.uiId)
        assertEquals("wire", a.currentMessage(c)?.id)
    }

    /** 初次登记可绑定已有助手，但服务端 start 不得把用户行改造成助手。 */
    @Test fun initialAssistantBindingPreservesRowIdentityWithoutClaimingUser() {
        val a = adapter(message("existing"))
        val c = start(a, ui = "existing", wire = "wire")
        assertEquals(1, a.messages.size)
        assertEquals("existing", a.currentMessage(c)?.uiId)
        val b = adapter(message("user", "user"))
        val user = b.registerRequest("main", "user")
        val before = encoded(b)
        assertEquals("recoveryRequired", apply(b, user, """{"type":"start","session_id":"other","assistant_message_id":"wire"}""").kind)
        assertEquals(before, encoded(b))
        assertEquals("session", b.sessionId)
    }

    /** 活动初始身份与 continuation 身份都不可借 register 或 beginRun 抢占。 */
    @Test fun activeAssistantIdentityCannotBeReusedOrBypassedByReplacingRun() {
        val a = adapter()
        val c = start(a)
        val before = encoded(a)
        assertThrows(IllegalArgumentException::class.java) { a.registerRequest("fresh", "local") }
        assertThrows(IllegalArgumentException::class.java) { a.beginRun("fresh", "local") }
        assertEquals(before, encoded(a))
        assertEquals(c, a.activeRun)
        assertTrue(a.isRequestOpen(c))
        apply(a, c, steering())
        assertThrows(IllegalArgumentException::class.java) { a.registerRequest("fresh", "after") }
        apply(a, c, """{"type":"delta","assistant_message_id":"after","content":"continuation"}""")
        assertEquals("continuation", a.currentMessage(c)?.content)
    }

    /** 同 runId 的新登记仍有新序号，旧上下文不能写入新助手。 */
    @Test fun reusedRunIdRejectsOldGeneration() {
        val a = adapter()
        val old = a.registerRequest("same", "old-ui")
        val fresh = a.registerRequest("same", "fresh-ui")
        assertFalse(a.isCurrent(old))
        assertTrue(a.isCurrent(fresh))
        assertEquals("ignored", apply(a, old, """{"type":"delta","content":"late"}""").kind)
        apply(a, fresh, """{"type":"delta","content":"fresh"}""")
        assertEquals("fresh", a.messages.single().content)
        assertEquals("fresh-ui", a.messages.single().uiId)
    }

    /** 同工具名和调用 ID 在历史、双主流中隔离，旧终态不收口新主流。 */
    @Test fun parallelRunsAndHistoryKeepToolOwnershipSeparate() {
        val a = adapter(message("history", extra = ",\"tools\":[{\"id\":\"same\",\"message\":\"old\",\"status\":\"running\"}]"))
        val old = start(a, "old", "old-ui", "old-wire")
        val fresh = start(a, "fresh", "new-ui", "new-wire")
        apply(a, old, """{"type":"tool","tool_id":"same","status":"done","assistant_message_id":"old-wire"}""")
        apply(a, fresh, """{"type":"tool","tool_id":"same","status":"running","assistant_message_id":"new-wire"}""")
        apply(a, old, """{"type":"done"}""")
        assertEquals(listOf("running", "done", "running"), a.messages.map { it.tools.single().status })
        assertTrue(a.hasOpenRequests)
        assertTrue(a.isRequestOpen(fresh))
    }

    /** 工具前后的文本保持顺序，已结束的结构化工具不能被重复 running 复活。 */
    @Test fun structuredToolsAndTextPreserveArrivalOrder() {
        val a = adapter()
        val c = start(a)
        apply(a, c, """{"type":"delta","content":"before"}""")
        apply(a, c, """{"type":"tool","tool_id":"t","tool_name":"search","message":"=> searching","status":"running"}""")
        apply(a, c, """{"type":"delta","content":"after"}""")
        assertEquals("running", a.messages.single().tools.single().status)
        apply(a, c, """{"type":"tool","tool_id":"t","status":"done"}""")
        apply(a, c, """{"type":"tool","tool_id":"t","status":"running"}""")
        assertEquals("done", a.messages.single().tools.single().status)
        assertEquals("searching", a.messages.single().tools.single().message)
        assertEquals(listOf("text", "tool", "text"), a.messages.single().segments.map { it.type })
        assertEquals("beforeafter", a.messages.single().content)
    }

    /** 旧无身份工具在下一正文抵达时完成，结构化工具缺少结束必须报告失败。 */
    @Test fun legacyAndStructuredToolsHaveDifferentCompletionRules() {
        val a = adapter()
        val c = start(a)
        apply(a, c, """{"type":"tool","message":"legacy"}""")
        apply(a, c, """{"type":"delta","content":"text"}""")
        apply(a, c, """{"type":"tool","tool_id":"structured","status":"running"}""")
        apply(a, c, """{"type":"done"}""")
        assertEquals(listOf("done", "error"), a.messages.single().tools.map { it.status })
        assertEquals("done", a.messages.single().status)
    }

    /** 没有业务终态的 EOF 既不伪造成功，也不会影响另一条开放请求。 */
    @Test fun eofFailsOnlyItsOwnPartialContentAndTools() {
        val a = adapter()
        val old = start(a, "old", "old-ui", "old-wire")
        val fresh = start(a, "fresh", "new-ui", "new-wire")
        apply(a, old, """{"type":"delta","content":"partial"}""")
        apply(a, old, """{"type":"tool","tool_id":"t","status":"running"}""")
        val result = a.finishRequest(old)
        assertTrue(result.isError)
        assertEquals("partial", a.messages[0].content)
        assertEquals("error", a.messages[0].status)
        assertEquals("error", a.messages[0].tools.single().status)
        assertTrue(a.isRequestOpen(fresh))
        assertEquals("streaming", a.messages[1].status)
    }

    /** 真实控制头决定 ACK：不制造空助手，ACK done 也不关闭主流。 */
    @Test fun acknowledgementChannelUsesHeaderWithoutCreatingAssistant() {
        val a = adapter(message("pending", "user", ",\"content\":\"补充\""))
        val main = start(a)
        val ack = a.registerRequest("ack", "ack-ui", "pending")
        apply(a, ack, """{"type":"start","session_id":"session","assistant_message_id":"ack-wire"}""", "StEeRiNg")
        apply(a, ack, """{"type":"steering","status":"queued","message_id":"stable","content":"补充"}""")
        apply(a, ack, """{"type":"done"}""")
        assertFalse(a.messages.any { it.uiId == "ack-ui" || it.id == "ack-wire" })
        assertEquals("stable", a.messages.first().steeringMessageId)
        assertFalse(a.isRequestOpen(ack))
        assertTrue(a.isRequestOpen(main))
        assertTrue(a.hasOpenRequests)
        // ACK 不拥有普通助手；带显式身份的 ACK 终态仍只关闭自身控制请求。
        val explicitAck = a.registerRequest("explicit-ack", "explicit-ack-ui")
        apply(a, explicitAck, """{"type":"start","session_id":"session","assistant_message_id":"explicit-ack-wire"}""", "steering")
        apply(a, explicitAck, """{"type":"done","assistant_message_id":"explicit-ack-wire"}""")
        assertFalse(a.isRequestOpen(explicitAck))
        assertTrue(a.isRequestOpen(main))
        assertFalse(a.messages.any { it.uiId == "explicit-ack-ui" || it.id == "explicit-ack-wire" })
    }

    /** 直接 ACK 显式终态不造助手；pending 已有助手时则必须拒绝外来终态并保留自有后续资格。 */
    @Test fun directExplicitAckAndPendingOwnedAssistantKeepDifferentTerminalBoundaries() {
        for (type in listOf("done", "error")) {
            val a = adapter(message("history", extra = ",\"content\":\"历史\""))
            val main = start(a)
            apply(a, main, """{"type":"delta","assistant_message_id":"wire","content":"主流保留"}""")
            val before = encoded(a)
            val ack = a.registerRequest("direct-ack", "direct-ack-ui")
            val result = apply(a, ack,
                """{"type":"$type","assistant_message_id":"direct-ack-wire","message":"合成控制结果"}""", "steering")
            assertEquals(if (type == "done") "applied" else "feedback", result.kind)
            assertEquals(type == "error", result.isError)
            assertFalse(a.isRequestOpen(ack))
            assertTrue(a.isRequestOpen(main))
            assertEquals(before, encoded(a))
            assertFalse(a.messages.any { it.uiId == "direct-ack-ui" || it.id == "direct-ack-wire" })
            apply(a, main, """{"type":"delta","assistant_message_id":"wire","content":"继续"}""")
            assertEquals("主流保留继续", a.currentMessage(main)?.content)

            val own = message("own-wire", extra = ",\"status\":\"streaming\",\"content\":\"初始正文\",\"tools\":[{\"id\":\"owned-tool\",\"tool_name\":\"search\",\"message\":\"工具\",\"status\":\"running\"}]")
            val pending = adapter(own, message("history", extra = ",\"content\":\"独立历史\""))
            val context = pending.registerRequest("pending", "own-wire")
            val untouched = encoded(pending)
            val rejected = apply(pending, context,
                """{"type":"$type","assistant_message_id":"history","message":"foreign terminal"}""", "steering")
            assertEquals("recoveryRequired", rejected.kind)
            assertEquals(untouched, encoded(pending))
            assertTrue(pending.isRequestOpen(context))
            apply(pending, context, """{"type":"delta","assistant_message_id":"own-wire","content":"继续"}""")
            assertEquals("初始正文继续", pending.currentMessage(context)?.content)
            assertEquals("streaming", pending.currentMessage(context)?.status)
            assertEquals("running", pending.currentMessage(context)?.tools?.single()?.status)
            assertEquals(untouched[1], encoded(pending)[1])
            apply(pending, context, """{"type":"done","assistant_message_id":"own-wire"}""")
            assertFalse(pending.isRequestOpen(context))
            assertEquals("done", pending.currentMessage(context)?.status)
            assertEquals("error", pending.currentMessage(context)?.tools?.single()?.status)
        }
    }

    /** 显式自有终态即使正文缺省或空白，也必须登记并收口尚未绑定的初始助手及工具。 */
    @Test fun explicitDoneWithoutBodyClosesPreexistingOwnedAssistant() {
        for (body in listOf("", ",\"message\":\"\"", ",\"message\":\" \\t \"", ",\"content\":\"\"", ",\"content\":\" \\n \"")) {
            val own = message("own-wire", extra = ",\"status\":\"streaming\",\"thinking\":true,\"content\":\"保留正文\",\"tools\":[{\"id\":\"t\",\"tool_name\":\"search\",\"message\":\"工具\",\"status\":\"running\"}]")
            val a = adapter(own, message("history"))
            val context = a.registerRequest("main", "own-wire")
            val history = AgentConversationCodec.encodeMessage(a.messages[1])
            val result = apply(a, context, """{"type":"done","assistant_message_id":"own-wire"$body}""")
            assertEquals("applied", result.kind)
            assertFalse(a.isRequestOpen(context))
            assertEquals("done", own.status)
            assertEquals(false, own.thinking)
            assertEquals("error", own.tools.single().status)
            assertEquals("保留正文", own.content)
            assertEquals(history, AgentConversationCodec.encodeMessage(a.messages[1]))
        }
    }

    /** applied 后迟到工具仍归旧段，重复 continuation 不重复插入用户或助手。 */
    @Test fun steeringContinuationRetainsOldToolOwnershipAndIsIdempotent() {
        val a = adapter()
        val c = start(a)
        apply(a, c, """{"type":"tool","tool_id":"t","tool_name":"search","status":"running"}""")
        apply(a, c, steering())
        apply(a, c, steering())
        apply(a, c, """{"type":"tool","tool_id":"t","status":"done"}""")
        apply(a, c, """{"type":"tool","tool_id":"t","status":"running"}""")
        apply(a, c, """{"type":"delta","assistant_message_id":"after","content":"后文"}""")
        assertEquals(listOf("wire", "server-user", "after"), a.messages.map { it.id })
        assertEquals("done", a.messages.first().tools.single().status)
        assertTrue(a.messages.last().tools.isEmpty())
        assertEquals("后文", a.messages.last().content)
    }

    /** 相同文本的待处理输入不按正文猜测，applied 先到也能按稳定 ID 归并。 */
    @Test fun identicalPendingInputsMergeOnlyBySteeringIdentity() {
        val a = adapter(message("initial", "user", ",\"content\":\"补充\""))
        val main = start(a, user = "initial")
        a.messages.add(message("pending-one", "user", ",\"content\":\"补充\""))
        val one = a.registerRequest("one", "ack-one", "pending-one")
        a.messages.add(message("pending-two", "user", ",\"content\":\"补充\""))
        val two = a.registerRequest("two", "ack-two", "pending-two")
        apply(a, main, steering())
        apply(a, two, """{"type":"steering","status":"queued","message_id":"stable","content":"补充"}""", "steering")
        apply(a, one, """{"type":"steering","status":"queued","message_id":"stable-one","content":"补充"}""", "steering")
        assertEquals("pending-two", a.messages.single { it.id == "server-user" }.uiId)
        assertEquals("stable-one", a.messages.single { it.uiId == "pending-one" }.steeringMessageId)
        assertNull(a.messages.single { it.uiId == "initial" }.steeringMessageId)
        assertEquals(3, a.messages.count { it.role == "user" })
    }

    /** 保护内容只进入独立纯文本交付区，普通复制和快照没有秘密。 */
    @Test fun protectedAndNormalContentNeverSharePersistence() {
        val a = adapter()
        a.setProtectedPresentationActive(true)
        val c = a.registerRequest("main", "local")
        apply(a, c, """{"type":"delta","content":"before"}""")
        apply(a, c, """{"content":"synthetic-secret"}""", name = "interaction-protected")
        apply(a, c, """{"type":"delta","content":"after"}""")
        assertEquals("beforeafter", a.messages.single().content)
        assertEquals("synthetic-secret", a.protectedDeliveries.single().content)
        assertFalse(a.snapshot(c).toString().contains("synthetic-secret"))
        assertFalse(encoded(a).toString().contains("synthetic-secret"))
        assertFalse(encoded(a).toString().contains("uiId"))
    }

    /** 离页再进来不会恢复旧请求秘密资格，新请求可以接收当前展示周期的秘密。 */
    @Test fun protectedPresentationLifecycleRevokesLateDeliveries() {
        val a = adapter()
        a.setProtectedPresentationActive(true)
        val old = a.registerRequest("old", "old-ui")
        apply(a, old, """{"type":"interaction-protected","content":"first-secret"}""")
        a.setProtectedPresentationActive(false)
        a.setProtectedPresentationActive(true)
        apply(a, old, """{"type":"interaction-protected","content":"late-secret"}""")
        assertTrue(a.protectedDeliveries.isEmpty())
        apply(a, old, """{"type":"delta","content":"normal"}""")
        val fresh = a.registerRequest("new", "new-ui")
        apply(a, fresh, """{"type":"interaction-protected","content":"fresh-secret"}""")
        assertEquals("fresh-secret", a.protectedDeliveries.single().content)
        assertEquals("normal", a.messages.single().content)
    }

    /** 停止只取消开放条目，历史工具和已有 done/error 保留，旧快照和历史资格撤销。 */
    @Test fun cancelRevokesLateFramesAndPreservesCompletedTools() {
        val a = adapter(message("history", extra = ",\"tools\":[{\"id\":\"old\",\"message\":\"old\",\"status\":\"running\"}]"))
        val c = start(a)
        apply(a, c, """{"type":"thinking","status":"running"}""")
        apply(a, c, """{"type":"delta","content":"partial"}""")
        for (status in listOf("running", "done", "error"))
            apply(a, c, """{"type":"tool","tool_id":"$status","status":"$status"}""")
        a.cancelRequests()
        assertEquals("running", a.messages.first().tools.single().status)
        assertEquals("cancelled", a.messages.last().status)
        assertEquals(false, a.messages.last().thinking)
        assertEquals(listOf("cancelled", "done", "error"), a.messages.last().tools.map { it.status })
        val before = encoded(a)
        assertFalse(a.hasOpenRequests)
        assertFalse(a.isCurrent(c))
        assertNull(a.snapshot(c))
        assertEquals("ignored", apply(a, c, """{"type":"delta","content":"late"}""").kind)
        assertEquals("ignored", a.replaceHistory(history(), c).kind)
        assertEquals(before, encoded(a))
    }

    /** 即便本请求已经成功结束，随后停止也要撤销其快照与历史写资格。 */
    @Test fun cancelRevokesClosedContextsToo() {
        for (terminal in listOf("done", "error")) {
            val a = adapter()
            val c = start(a)
            apply(a, c, """{"type":"$terminal","message":"finished"}""")
            assertTrue(a.isCurrent(c))
            assertFalse(a.isRequestOpen(c))
            assertNotNull(a.snapshot(c))
            val before = encoded(a)
            a.cancelRequests()
            assertFalse(a.isCurrent(c))
            assertNull(a.snapshot(c))
            assertEquals("ignored", a.replaceHistory(history(), c).kind)
            assertEquals(before, encoded(a))
        }
    }

    /** 详情读取不登记伪流、不改变回调代次，且只采用最后发起的同会话结果。 */
    @Test fun historyReadsHaveIndependentLatestReadIdentity() {
        val a = adapter()
        val generation = a.generation
        val old = a.beginHistoryRead()
        val fresh = a.beginHistoryRead()
        assertFalse(a.hasOpenRequests)
        assertNull(a.activeRun)
        assertEquals(generation, a.generation)
        assertEquals("applied", a.restoreHistory(history("新"), fresh).kind)
        assertEquals("ignored", a.restoreHistory(history("旧", true), old).kind)
        assertEquals("新", a.messages.single().content)
        assertFalse(a.isProcessing)
    }

    /** 停止、切账号或换会话使独立历史上下文失效，迟到结果不能复活 processing。 */
    @Test fun revokedHistoryContextsCannotRestoreOldState() {
        for (action in listOf("cancel", "invalidate", "session")) {
            val a = adapter(message("wire", extra = ",\"content\":\"current\""))
            val read = a.beginHistoryRead()
            val before = encoded(a)
            when (action) {
                "cancel" -> a.cancelRequests()
                "session" -> a.invalidate("other")
                else -> a.invalidate()
            }
            assertEquals("ignored", a.restoreHistory(history("late", true), read).kind)
            assertEquals(before, encoded(a))
            assertFalse(a.isProcessing)
        }
    }

    /** 同 wire 历史保留本地行身份；后台未落盘的 processing 空历史不清除消息。 */
    @Test fun historyPreservesStableUiIdentityAndPendingEmptyHistory() {
        val existing = message("wire", extra = ",\"content\":\"current\"").also { it.uiId = "stable-local" }
        val a = adapter(existing)
        val list = a.messages
        a.restoreHistory(history("restored"), a.beginHistoryRead())
        assertSame(list, a.messages)
        assertEquals("stable-local", a.messages.single().uiId)
        assertEquals("restored", a.messages.single().content)
        val empty = AgentConversationCodec.history(Json.parseToJsonElement(
            """{"session_id":"session","is_processing":true,"messages":[]}""",
        ))
        val before = encoded(a)
        a.restoreHistory(empty, a.beginHistoryRead())
        assertEquals(before, encoded(a))
        assertTrue(a.isProcessing)
        assertEquals("recoveryRequired", a.restoreHistory(history(session = "other"), a.beginHistoryRead()).kind)
        assertEquals(before, encoded(a))
    }

    /** 目标替换作用于指定旧消息而不是最后一条，并保留目标 UI 身份和时间。 */
    @Test fun messageUpdateReplacesItsExactTargetWithoutChangingCurrentAssistant() {
        val target = message("wire", extra = ",\"content\":\"old\",\"status\":\"error\"").also { it.uiId = "stable-target" }
        val a = adapter(target)
        val c = start(a, ui = "new-ui", wire = "new-wire")
        apply(a, c, """{"type":"delta","content":"active"}""")
        apply(a, c, """{"type":"message_update","target_message":${replacement("")}}""")
        assertEquals("", a.messages.first().content)
        assertTrue(a.messages.first().segments.isEmpty())
        assertEquals("stable-target", a.messages.first().uiId)
        assertEquals(1.5, a.messages.first().createdAt, 0.0)
        assertEquals("active", a.currentMessage(c)?.content)
        assertEquals("new-wire", a.currentMessage(c)?.id)
        val before = encoded(a)
        assertEquals("recoveryRequired", apply(a, c, """{"type":"message_update","target_message":${replacement().replace("\"wire\"", "\"missing\"")}}""").kind)
        assertEquals(before, encoded(a))
    }

    /** 空状态 EOF 不伪造助手；业务错误只在没有正文时提供内容，部分正文保留。 */
    @Test fun failuresPreservePartialTextAndDoNotInventEofContent() {
        val empty = adapter()
        val e = empty.registerRequest("main", "local")
        assertEquals("feedback", empty.finishRequest(e).kind)
        assertTrue(empty.messages.isEmpty())
        val a = adapter()
        val c = start(a)
        apply(a, c, """{"type":"delta","content":"partial"}""")
        val result = apply(a, c, """{"type":"error","message":"failure"}""")
        assertEquals("failure", result.message)
        assertEquals("partial", a.messages.single().content)
        assertEquals("error", a.messages.single().status)
    }

    /** 附件和选择按稳定 URL / ID 更新，不因重复帧生成重复条目。 */
    @Test fun displayCollectionsReplaceByStableIdentity() {
        val a = adapter()
        val c = start(a)
        for (name in listOf("first", "second")) {
            apply(a, c, """{"type":"attachment","attachment":{"kind":"file","url":"url","name":"$name","size":67108864}}""")
            apply(a, c, """{"type":"choice","choice":{"id":"c","prompt":"$name","buttons":[{"label":"A","callback_data":"encoded"}],"button_rows":[[{"label":"B","callback_data":"encoded-b"}]]}}""")
        }
        assertEquals("second", a.messages.single().attachments.single().name)
        assertEquals(67108864L, a.messages.single().attachments.single().size)
        assertEquals("second", a.messages.single().choices.single().prompt)
        assertEquals("pending", a.messages.single().choices.single().status)
        assertEquals("encoded-b", a.messages.single().choices.single().buttonRows.single().single().callbackData)
    }

    /** 同 runId 替换前收口旧请求拥有的展示，不能丢失旧状态后留下永久执行中。 */
    @Test fun replacingRunIdCancelsSupersededOwnedPresentationWithoutTouchingHistory() {
        val unowned = message("history", extra = ",\"status\":\"streaming\",\"tools\":[{\"id\":\"history-tool\",\"message\":\"history\",\"status\":\"running\"}]")
        val a = adapter(unowned)
        val historyBefore = AgentConversationCodec.encodeMessage(unowned)
        val old = start(a, "same", "old-ui", "old-wire")
        apply(a, old, """{"type":"delta","content":"partial old"}""")
        apply(a, old, """{"type":"thinking","status":"running"}""")
        for (status in listOf("running", "done", "error")) {
            apply(a, old, """{"type":"tool","tool_id":"old-$status","status":"$status"}""")
        }
        val other = start(a, "parallel", "other-ui", "other-wire")
        val generation = a.generation
        val fresh = a.registerRequest("same", "fresh-ui")
        val cancelled = a.messages.single { it.id == "old-wire" }
        assertEquals("cancelled", cancelled.status)
        assertEquals("partial old", cancelled.content)
        assertEquals(false, cancelled.thinking)
        assertEquals(listOf("cancelled", "done", "error"), cancelled.tools.map { it.status })
        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(a.messages.first()))
        assertEquals(generation, a.generation)
        assertFalse(a.isCurrent(old))
        assertNull(a.snapshot(old))
        assertTrue(a.isRequestOpen(other))
        apply(a, fresh, """{"type":"delta","content":"fresh"}""")
        apply(a, fresh, """{"type":"done"}""")
        a.cancelRequests()
        assertEquals("cancelled", cancelled.status)
        assertEquals(listOf("cancelled", "done", "error"), cancelled.tools.map { it.status })
        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(a.messages.first()))
    }

    /** beginRun 明确替换所有旧登记，所有旧 owned 展示先取消，不改无归属历史或回调代次。 */
    @Test fun beginningReplacementRunCancelsAllSupersededPresentations() {
        val unowned = message("history", extra = ",\"status\":\"streaming\",\"tools\":[{\"id\":\"history-tool\",\"message\":\"history\",\"status\":\"running\"}]")
        val a = adapter(unowned)
        val historyBefore = AgentConversationCodec.encodeMessage(unowned)
        val old = start(a, "old", "old-ui", "old-wire")
        val parallel = start(a, "parallel", "parallel-ui", "parallel-wire")
        for (context in listOf(old, parallel)) {
            apply(a, context, """{"type":"delta","content":"partial"}""")
            apply(a, context, """{"type":"tool","tool_id":"structured","status":"running"}""")
        }
        val generation = a.generation
        val fresh = a.beginRun("new", "new-ui")
        for (wire in listOf("old-wire", "parallel-wire")) {
            val cancelled = a.messages.single { it.id == wire }
            assertEquals("cancelled", cancelled.status)
            assertEquals("partial", cancelled.content)
            assertEquals("cancelled", cancelled.tools.single().status)
        }
        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(a.messages.first()))
        assertEquals(generation, a.generation)
        assertFalse(a.isCurrent(old))
        assertFalse(a.isCurrent(parallel))
        assertNull(a.snapshot(old))
        assertTrue(a.isRequestOpen(fresh))
        apply(a, fresh, """{"type":"delta","content":"new"}""")
        apply(a, fresh, """{"type":"done"}""")
        assertEquals(listOf("cancelled", "cancelled", "done"), a.messages.drop(1).map { it.status })
    }

    /** 外部助手、用户、历史与本地 UI 身份的 done 不能关闭当前主流或修改任何展示。 */
    @Test fun foreignDoneIdentityCannotCloseCurrentRun() {
        assertForeignTerminalDoesNotClose("done")
    }

    /** 错误终态同样先核对显式服务端助手身份，不能借错误文本关闭别人的流。 */
    @Test fun foreignErrorIdentityCannotCloseCurrentRun() {
        assertForeignTerminalDoesNotClose("error")
    }

    /** 显式空白助手身份不能降级为省略字段，任何已知事件均须原子拒绝。 */
    @Test fun blankExplicitAssistantIdentityRejectsKnownFramesAtomically() {
        val events = listOf(
            """{"type":"start","session_id":"other"}""",
            """{"type":"delta","content":"wrong"}""",
            """{"type":"done","message":"wrong"}""",
            """{"type":"error","message":"wrong"}""",
            """{"type":"thinking","status":"running"}""",
            """{"type":"tool","tool_id":"t","status":"running"}""",
            """{"type":"attachment","attachment":{"kind":"file","url":"url"}}""",
            """{"type":"choice","choice":{"id":"c","prompt":"wrong"}}""",
            """{"type":"message_update","target_message":${replacement()}}""",
            """{"type":"steering","status":"queued","message_id":"s"}""",
            """{"type":"interaction-protected","content":"synthetic-secret"}""",
        )
        for (event in events) for (blank in listOf(" ", "\\t\\n")) {
            val a = adapter()
            a.setProtectedPresentationActive(true)
            val context = start(a)
            apply(a, context, """{"type":"delta","content":"owned partial"}""")
            val before = encoded(a)
            val bad = event.dropLast(1) + ",\"assistant_message_id\":\"$blank\"}"
            assertThrows("blank identity in $event", IllegalArgumentException::class.java) {
                apply(a, context, bad, "steering")
            }
            assertEquals(before, encoded(a))
            assertEquals("session", a.sessionId)
            assertTrue(a.isRequestOpen(context))
            assertTrue(a.protectedDeliveries.isEmpty())
            // 拒绝时也不得提交该帧的 ACK 路由，后续正常正文仍归主流。
            apply(a, context, """{"type":"delta","content":" continues"}""")
            assertEquals("owned partial continues", a.currentMessage(context)?.content)
        }
    }

    /** 两类通道均先核对终态身份；拒绝后保留原通道，后续自有正文仍可归约。 */
    private fun assertForeignTerminalDoesNotClose(type: String) {
        for (header in listOf(null, "steering")) for (foreign in listOf("history", "other-wire", "user-wire", "missing", "local")) {
            val a = adapter(message("history"), message("user-wire", "user"))
            val main = start(a)
            val other = start(a, "other", "other-ui", "other-wire")
            apply(a, main, """{"type":"delta","content":"owned partial"}""")
            apply(a, main, """{"type":"tool","tool_id":"owned-tool","status":"running"}""")
            val before = encoded(a)
            val ownSnapshot = AgentConversationCodec.encodeMessage(a.currentMessage(main)!!)
            val result = apply(a, main, """{"type":"$type","assistant_message_id":"$foreign","message":"foreign terminal"}""", header)
            assertEquals("$type identity=$foreign channel=$header", "recoveryRequired", result.kind)
            assertTrue(a.isRequestOpen(main))
            assertTrue(a.isRequestOpen(other))
            assertEquals(before, encoded(a))
            assertEquals(ownSnapshot, AgentConversationCodec.encodeMessage(a.currentMessage(main)!!))
            apply(a, main, """{"type":"delta","assistant_message_id":"wire","content":" continues"}""")
            assertEquals("owned partial continues", a.currentMessage(main)?.content)
        }
        // 合法自家显式身份可绑定初始助手并收口，不能通过一律拒绝显式终态修复越权。
        val own = message("own-wire", extra = ",\"status\":\"streaming\",\"tools\":[{\"id\":\"t\",\"tool_name\":\"search\",\"message\":\"tool\",\"status\":\"running\"}]")
        val a = adapter(own)
        val context = a.registerRequest("main", "own-wire")
        val result = apply(a, context, """{"type":"$type","assistant_message_id":"own-wire","message":"own terminal"}""")
        assertEquals(if (type == "done") "applied" else "feedback", result.kind)
        assertFalse(a.isRequestOpen(context))
        assertEquals(type, a.messages.single().status)
        assertEquals("own terminal", a.messages.single().content)
        assertEquals("error", a.messages.single().tools.single().status)
    }
}
