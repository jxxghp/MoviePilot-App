package com.moviepilot.rustbridge

import com.moviepilot.rustcore.SseEventFfi
import java.util.concurrent.Executors
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

/** 控制真实规范归约器的异步效果顺序，网络字节与 Rust 分帧另由传输组合回归证明。 */
class AgentConversationControllerTest {
    /** 收到真实主流事件前只有用户行，ACK 完成不能结束另一条请求。 */
    @Test fun concurrentAcknowledgementDoesNotCreateOrCloseMainAssistant() = scenario {
        assertTrue(controller.send(payload("第一问")))
        val main = stream(0)
        assertEquals(listOf("user"), controller.messages.map { it.role })
        main.emit("""{"type":"start","session_id":"s","assistant_message_id":"wire-main"}""")
        main.emit("""{"type":"delta","assistant_message_id":"wire-main","content":"主文"}""")
        until { controller.messages.any { it.content == "主文" } }
        assertTrue(controller.send(payload("追问")))
        val ack = stream(1)
        ack.emit("""{"type":"steering","status":"queued","message_id":"queued-user"}""", control = "steering")
        ack.emit("""{"type":"done"}""", control = "steering")
        ack.close()
        until { controller.messages.any { it.steeringMessageId == "queued-user" } }
        assertEquals(1, controller.messages.count { it.role == "assistant" })
        assertTrue(controller.state.value.busy)
        main.emit("""{"type":"done","assistant_message_id":"wire-main"}""")
        main.close()
        until { !controller.state.value.busy }
        assertEquals("主文", controller.messages.single { it.role == "assistant" }.content)
    }

    /** 服务端规范化别名只在明确 client_session_id 证明同一读取时接受。 */
    @Test fun canonicalHistoryAliasRequiresExactOwnershipProof() = scenario {
        controller.openSession("client-alias")
        val pending = history(0)
        pending.reply.complete(historyValue("canonical", "历史", metadata = obj("""{"client_session_id":"client-alias","original_chat_id":null}""")))
        until { !controller.state.value.loading }
        assertEquals("canonical", controller.sessionId)
        assertEquals("历史", controller.messages.single().content)
        assertFalse(controller.state.value.noticeIsError)
    }

    /** 外来历史不能借非匹配别名或错误类型元数据覆盖当前会话。 */
    @Test fun foreignHistoryWithoutMatchingAliasIsRejected() = scenario {
        controller.openSession("s")
        history(0).reply.complete(historyValue("foreign", "不应显示", metadata = obj("""{"client_session_id":"other"}""")))
        until { !controller.state.value.loading }
        assertTrue(controller.messages.isEmpty())
        assertEquals("s", controller.sessionId)
        assertTrue(controller.state.value.noticeIsError)
    }

    /** 历史正在读取只影响 loading，不伪造流式 busy 或助手行。 */
    @Test fun historyLoadingHasIndependentPresentationState() = scenario {
        controller.openSession("s")
        history(0)
        assertTrue(controller.state.value.loading); assertFalse(controller.state.value.busy)
        assertTrue(controller.messages.isEmpty())
        service.histories[0].reply.complete(historyValue("s", "已载入"))
        until { !controller.state.value.loading }
        assertEquals("已载入", controller.messages.single().content)
    }

    /** 非空旧历史在当前流更新时不覆盖本地新消息。 */
    @Test fun lateHistoryCannotReplaceMessagesChangedByAnOpenStream() = scenario {
        controller.send(payload("当前"))
        val main = stream(0)
        controller.openSession("s")
        val read = history(0)
        main.emit("""{"type":"delta","content":"新回复"}""")
        until { controller.messages.any { it.content == "新回复" } }
        read.reply.complete(historyValue("s", "旧历史"))
        until { !controller.state.value.loading }
        assertTrue(controller.messages.any { it.content == "新回复" })
        assertFalse(controller.messages.any { it.content == "旧历史" })
        assertTrue(controller.state.value.busy)
    }

    /** 历史请求后即使流已结束，内容版本变化仍阻止旧详情覆盖。 */
    @Test fun contentRevisionGuardsHistoryAfterStreamHasFinished() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        controller.openSession("s"); val read = history(0)
        main.emit("""{"type":"delta","content":"最终新内容"}""")
        main.emit("""{"type":"done"}"""); main.close()
        until { !controller.state.value.busy }
        read.reply.complete(historyValue("s", "过期"))
        until { !controller.state.value.loading }
        assertTrue(controller.messages.any { it.content == "最终新内容" })
        assertFalse(controller.messages.any { it.content == "过期" })
    }

    /** 较旧详情的完成不能清掉后发读取的 loading 或覆盖其结果。 */
    @Test fun latestHistoryReadOwnsLoadingAndContent() = scenario {
        controller.openSession("s"); val older = history(0)
        controller.openSession("s"); val newer = history(1)
        older.reply.complete(historyValue("s", "旧"))
        yield()
        assertTrue(controller.state.value.loading)
        newer.reply.complete(historyValue("s", "新"))
        until { !controller.state.value.loading }
        assertEquals("新", controller.messages.single().content)
    }

    /** 历史失败保留当前内容并显示失败，不能伪装成空会话。 */
    @Test fun historyFailureKeepsExistingConversation() = scenario {
        loadCard()
        controller.openSession("s"); val pending = history(1)
        pending.reply.completeExceptionally(IllegalStateException("synthetic"))
        until { !controller.state.value.loading }
        assertEquals("卡片", controller.messages.single().content)
        assertTrue(controller.state.value.noticeIsError)
    }

    /** 普通离页保留流，秘密立即清理且旧流在再次打开后仍无秘密资格。 */
    @Test fun detachRevokesProtectedDeliveryButOrdinaryStreamContinues() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"content":"私密一"}""", event = "interaction-protected")
        until { controller.protectedDeliveries.isNotEmpty() }
        val token = controller.state.value.presentationEpoch
        controller.detachPresentation(owner)
        assertTrue(controller.protectedDeliveries.isEmpty())
        assertFalse(controller.isPresentationCurrent(token))
        assertFalse(main.cancelled)
        owner = controller.attachPresentation()
        main.emit("""{"content":"迟到私密"}""", event = "interaction-protected")
        main.emit("""{"type":"delta","content":"普通继续"}""")
        until { controller.messages.any { it.content == "普通继续" } }
        assertTrue(controller.protectedDeliveries.isEmpty())
        assertFalse(AgentConversationCodec.encodeMessages(controller.messages).toString().contains("私密"))
    }

    /** 新展示 token 不能被旧页面退出撤销，换会话后同 owner 仍能清理展示。 */
    @Test fun presentationTokensProtectNewOwnerAndSessionAsyncWork() = scenario {
        val oldOwner = owner
        owner = controller.attachPresentation()
        controller.detachPresentation(oldOwner)
        assertTrue(controller.isPresentationCurrent(controller.state.value.presentationEpoch))
        val oldOperation = controller.state.value.presentationEpoch
        controller.newSession("other")
        assertFalse(controller.isPresentationCurrent(oldOperation))
        assertTrue(controller.isPresentationCurrent(controller.state.value.presentationEpoch))
        controller.detachPresentation(owner)
        assertFalse(controller.state.value.attached)
    }

    /** 切会话取消全部旧流并清普通消息，旧 EOF 不改变新会话 busy。 */
    @Test fun switchingSessionCancelsOldStreamAndRejectsItsCompletion() = scenario {
        controller.send(payload("旧")); val old = stream(0)
        controller.newSession("other")
        assertTrue(controller.send(payload("新"))); val current = stream(1)
        until { old.cancelled }
        old.close()
        assertTrue(controller.state.value.busy)
        assertEquals(listOf("新"), controller.messages.map { it.content })
        current.emit("""{"type":"done"}"""); current.close()
        until { !controller.state.value.busy }
    }

    /** callback 双击在回执前即拒绝，首次成功只续发一次且不重复用户回显。 */
    @Test fun callbackClaimsOneEffectAndPreservesEchoAndOrigins() = scenario {
        loadCard()
        val message = controller.messages.single()
        assertTrue(controller.choose("c", message.uiId, "cb", JsonPrimitive(42), JsonNull))
        assertFalse(controller.choose("c", message.uiId, "cb"))
        val pending = callback(0)
        assertEquals(JsonPrimitive(42), pending.payload["original_message_id"])
        assertEquals(JsonNull, pending.payload["original_chat_id"])
        assertEquals(setOf("c"), controller.state.value.pendingChoiceIds)
        assertNull(message.choices.single().status)
        pending.reply.complete(receipt())
        val follow = stream(0)
        assertEquals(JsonPrimitive(false), follow.payload["echo_user"])
        assertEquals(JsonPrimitive(42), follow.payload["original_message_id"])
        assertEquals(JsonNull, follow.payload["original_chat_id"])
        until { controller.state.value.pendingChoiceIds.isEmpty() }
        assertEquals("selected", message.choices.single().status)
        assertFalse(controller.choose("c", message.uiId, "cb"))
        assertEquals(1, service.streams.size)
        assertEquals(0, controller.messages.count { it.role == "user" })
    }

    /** already_selected 回执只更新卡片，不重复执行续流效果。 */
    @Test fun repeatedCallbackFeedbackDoesNotLaunchAnotherStream() = scenario {
        loadCard()
        controller.choose("c", controller.messages.single().uiId, "cb")
        callback(0).reply.complete(receipt(alreadySelected = true))
        until { controller.state.value.pendingChoiceIds.isEmpty() }
        assertEquals("selected", controller.messages.single().choices.single().status)
        assertTrue(service.streams.isEmpty())
    }

    /** HTTP 200 业务失败不得选中按钮，允许明确重试且保持准确错误。 */
    @Test fun callbackBusinessFailureDoesNotSelectAndCanRetry() = scenario {
        loadCard(); val message = controller.messages.single()
        controller.choose("c", message.uiId, "cb")
        callback(0).reply.complete(obj("""{"success":false,"message":"合成拒绝","data":null}"""))
        until { controller.state.value.pendingChoiceIds.isEmpty() }
        assertNull(message.choices.single().status); assertTrue(service.streams.isEmpty())
        assertEquals("合成拒绝", controller.state.value.notice)
        assertTrue(controller.state.value.noticeIsError)
        assertTrue(controller.choose("c", message.uiId, "cb"))
    }

    /** 坏回执原子失败，不能留下选中状态、续流或公开原始 payload。 */
    @Test fun malformedCallbackReceiptIsAtomicAndSanitized() = scenario {
        loadCard(); val message = controller.messages.single()
        controller.choose("c", message.uiId, "cb")
        callback(0).reply.complete(obj("""{"success":true,"message":"private","data":{"message":"secret"}}"""))
        until { controller.state.value.pendingChoiceIds.isEmpty() }
        assertNull(message.choices.single().status); assertTrue(service.streams.isEmpty())
        assertTrue(controller.state.value.noticeIsError)
        assertFalse(controller.state.value.notice.contains("private")); assertFalse(controller.state.value.notice.contains("secret"))
    }

    /** 离页取消尚未领取 callback，迟到回执不能选中卡片或续流。 */
    @Test fun detachCancelsCallbackEligibilityAndPreservesCard() = scenario {
        loadCard(); val message = controller.messages.single()
        controller.choose("c", message.uiId, "cb"); val pending = callback(0)
        controller.detachPresentation(owner)
        assertTrue(controller.state.value.pendingChoiceIds.isEmpty())
        pending.reply.complete(receipt())
        yield()
        assertNull(message.choices.single().status); assertTrue(service.streams.isEmpty())
        owner = controller.attachPresentation()
        assertTrue(controller.choose("c", message.uiId, "cb"))
    }

    /** 停止在途阻止原会话重发，切走再返回也不能绕过，其他会话可继续。 */
    @Test fun pendingStopRemainsBoundToSessionAcrossSwitches() = scenario {
        controller.send(payload("旧")); val main = stream(0)
        controller.stop(); val stopped = stop(0)
        assertEquals("s", stopped.sessionId)
        assertFalse(controller.send(payload("禁止")))
        controller.newSession("other")
        assertTrue(controller.send(payload("另一会话"))); stream(1)
        controller.newSession("s")
        assertFalse(controller.send(payload("仍禁止")))
        assertTrue(controller.state.value.busy)
        stopped.reply.complete(true)
        until { !controller.state.value.busy }
        assertEquals("已停止后台任务。", controller.state.value.notice)
        until { main.cancelled }
        assertTrue(controller.send(payload("可以重发")))
    }

    /** 已经证实的历史别名也必须命中同一后台停止门禁，不能换个拼写绕过。 */
    @Test fun knownHistoryAliasCannotBypassPendingCanonicalStop() = scenario {
        controller.openSession("client-alias")
        history(0).reply.complete(historyValue("canonical", "历史", metadata = obj("""{"client_session_id":"client-alias"}""")))
        until { !controller.state.value.loading }
        controller.stop(); val pending = stop(0)
        assertEquals("canonical", pending.sessionId)
        controller.newSession("other")
        controller.newSession("client-alias")
        assertFalse(controller.send(payload("禁止绕过")))
        assertEquals("canonical", controller.sessionId)
        assertTrue(service.streams.isEmpty())
        pending.reply.complete(true)
        until { !controller.state.value.busy }
    }

    /** 已接收 start 的客户端别名也与规范会话共享停止门禁。 */
    @Test fun knownStartAliasCannotBypassPendingCanonicalStop() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"type":"start","session_id":"canonical","assistant_message_id":"wire"}""")
        until { controller.sessionId == "canonical" }
        controller.stop(); val pending = stop(0)
        controller.newSession("other"); controller.newSession("s")
        assertFalse(controller.send(payload("禁止绕过")))
        assertEquals("canonical", controller.sessionId)
        assertEquals(1, service.streams.size)
        pending.reply.complete(true)
        until { !controller.state.value.busy }
    }

    /** 从目录直接读取规范 ID 时，详情中的客户端身份也证明同一后台停止归属。 */
    @Test fun canonicalHistoryMetadataCannotBypassPendingClientAliasStop() = scenario {
        controller.stop(); val pending = stop(0)
        assertEquals("s", pending.sessionId)
        controller.openSession("canonical")
        history(0).reply.complete(historyValue("canonical", "历史", metadata = obj("""{"client_session_id":"s"}""")))
        until { !controller.state.value.loading }
        assertEquals("canonical", controller.sessionId)
        assertTrue(controller.state.value.busy)
        assertFalse(controller.send(payload("禁止目录规范身份绕过")))
        pending.reply.complete(true)
        until { !controller.state.value.busy }
        assertTrue(controller.send(payload("停止完成后可发")))
    }

    /** 两个尚未知为同会话的停止合流后，两次回执全部返回前不能解除重发门禁。 */
    @Test fun convergingAliasesKeepEveryPendingStopUntilItsOwnReceipt() = scenario {
        controller.stop(); val clientStop = stop(0)
        controller.newSession("canonical")
        controller.stop(); val canonicalStop = stop(1)
        controller.newSession("other")
        controller.openSession("s")
        history(0).reply.complete(historyValue("canonical", "历史", metadata = obj("""{"client_session_id":"s"}""")))
        until { !controller.state.value.loading }
        assertTrue(controller.state.value.busy)
        clientStop.reply.complete(true)
        until { controller.state.value.notice == "已停止后台任务。" }
        assertTrue(controller.state.value.busy)
        assertFalse(controller.send(payload("另一停止尚在途")))
        canonicalStop.reply.complete(true)
        until { !controller.state.value.busy }
        assertTrue(controller.send(payload("全部停止完成后可发")))
    }

    /** 停止期间历史规范化别名也必须领取原停止回执并清除门禁。 */
    @Test fun stopReceiptReleasesGateAfterHistoryNormalizesPendingAlias() = scenario {
        controller.stop(); val pending = stop(0)
        controller.newSession("other")
        controller.openSession("s")
        history(0).reply.complete(historyValue("canonical", "历史", metadata = obj("""{"client_session_id":"s"}""")))
        until { !controller.state.value.loading }
        assertEquals("canonical", controller.sessionId)
        assertFalse(controller.send(payload("停止尚在途")))
        pending.reply.complete(true)
        until { !controller.state.value.busy }
        assertEquals("已停止后台任务。", controller.state.value.notice)
        assertTrue(controller.send(payload("停止已完成")))
    }

    /** 停止失败不宣称后台完成，本地流取消且错误明确提示可能仍运行。 */
    @Test fun failedStopKeepsAccurateBackendWarning() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        controller.stop(); stop(0).reply.completeExceptionally(IllegalStateException("synthetic"))
        until { !controller.state.value.busy }
        until { main.cancelled }
        assertTrue(controller.state.value.noticeIsError)
        assertTrue(controller.state.value.notice.contains("后台任务可能仍在运行"))
    }

    /** success=true/stopped=false 是准确空闲结果，不能冒充网络或业务失败。 */
    @Test fun stoppedFalseHasExplicitSuccessfulNoTaskFeedback() = scenario {
        controller.stop(); stop(0).reply.complete(false)
        until { !controller.state.value.busy }
        assertFalse(controller.state.value.noticeIsError)
        assertEquals("当前没有可停止的后台任务。", controller.state.value.notice)
    }

    /** 无业务终态的 EOF 保留部分内容并报中断，不把结构化运行工具写成 done。 */
    @Test fun unfinishedEofNeverForgesCompletedStructuredTools() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"type":"tool","tool_id":"t","tool_name":"search","message":"查询","status":"running"}""")
        main.emit("""{"type":"delta","content":"部分"}""")
        until { controller.messages.any { it.content == "部分" } }
        main.close()
        until { !controller.state.value.busy }
        val message = controller.messages.single { it.role == "assistant" }
        assertEquals("部分", message.content); assertEquals("error", message.status)
        assertEquals("error", message.tools.single().status)
        assertTrue(controller.state.value.noticeIsError)
    }

    /** 真 done 收口不会在正常 EOF 后变成中断，也不会伪造助手空回复。 */
    @Test fun doneThenEofKeepsSuccessfulTerminalState() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"type":"delta","content":"回复"}""")
        main.emit("""{"type":"done"}"""); main.close()
        until { !controller.state.value.busy }
        assertEquals("done", controller.messages.single { it.role == "assistant" }.status)
        assertFalse(controller.state.value.noticeIsError)
    }

    /** 坏帧只终止所属流，另一条并行主流继续；原始坏帧不进入公开正文。 */
    @Test fun malformedFrameCancelsOnlyItsOwningStream() = scenario {
        controller.send(payload("一")); val first = stream(0)
        controller.send(payload("二")); val second = stream(1)
        first.emit("not-json-private")
        until { first.cancelled }
        assertTrue(controller.state.value.busy)
        assertTrue(controller.state.value.noticeIsError)
        assertFalse(controller.state.value.notice.contains("private"))
        second.emit("""{"type":"delta","content":"正常"}""")
        until { controller.messages.any { it.content == "正常" } }
        assertFalse(controller.messages.any { it.content.contains("private") })
    }

    /** 外来 done 只提示恢复，不能取消当前 HTTP 收集或妨碍其后续正文与真实终态。 */
    @Test fun foreignDoneKeepsCollectingOwnedFramesAfterRecoveryNotice() {
        assertForeignTerminalKeepsCollecting("done")
    }

    /** 外来 error 同样不能把当前请求提前标失败，历史与并行主流都必须保留。 */
    @Test fun foreignErrorKeepsCollectingOwnedFramesAfterRecoveryNotice() {
        assertForeignTerminalKeepsCollecting("error")
    }

    /** 外来终态的伪 steering 头不能污染双层通道，否则后续正文或真实 done 无法解除 busy。 */
    @Test fun foreignSteeringTerminalCannotKeepOwnedDoneBusy() = scenario {
        controller.openSession("s")
        history(0).reply.complete(historyValue("s", "既有历史").copy(isProcessing = true))
        until { !controller.state.value.loading }
        assertTrue(controller.state.value.busy)
        val historyBefore = AgentConversationCodec.encodeMessage(controller.messages.single())
        assertTrue(controller.send(payload("问题"))); val main = stream(0)
        main.emit("""{"type":"start","session_id":"s","assistant_message_id":"wire-main"}""")
        main.emit("""{"type":"delta","assistant_message_id":"wire-main","content":"前半"}""")
        until { controller.messages.any { it.id == "wire-main" && it.content == "前半" } }
        val before = AgentConversationCodec.encodeMessages(controller.messages)
        main.emit("""{"type":"done","assistant_message_id":"history-既有历史","message":"foreign-private-terminal"}""", control = "steering")
        until { controller.state.value.noticeIsError }
        assertEquals(before, AgentConversationCodec.encodeMessages(controller.messages))
        assertFalse(main.cancelled)
        assertTrue(controller.state.value.notice.contains("重新打开会话记录"))
        assertFalse(controller.state.value.notice.contains("private"))
        main.emit("""{"type":"delta","assistant_message_id":"wire-main","content":"后半"}""")
        main.emit("""{"type":"done","assistant_message_id":"wire-main"}""")
        main.close()
        until { main.cancelled && !controller.state.value.busy }
        assertEquals("前半后半", controller.messages.single { it.id == "wire-main" }.content)
        assertEquals("done", controller.messages.single { it.id == "wire-main" }.status)
        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(controller.messages.first()))
    }

    /** 恢复提示后真的坏嵌套仍终止所属请求，不能因先前恢复被误标 failed 而吞掉格式错误。 */
    @Test fun malformedStructureAfterRecoveryStillEndsOwningRequest() {
        assertRecoveryThenTerminalFailure("malformed")
    }

    /** 恢复提示后自家 error 仍保留部分正文、关闭本请求并显示真实业务错误。 */
    @Test fun ownedErrorAfterRecoveryStillEndsOwningRequest() {
        assertRecoveryThenTerminalFailure("own-error")
    }

    /** 恢复提示后无终态 EOF 仍应中断收口，不能无限保持 busy 或伪造完成。 */
    @Test fun unfinishedEofAfterRecoveryStillEndsOwningRequest() {
        assertRecoveryThenTerminalFailure("eof")
    }

    /** 穿过真实异步收集验证恢复后同一请求仍可推进，另一流与历史完全不受外来终态影响。 */
    private fun assertForeignTerminalKeepsCollecting(type: String) = scenario {
        loadCard()
        val historyBefore = AgentConversationCodec.encodeMessage(controller.messages.single())
        assertTrue(controller.send(payload("主问"))); val main = stream(0)
        main.emit("""{"type":"start","session_id":"s","assistant_message_id":"wire-main"}""")
        main.emit("""{"type":"delta","assistant_message_id":"wire-main","content":"主文"}""")
        assertTrue(controller.send(payload("并行问"))); val parallel = stream(1)
        parallel.emit("""{"type":"start","session_id":"s","assistant_message_id":"wire-parallel"}""")
        parallel.emit("""{"type":"delta","assistant_message_id":"wire-parallel","content":"并行文"}""")
        until { controller.messages.any { it.content == "主文" } && controller.messages.any { it.content == "并行文" } }
        val before = AgentConversationCodec.encodeMessages(controller.messages)
        val parallelBefore = AgentConversationCodec.encodeMessage(controller.messages.single { it.id == "wire-parallel" })
        main.emit("""{"type":"$type","assistant_message_id":"wire-parallel","message":"foreign-private-terminal"}""")
        until { controller.state.value.noticeIsError }
        assertTrue(controller.state.value.notice.contains("重新打开会话记录"))
        assertFalse(controller.state.value.notice.contains("private"))
        assertEquals(before, AgentConversationCodec.encodeMessages(controller.messages))
        assertFalse(main.cancelled)
        assertFalse(parallel.cancelled)
        assertTrue(controller.state.value.busy)
        main.emit("""{"type":"delta","assistant_message_id":"wire-main","content":"继续"}""")
        until { controller.messages.any { it.id == "wire-main" && it.content == "主文继续" } }
        assertEquals(parallelBefore, AgentConversationCodec.encodeMessage(controller.messages.single { it.id == "wire-parallel" }))
        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(controller.messages.first()))
        main.emit("""{"type":"done","assistant_message_id":"wire-main"}"""); main.close()
        until { main.cancelled }
        assertEquals("done", controller.messages.single { it.id == "wire-main" }.status)
        assertTrue(controller.state.value.busy)
        parallel.emit("""{"type":"delta","assistant_message_id":"wire-parallel","content":"继续"}""")
        parallel.emit("""{"type":"done","assistant_message_id":"wire-parallel"}"""); parallel.close()
        until { !controller.state.value.busy }
        assertEquals("并行文继续", controller.messages.single { it.id == "wire-parallel" }.content)
        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(controller.messages.first()))
    }

    /** 非致命身份恢复后再投真实失败，确认当前失败路径仍可清理，另一条 HTTP 与历史可继续。 */
    private fun assertRecoveryThenTerminalFailure(failure: String) = scenario {
        loadCard()
        val historyBefore = AgentConversationCodec.encodeMessage(controller.messages.single())
        assertTrue(controller.send(payload("主问"))); val main = stream(0)
        main.emit("""{"type":"start","session_id":"s","assistant_message_id":"wire-main"}""")
        main.emit("""{"type":"delta","assistant_message_id":"wire-main","content":"部分"}""")
        main.emit("""{"type":"tool","assistant_message_id":"wire-main","tool_id":"owned-tool","tool_name":"search","status":"running"}""")
        assertTrue(controller.send(payload("并行问"))); val parallel = stream(1)
        parallel.emit("""{"type":"delta","content":"并行保持"}""")
        until { controller.messages.any { it.content == "部分" && it.tools.size == 1 } && controller.messages.any { it.content == "并行保持" } }
        val parallelBefore = AgentConversationCodec.encodeMessage(controller.messages.single { it.content == "并行保持" })
        main.emit("""{"type":"done","assistant_message_id":"a"}""")
        until { controller.state.value.noticeIsError }
        assertFalse(main.cancelled)
        when (failure) {
            "malformed" -> main.emit("""{"type":"attachment","assistant_message_id":"wire-main","attachment":{"kind":"file","url":false}}""")
            "own-error" -> {
                main.emit("""{"type":"error","assistant_message_id":"wire-main","message":"合成业务错误"}""")
                main.close()
            }
            else -> main.close()
        }
        until { main.cancelled }
        val message = controller.messages.single { it.id == "wire-main" }
        assertEquals("部分", message.content)
        assertEquals("error", message.status)
        assertEquals("error", message.tools.single().status)
        assertTrue(message.attachments.isEmpty())
        assertTrue(controller.state.value.noticeIsError)
        assertTrue(controller.state.value.notice.contains(when (failure) {
            "malformed" -> "响应格式无效"
            "own-error" -> "合成业务错误"
            else -> "连接中断"
        }))
        assertEquals(parallelBefore, AgentConversationCodec.encodeMessage(controller.messages.single { it.content == "并行保持" }))
        assertEquals(historyBefore, AgentConversationCodec.encodeMessage(controller.messages.first()))
        assertTrue(controller.state.value.busy)
        assertFalse(parallel.cancelled)
        parallel.emit("""{"type":"delta","content":"继续"}""")
        parallel.emit("""{"type":"done"}"""); parallel.close()
        until { !controller.state.value.busy }
        assertEquals("并行保持继续", controller.messages.single { it.content.startsWith("并行保持") }.content)
    }

    /** 业务 done 后发生真实传输错误仍必须给出准确网络错误。 */
    @Test fun transportFailureAfterBusinessDoneStillReportsFailure() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"type":"delta","content":"回复"}""")
        main.emit("""{"type":"done"}""")
        until { controller.messages.any { it.status == "done" && it.role == "assistant" } }
        main.close(IllegalStateException("synthetic"))
        until { controller.state.value.noticeIsError }
        assertEquals("回复", controller.messages.single { it.role == "assistant" }.content)
    }

    /** 固定认证失效后任何旧事件都不能恢复私有消息；跨线程撤销清理可排队。 */
    @Test fun revokedAuthenticationRejectsLateEventsAndClearsPrivateState() = scenario {
        controller.send(payload("私有问题")); val main = stream(0)
        service.current = false
        controller.revokeScope()
        main.emit("""{"type":"delta","content":"不该出现"}""")
        until { controller.state.value.disposed }
        assertTrue(controller.messages.isEmpty()); assertTrue(controller.protectedDeliveries.isEmpty())
        assertFalse(controller.send(payload("拒绝")))
        until { main.cancelled }
    }

    /** 普通发送绑定当前身份，typed附件完整克隆，回显和输入清理仅在接受后发生。 */
    @Test fun sendForcesSessionAndEchoAndClonesAttachmentState() = scenario {
        val attachment = AgentConversationAttachment("file", "/file", name = "合成", size = 1,
            sha256 = "a".repeat(64), ref = "ref-file", status = "ready")
        assertTrue(controller.send(obj("""{"text":" 问题 ","display_text":"展示","session_id":"foreign","echo_user":false,"files":[{"ref":"ref-file"}]}"""), listOf(attachment)))
        val request = stream(0)
        assertEquals(JsonPrimitive("s"), request.payload["session_id"])
        assertEquals(JsonPrimitive(true), request.payload["echo_user"])
        assertEquals(JsonPrimitive("问题"), request.payload["text"])
        attachment.name = "已变"
        assertEquals("合成", controller.messages.single().attachments.single().name)
        assertEquals("展示", controller.messages.single().content)
    }

    /** 非法发送不创建用户行、不发网络；合法 null 形状与空附件输入保持兼容。 */
    @Test fun malformedSendDoesNotMutateCanonicalState() = scenario {
        listOf("""{"text":"x","images":[{"ref":"r"}]}""", """{"text":"x","audio_refs":[false]}""",
            """{"text":"x","files":[{"ref":"r","size":33554433}]}""", """{"text":"x","original_message_id":1.5}""",
            """{"text":"x","unknown":"private"}""", """{"text":"x","files":[{"ref":"r","unknown":1}]}""")
            .forEach { assertFalse(controller.send(obj(it))) }
        assertTrue(controller.messages.isEmpty()); assertTrue(service.streams.isEmpty())
        assertTrue(controller.send(obj("""{"text":"x","images":null,"audio_refs":null,"files":null,"original_message_id":42.0}""")))
        stream(0)
    }

    /** dispose 幂等清理私有状态，普通离页不会被误当作认证注销。 */
    @Test fun explicitDisposeCancelsAllEffectsAndIsIdempotent() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        controller.dispose(); controller.dispose()
        assertTrue(controller.state.value.disposed)
        assertTrue(controller.messages.isEmpty()); assertFalse(controller.state.value.busy)
        assertFalse(controller.isPresentationCurrent(owner))
        until { main.cancelled }
    }

    /** 会话代次独立于可见周期，临时后台保留而切走返回同 ID 仍撤销。 */
    @Test fun conversationEpochSurvivesBackgroundButNotSwitchingBack() = scenario {
        val initial = controller.state.value.conversationEpoch
        controller.detachPresentation(owner)
        assertTrue(controller.isConversationCurrent(initial))
        owner = controller.attachPresentation()
        assertTrue(controller.isConversationCurrent(initial))
        controller.newSession("other")
        controller.newSession("s")
        assertFalse(controller.isConversationCurrent(initial))
        val beforeStop = controller.state.value.conversationEpoch
        controller.stop()
        assertFalse(controller.isConversationCurrent(beforeStop))
        stop(0).reply.complete(false)
    }

    /** 空历史读取成功也可恢复偏好，失败详情不能把未创建会话标为已建立。 */
    @Test fun onlySuccessfulHistoryEstablishesAnEmptySession() = scenario {
        assertFalse(controller.state.value.sessionEstablished)
        controller.openSession("s")
        history(0).reply.completeExceptionally(IllegalStateException("synthetic"))
        until { !controller.state.value.loading }
        assertFalse(controller.state.value.sessionEstablished)
        controller.openSession("s")
        history(1).reply.complete(AgentConversationHistory("s", mutableListOf(), false))
        until { !controller.state.value.loading }
        assertTrue(controller.messages.isEmpty())
        assertTrue(controller.state.value.sessionEstablished)
    }

    /** 缓存会话保留建立状态，新草稿清除状态且拒绝发送不会提前持久化。 */
    @Test fun newDraftIsEstablishedOnlyWhenSendIsAccepted() = scenario {
        loadCard()
        assertTrue(controller.state.value.sessionEstablished)
        controller.detachPresentation(owner)
        owner = controller.attachPresentation()
        assertTrue(controller.state.value.sessionEstablished)
        controller.newSession("draft")
        assertFalse(controller.state.value.sessionEstablished)
        assertFalse(controller.send(payload("")))
        assertFalse(controller.state.value.sessionEstablished)
        assertTrue(controller.send(payload("问题")))
        assertTrue(controller.state.value.sessionEstablished)
        stream(0)
    }

    /** 场景只注入串行调度器和网络效果，核心模型及事件归约均用生产实现。 */
    private fun scenario(test: suspend Environment.() -> Unit) = runBlocking {
        Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
            withContext(dispatcher) {
                val environment = Environment(dispatcher)
                try { environment.test() } finally { environment.controller.dispose() }
            }
        }
    }

    /** 单场景所有命令在一个 owner，等待明确业务条件而不是用固定睡眠伪造顺序。 */
    private class Environment(dispatcher: CoroutineDispatcher) {
        val service = Service()
        val controller = AgentConversationController(service, "scope", "s", dispatcher)
        var owner = controller.attachPresentation()
        /** 等待异步效果在同一串行 owner 上登记。 */
        suspend fun stream(index: Int): Stream { until { service.streams.size > index }; return service.streams[index] }
        /** 等待历史读取效果。 */
        suspend fun history(index: Int): History { until { service.histories.size > index }; return service.histories[index] }
        /** 等待选择提交效果。 */
        suspend fun callback(index: Int): Callback { until { service.callbacks.size > index }; return service.callbacks[index] }
        /** 等待后台停止效果。 */
        suspend fun stop(index: Int): Stop { until { service.stops.size > index }; return service.stops[index] }
        /** 使用完整规范历史恢复带真实按钮的卡片。 */
        suspend fun loadCard() {
            controller.openSession("s")
            history(0).reply.complete(AgentConversationHistory("s", mutableListOf(AgentConversationCodec.message(obj("""{"id":"a","role":"assistant","createdAt":1.25,"content":"卡片","choices":[{"id":"c","buttons":[{"label":"继续","callback_data":"cb"}]}]}"""))), false))
            until { !controller.state.value.loading }
        }
    }

    /** 流效果替身只调度已构造的 FFI 帧，不模拟或替代生产网络分帧器。 */
    private class Stream(val payload: JsonObject) {
        val channel = Channel<NativeAgentSseFrame>(Channel.UNLIMITED)
        var cancelled = false
        /** 交付一帧，事件类型及控制头分别传给真实归约器。 */
        suspend fun emit(data: String, event: String = "message", control: String? = null) {
            channel.send(NativeAgentSseFrame(SseEventFfi(event, data, null, data == "[DONE]"), control))
        }
        /** 以 HTTP EOF 或传输失败结束效果。 */
        fun close(error: Throwable? = null) { channel.close(error) }
    }
    /** 记录历史目标及受控返回，生产 codec 仍为实际实现。 */
    private data class History(val sessionId: String, val reply: CompletableDeferred<AgentConversationHistory> = CompletableDeferred())
    /** 记录完整 callback payload，避免 Pair 或来源类型转换。 */
    private data class Callback(val payload: JsonObject, val reply: CompletableDeferred<JsonElement> = CompletableDeferred())
    /** 记录后台停止目标，不与切会话的流式效果取消合并。 */
    private data class Stop(val sessionId: String, val reply: CompletableDeferred<Boolean> = CompletableDeferred())

    /** 固定作用域网络效果；实际 HTTP 组合由 Repository / Transport 专项回归覆盖。 */
    private class Service : AgentConversationService {
        @Volatile var current = true
        val streams = mutableListOf<Stream>()
        val histories = mutableListOf<History>()
        val callbacks = mutableListOf<Callback>()
        val stops = mutableListOf<Stop>()
        /** 模拟仓库不可变认证快照有效性。 */
        override fun isCurrentScope(): Boolean = current
        /** 记录一次历史效果并等待外部给出结果。 */
        override suspend fun history(sessionId: String): AgentConversationHistory = History(sessionId).also { histories += it }.reply.await()
        /** 记录完整回调效果并等待原始信封。 */
        override suspend fun callback(payload: JsonObject): JsonElement = Callback(payload).also { callbacks += it }.reply.await()
        /** 记录独立停止效果。 */
        override suspend fun stop(sessionId: String): Boolean = Stop(sessionId).also { stops += it }.reply.await()
        /** 在生产 Controller 的 owner 上交付帧，finally 观察取消是否真正发生。 */
        override fun stream(payload: JsonObject): Flow<NativeAgentSseFrame> = flow {
            val stream = Stream(payload).also { streams += it }
            try { for (frame in stream.channel) emit(frame) } finally { stream.cancelled = true }
        }
    }

    companion object {
        /** 等待可观察状态，超时直接使案例失败。 */
        private suspend fun until(predicate: () -> Boolean) { withTimeout(3_000) { while (!predicate()) yield() } }
        /** 创建合成输入，不读取真实账号或本地服务资料。 */
        private fun obj(json: String): JsonObject = Json.parseToJsonElement(json).jsonObject
        /** 最小普通输入，当前会话和回显由生产 Controller 强制设置。 */
        private fun payload(text: String): JsonObject = buildJsonObject { put("text", text) }
        /** 创建完整、可区分的新旧历史。 */
        private fun historyValue(session: String, content: String, metadata: JsonObject = JsonObject(emptyMap())) =
            AgentConversationHistory(session, mutableListOf(AgentConversationMessage("history-$content", content = content)), false, metadata)
        /** 合成完整选择回执，来源数值和显式 null 不转成字符串。 */
        private fun receipt(alreadySelected: Boolean = false): JsonObject = obj("""{"success":true,"message":"","data":{"message":"继续执行","already_selected":$alreadySelected,"display_message":"已选择","traditional":false,"session_id":"s","original_message_id":42,"original_chat_id":null,"choice_selection":{"choice_id":"c","selected_label":"继续","selected_value":"value"},"feedback":{"request_id":"c","selected_label":"继续","selected_value":"value"}}}""")
    }
}
