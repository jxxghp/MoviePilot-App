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
    /** 无主和他人的会话不能进入发送、停止或轮询，切回本人会话可继续。 */
    @Test fun historyOwnerGatesWritesAndProcessing() = scenario {
        listOf(JsonNull, JsonPrimitive("other"), JsonPrimitive("42")).forEachIndexed { index, owner ->
            val id = "session-$index"
            controller.openSession(id)
            history(index).reply.complete(AgentConversationHistory(id, mutableListOf(), index != 2,
                buildJsonObject { put("user_id", owner) }))
            until { !controller.state.value.loading }
            assertEquals(index != 2, controller.state.value.readOnly)
            if (index != 2) {
                assertFalse(controller.send(payload("保留草稿")))
                controller.stop()
                assertTrue(service.streams.isEmpty() && service.stops.isEmpty() && controller.messages.isEmpty())
                assertFalse(controller.state.value.busy)
            } else assertTrue(controller.send(payload("可以发送")))
        }
    }

    /** 来源账号数字相同也不能直接写入；重复点击仅准备一次，追问使用新会话和新实例。 */
    @Test fun continueChannelUsesFreshWebIdentity() = scenario {
        service.modern = true
        controller.openSession("telegram")
        history(0).reply.complete(channelHistory())
        until { !controller.state.value.loading }
        assertTrue(controller.state.value.canContinueChannel)
        assertFalse(controller.send(payload("不能发到来源")))
        controller.continueChannel(); controller.continueChannel()
        val request = history(1)
        val seed = service.preparations.single()
        assertEquals(obj("""{"session_id":"telegram","display_epoch":"$epoch","display_revision":"7"}"""), service.source)
        request.reply.complete(continuedHistory(seed))
        until { !controller.state.value.loading }
        assertFalse(controller.state.value.readOnly)
        assertEquals("来源正文", controller.messages.single().content)
        assertTrue(controller.send(payload("接着问")))
        val sent = stream(0).payload
        assertEquals(JsonPrimitive("web-agent:42:copy"), sent["session_id"])
        assertEquals(JsonPrimitive(serverId), sent["expected_display_epoch"])
        assertEquals(1, service.preparations.size)
    }

    /** 未宣告接续的旧服务、错误归属和切换后才完成的请求不能接管会话。 */
    @Test fun continueChannelRejectsIneligibleAndStaleResponses() = scenario {
        service.modern = true
        controller.openSession("telegram")
        history(0).reply.complete(channelHistory().copy(allowsChannelContinuation = false))
        until { !controller.state.value.loading }
        controller.continueChannel()
        assertTrue(service.preparations.isEmpty())
        controller.openSession("telegram")
        history(1).reply.complete(channelHistory())
        until { !controller.state.value.loading }
        controller.continueChannel()
        history(2).reply.complete(continuedHistory(service.preparations.single(), "other"))
        until { !controller.state.value.loading }
        assertTrue(controller.state.value.readOnly)
        assertEquals("telegram", controller.state.value.sessionId)
        service.ignoreHistoryCancellation = true
        controller.continueChannel()
        val pending = history(3)
        controller.newSession("new")
        pending.reply.complete(continuedHistory(service.preparations.last()))
        yield()
        assertEquals("new", controller.state.value.sessionId)
        assertFalse(controller.state.value.canContinueChannel)
        assertTrue(service.streams.isEmpty())
    }

    /** 离页时断流，服务端暂时只返回上一轮或空记录，回来后仍能看到本轮并接收最终答复。 */
    @Test fun returningAfterDisconnectKeepsTurnUntilHistoryCatchesUp() = scenario {
        loadCard()
        controller.send(payload("接着问"))
        val main = stream(0)
        main.emit("""{"type":"start","session_id":"s","assistant_message_id":"reply"}""")
        main.emit("""{"type":"delta","content":"回复开头"}""")
        until { controller.messages.last().content == "回复开头" }
        val before = controller.messages.map { it.uiId to it.content }
        controller.detachPresentation(owner)
        main.close()
        until { controller.state.value.backgroundStatusPending }
        owner = controller.attachPresentation()
        history(1).reply.complete(AgentConversationHistory("s", mutableListOf(controller.messages.first()), true))
        nextProcessingCheck()
        assertEquals(before, controller.messages.map { it.uiId to it.content })
        history(2).reply.complete(AgentConversationHistory("s", mutableListOf(), false))
        nextProcessingCheck()
        assertEquals(before, controller.messages.map { it.uiId to it.content })
        history(3).reply.complete(AgentConversationHistory("s", mutableListOf(controller.messages.first()), false))
        until { !controller.state.value.busy }
        assertEquals(before, controller.messages.map { it.uiId to it.content })
        controller.detachPresentation(owner)
        owner = controller.attachPresentation()
        val final = AgentConversationMessage("reply", content = "回复开头和结尾")
        history(4).reply.complete(AgentConversationHistory("s", mutableListOf(
            controller.messages.first(), AgentConversationCodec.cloneMessage(controller.messages[1]), final,
        ), false))
        until { controller.messages.last().content == final.content }
        assertNull(controller.state.value.unconfirmedStart)
        assertEquals(listOf("s"), service.remembered)
        assertEquals(before.last().first, controller.messages.last().uiId)
        assertEquals(3, controller.messages.size)
        assertEquals(1, service.streams.size)
        assertTrue(controller.send(payload("继续")))
        assertEquals(JsonPrimitive("s"), stream(1).payload["session_id"])
    }

    /** 初始空闲快照不能证明断流后的后台空闲，必须重新读取 true 并等到权威 false。 */
    @Test fun processingRecoveryRechecksInitialFalseAfterEof() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"type":"tool","tool_id":"t","tool_name":"search","status":"running"}""")
        main.emit("""{"type":"delta","content":"部分"}""")
        until { controller.messages.any { it.content == "部分" } }
        main.close()
        val checking = history(0)
        assertTrue(controller.state.value.busy)
        assertFalse(controller.state.value.loading)
        val own = controller.messages.single { it.role == "assistant" }
        assertEquals("error", own.status); assertEquals("error", own.tools.single().status)
        val notice = controller.state.value.notice
        checking.reply.complete(AgentConversationHistory("s", mutableListOf(), true))
        nextProcessingCheck()
        val later = history(1)
        assertTrue(controller.state.value.busy)
        assertEquals("部分", controller.messages.single { it.role == "assistant" }.content)
        later.reply.complete(historyValue("s", "后台最终结果"))
        until { !controller.state.value.busy }
        assertEquals(listOf("后台最终结果", "问题", "部分"), controller.messages.map { it.content })
        assertEquals(controller.messages[1].uiId, controller.state.value.unconfirmedStart)
        assertEquals(notice, controller.state.value.notice)
    }

    /** 已知后台忙碌的历史在没有本地流时也要自动确认，不能停留在过期 true。 */
    @Test fun processingRecoveryRechecksLoadedTrueHistory() = scenario {
        controller.openSession("s")
        history(0).reply.complete(AgentConversationHistory("s", mutableListOf(), true))
        val checking = history(1)
        assertTrue(controller.state.value.busy)
        assertFalse(controller.state.value.loading)
        checking.reply.complete(historyValue("s", "已完成"))
        until { !controller.state.value.busy }
        assertEquals("已完成", controller.messages.single().content)
    }

    /** 重新打开慢任务，间歇失败被有效快照分隔，最后应只显示更新后的正文并恢复发送。 */
    @Test fun reopenedTaskRecoversAcrossTransientFailures() = scenario {
        service.modern = true
        controller.newSession("away")
        controller.openSession("s")
        val running = detail("s", "1", rows = listOf(AgentConversationMessage("r", content = "部分")))
            .copy(isProcessing = true)
        history(0).reply.complete(running)
        repeat(4) { index ->
            history(2 * index + 1).reply.completeExceptionally(AgentConversationHttpFailure(503))
            until { controller.state.value.noticeIsError }
            assertTrue(controller.state.value.busy)
            assertEquals("部分", controller.messages.single().content)
            nextProcessingCheck()
            history(2 * index + 2).reply.complete(running)
            nextProcessingCheck()
            assertTrue(controller.state.value.notice.isEmpty())
            assertTrue(controller.state.value.busy)
        }
        history(9).reply.complete(detail("s", "2", rows = listOf(AgentConversationMessage("r", content = "完整回复"))))
        until { !controller.state.value.busy }
        assertEquals("完整回复", controller.messages.single().content)
        assertFalse(controller.state.value.backgroundStatusPending)
        assertTrue(service.streams.isEmpty())
        assertTrue(controller.send(payload("下一轮")))
        assertEquals(JsonPrimitive("s"), stream(0).payload["session_id"])
    }

    /** 持续故障有界停止，确认会话不存在立即结束。两种情况均保留上次可见的记录。 */
    @Test fun reopenedTaskStopsAfterConsecutiveErrorsOrDeletion() {
        for ((status, attempts) in listOf(503 to 4, 408 to 4, 429 to 4, 404 to 1, 409 to 1)) scenario {
            service.modern = true
            controller.openSession("s")
            history(0).reply.complete(detail("s", "1", rows = listOf(AgentConversationMessage("r", content = "部分")))
                .copy(isProcessing = true))
            repeat(attempts) { index ->
                history(index + 1).reply.completeExceptionally(AgentConversationHttpFailure(status))
                if (index + 1 < attempts) nextProcessingCheck()
            }
            until { !controller.state.value.busy }
            assertEquals("部分", controller.messages.single().content)
            assertTrue(controller.state.value.noticeIsError)
            assertFalse(controller.state.value.backgroundStatusPending)
            assertEquals(attempts + 1, service.histories.size)
            assertTrue(controller.state.value.historyRetryAvailable)
            controller.showServerHistory()
            assertEquals(attempts + 1, service.histories.size)
            controller.openSession("s")
            history(attempts + 1).reply.complete(detail("s", "2", rows = listOf(AgentConversationMessage("r", content = "已恢复"))))
            until { !controller.state.value.loading }
            assertEquals("已恢复", controller.messages.single().content)
            assertFalse(controller.state.value.historyRetryAvailable)
            assertFalse(controller.state.value.noticeIsError)
            assertTrue(service.streams.isEmpty())
        }
    }

    /** 旧停止不能成为新 A 代次的权威；其完成挡住旧 GET，只有新 GET false 才解除未知。 */
    @Test fun processingRecoveryStopReceiptGuardsHistoryStartedAfterReturn() {
        for (outcome in listOf("true", "false", "failure")) for (oldProcessing in listOf(true, false)) scenario {
            controller.stop(); val pending = stop(0)
            controller.newSession("other"); controller.openSession("s")
            val older = history(0)
            assertFalse(controller.send(payload("旧stop尚在途")))
            val beforeNotice = controller.state.value.notice
            val beforeReceipt = controller.state.value.revision
            if (outcome == "failure") pending.reply.completeExceptionally(IllegalStateException("synthetic old stop"))
            else pending.reply.complete(outcome == "true")
            until { controller.state.value.revision > beforeReceipt }
            assertEquals(beforeNotice, controller.state.value.notice)
            assertTrue(controller.state.value.busy)
            older.reply.complete(AgentConversationHistory("s", mutableListOf(), oldProcessing))
            val checking = history(1)
            assertFalse(controller.state.value.loading)
            assertTrue(controller.state.value.busy)
            assertTrue(controller.state.value.backgroundStatusPending)
            assertEquals(beforeNotice, controller.state.value.notice)
            checking.reply.complete(historyValue("s", "新A权威"))
            until { !controller.state.value.busy }
            assertEquals("新A权威", controller.messages.single().content)
        }
    }

    /** 初始 true/false 的 EOF、网络和坏结构均为未知，失败和 true 只在等待后重试。 */
    @Test fun processingRecoveryCoversInitialStateAndEveryIndeterminateEnding() {
        for (initial in listOf(false, true)) for (ending in listOf("eof", "network", "malformed")) scenario {
            controller.openSession("s")
            history(0).reply.complete(AgentConversationHistory("s", mutableListOf(), initial))
            until { !controller.state.value.loading }
            if (initial) history(1)
            controller.send(payload("问题")); val main = stream(0)
            if (initial) service.histories[1].reply.complete(AgentConversationHistory("s", mutableListOf(), true))
            main.emit("""{"type":"thinking","status":"running"}""")
            main.emit("""{"type":"tool","tool_id":"t","tool_name":"search","status":"running"}""")
            main.emit("""{"type":"delta","content":"部分"}""")
            until { controller.messages.any { it.content == "部分" } }
            val readIndex = service.histories.size
            when (ending) {
                "eof" -> main.close()
                "network" -> main.close(IllegalStateException("synthetic network"))
                else -> main.emit("""{"type":"delta","content":false}""")
            }
            val checking = history(readIndex)
            assertTrue(controller.state.value.busy); assertTrue(controller.state.value.backgroundStatusPending)
            val partial = controller.messages.last()
            assertEquals("error", partial.status); assertEquals(false, partial.thinking)
            assertEquals("error", partial.tools.single().status)
            assertEquals("部分", partial.content)
            val notice = controller.state.value.notice
            checking.reply.completeExceptionally(IllegalStateException("synthetic history failure"))
            nextProcessingCheck()
            assertTrue(controller.state.value.busy); assertTrue(controller.state.value.backgroundStatusPending)
            assertEquals(notice, controller.state.value.notice)
            val retry = history(readIndex + 1)
            retry.reply.complete(AgentConversationHistory("s", mutableListOf(), true))
            nextProcessingCheck()
            assertTrue(controller.state.value.busy); assertFalse(controller.state.value.backgroundStatusPending)
            assertEquals("部分", partial.content)
            history(readIndex + 2).reply.complete(historyValue("s", "最终落盘"))
            until { !controller.state.value.busy }
            assertEquals(listOf("最终落盘", "问题", "部分"), controller.messages.map { it.content })
            assertEquals(controller.messages[1].uiId, controller.state.value.unconfirmedStart)
            assertEquals(notice, controller.state.value.notice)
            assertEquals(1, service.streams.size); assertTrue(service.stops.isEmpty())
        }
    }

    /** 并行流未结束时延后 GET，不能覆盖其后续工具和正文。 */
    @Test fun processingRecoveryDefersWhileParallelStreamOwnsNewContent() = scenario {
        controller.send(payload("一")); val main = stream(0)
        main.emit("""{"type":"delta","content":"一部分"}""")
        controller.send(payload("二")); val parallel = stream(1)
        parallel.emit("""{"type":"tool","tool_id":"t","tool_name":"search","status":"running"}""")
        parallel.emit("""{"type":"delta","content":"二前文"}""")
        until { controller.messages.any { it.content == "二前文" } }
        main.close(); until { main.cancelled }
        assertTrue(service.histories.isEmpty())
        assertTrue(controller.state.value.busy)
        parallel.emit("""{"type":"tool","tool_id":"t","status":"done"}""")
        parallel.emit("""{"type":"delta","content":"二后文"}""")
        parallel.emit("""{"type":"done"}"""); parallel.close()
        val checking = history(0)
        assertEquals("一部分", controller.messages.filter { it.role == "assistant" }[0].content)
        val other = controller.messages.last()
        assertEquals("二前文二后文", other.content)
        assertEquals("done", other.status); assertEquals("done", other.tools.single().status)
        assertTrue(controller.state.value.busy)
        checking.reply.complete(historyValue("s", "服务端最终历史"))
        until { !controller.state.value.busy }
    }

    /** 新发送撤销旧查询，新流正文及 busy 不受迟到 false 影响，最后再获取新历史。 */
    @Test fun processingRecoveryRejectsOldFalseAfterNewSend() = scenario {
        controller.send(payload("一")); stream(0).close()
        val old = history(0)
        controller.send(payload("二")); val fresh = stream(1)
        fresh.emit("""{"type":"delta","content":"新正文"}""")
        until { controller.messages.any { it.content == "新正文" } }
        old.reply.complete(historyValue("s", "旧历史"))
        repeat(10) { yield() }
        assertTrue(controller.state.value.busy)
        assertFalse(controller.messages.any { it.content == "旧历史" })
        assertEquals(1, service.histories.size)
        fresh.emit("""{"type":"done"}"""); fresh.close()
        history(1).reply.complete(historyValue("s", "新落盘"))
        until { !controller.state.value.busy }
        assertEquals(listOf("新落盘", "一", "二", "新正文"), controller.messages.map { it.content })
        assertEquals(controller.messages[1].uiId, controller.state.value.unconfirmedStart)
    }

    /** 回调期间暂停恢复，旧详情不得替换卡片；真实续流完成后再确认。 */
    @Test fun processingRecoveryWaitsForCallbackAndItsFollowUp() = scenario {
        loadCard()
        controller.send(payload("问题")); stream(0).close()
        val old = history(1)
        val card = controller.messages.first()
        assertTrue(controller.choose("c", card.uiId, "cb"))
        callback(0)
        old.reply.complete(historyValue("s", "旧卡片历史"))
        repeat(10) { yield() }
        assertTrue(controller.messages.any { it.uiId == card.uiId })
        assertEquals(2, service.histories.size)
        callback(0).reply.complete(receipt())
        val followUp = stream(1)
        assertEquals(2, service.histories.size)
        followUp.emit("""{"type":"delta","content":"续答"}""")
        followUp.emit("""{"type":"done"}"""); followUp.close()
        history(2).reply.complete(historyValue("s", "最终续答"))
        until { !controller.state.value.busy }
        assertEquals(2, service.streams.size)
    }

    /** 用户主动读取优先于 quiet 查询，旧结果也不能释放新 loading。 */
    @Test fun processingRecoveryManualReadSupersedesQuietQuery() = scenario {
        controller.send(payload("问题")); stream(0).close()
        val quiet = history(0)
        controller.openSession("s"); val manual = history(1)
        quiet.reply.complete(historyValue("s", "过期"))
        repeat(10) { yield() }
        assertTrue(controller.state.value.loading)
        manual.reply.complete(historyValue("s", "手动最终历史"))
        until { !controller.state.value.loading && !controller.state.value.busy }
        assertEquals(listOf("手动最终历史", "问题"), controller.messages.map { it.content })
        assertEquals(controller.messages[1].uiId, controller.state.value.unconfirmedStart)
        assertEquals(2, service.histories.size)
    }

    /** 离页撤销当前 GET，重新展示才继续，旧 finally 不能抢走新查询资格。 */
    @Test fun processingRecoveryPausesOnDetachAndResumesOnAttach() = scenario {
        controller.send(payload("问题")); stream(0).close()
        val old = history(0)
        controller.detachPresentation(owner)
        old.reply.complete(historyValue("s", "旧返回"))
        repeat(10) { yield() }
        assertTrue(controller.state.value.busy)
        assertEquals(1, service.histories.size)
        owner = controller.attachPresentation()
        history(1).reply.complete(AgentConversationHistory("s", mutableListOf(), true))
        nextProcessingCheck()
        history(2).reply.complete(historyValue("s", "最终"))
        until { !controller.state.value.busy }
    }

    /** 会话切走返回和认证撤销都阻止旧查询 true、false 与异常写入当前会话。 */
    @Test fun processingRecoveryRejectsSessionAndAuthLateResults() {
        for (change in listOf("session", "auth")) for (result in listOf("true", "false", "error")) scenario {
            controller.send(payload("问题")); stream(0).close()
            val old = history(0)
            if (change == "session") { controller.newSession("other"); controller.newSession("s") }
            else { service.current = false; controller.revokeScope(); until { controller.state.value.disposed } }
            if (result == "error") old.reply.completeExceptionally(IllegalStateException("old"))
            else old.reply.complete(AgentConversationHistory("s", mutableListOf(), result == "true"))
            repeat(10) { yield() }
            if (change == "session") {
                assertEquals(listOf("问题"), controller.messages.map { it.content })
                assertEquals(controller.messages.single().uiId, controller.state.value.unconfirmedStart)
            } else {
                assertTrue(controller.messages.isEmpty())
                assertNull(controller.state.value.unconfirmedStart)
            }
            assertFalse(controller.state.value.busy)
            assertEquals("", controller.state.value.notice)
            assertEquals(1, service.histories.size)
        }
    }

    /** ACK 的正常、错误和 EOF 只结束控制请求，不能清后台恢复需求。 */
    @Test fun processingRecoverySurvivesEveryAckEnding() {
        for (ending in listOf("done", "error", "eof")) scenario {
            controller.openSession("s")
            history(0).reply.complete(AgentConversationHistory("s", mutableListOf(), true))
            val old = history(1)
            controller.send(payload("补充")); val ack = stream(0)
            ack.emit("""{"type":"start","session_id":"s","assistant_message_id":"ack"}""", control = "steering")
            if (ending != "eof") ack.emit("""{"type":"$ending","assistant_message_id":"ack","message":"控制回执"}""", control = "steering")
            old.reply.complete(historyValue("s", "旧false"))
            ack.close()
            val checking = history(2)
            assertTrue(controller.state.value.busy)
            assertEquals(0, controller.messages.count { it.role == "assistant" })
            checking.reply.complete(historyValue("s", "最终历史"))
            until { !controller.state.value.busy }
        }
    }

    /** 停止失败保留最后已知 true 和原失败反馈，权威失败不能降级为空闲。 */
    @Test fun processingRecoveryRechecksFailedStopWithoutForgingIdle() = scenario {
        controller.openSession("s")
        history(0).reply.complete(AgentConversationHistory("s", mutableListOf(), true))
        val old = history(1)
        controller.stop(); stop(0).reply.completeExceptionally(IllegalStateException("synthetic"))
        old.reply.complete(historyValue("s", "旧false"))
        val checking = history(2)
        assertTrue(controller.state.value.busy); assertTrue(controller.state.value.backgroundStatusPending)
        val notice = controller.state.value.notice
        assertTrue(notice.contains("后台任务可能仍在运行"))
        checking.reply.completeExceptionally(IllegalStateException("synthetic GET failure"))
        nextProcessingCheck()
        assertTrue(controller.state.value.busy)
        assertEquals(notice, controller.state.value.notice)
        history(3).reply.complete(historyValue("s", "已空闲"))
        until { !controller.state.value.busy }
    }

    /** 忽略取消的旧 GET 未返回前不得创建第二条 quiet GET，新主流仍能优先发送并完成。 */
    @Test fun processingRecoveryKeepsFlightUntilNonCooperativeGetReturns() = scenario {
        service.ignoreHistoryCancellation = true
        controller.send(payload("一")); stream(0).close()
        val old = history(0)
        controller.detachPresentation(owner); owner = controller.attachPresentation()
        controller.send(payload("二")); val fresh = stream(1)
        fresh.emit("""{"type":"delta","content":"新正文"}""")
        fresh.emit("""{"type":"done"}"""); fresh.close()
        until { fresh.cancelled }
        repeat(10) { yield() }
        assertEquals(1, service.histories.size)
        assertTrue(controller.state.value.busy)
        old.reply.complete(historyValue("s", "旧false"))
        val checking = history(1)
        assertTrue(controller.messages.any { it.content == "新正文" })
        assertFalse(controller.messages.any { it.content == "旧false" })
        checking.reply.complete(historyValue("s", "新落盘"))
        until { !controller.state.value.busy }
    }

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
        val pendingNotice = controller.state.value.notice
        stopped.reply.complete(true)
        history(0)
        assertTrue(controller.state.value.busy)
        assertEquals(pendingNotice, controller.state.value.notice)
        until { main.cancelled }
        confirmBackendIdle(0)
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
        history(1)
        assertTrue(controller.state.value.busy)
        assertEquals("正在停止后台任务，请稍后再发送。", controller.state.value.notice)
        confirmBackendIdle(1)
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
        history(0)
        assertTrue(controller.state.value.busy)
        assertEquals("正在停止后台任务，请稍后再发送。", controller.state.value.notice)
        confirmBackendIdle(0)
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
        history(1)
        assertTrue(controller.state.value.busy)
        assertEquals("正在停止后台任务，请稍后再发送。", controller.state.value.notice)
        confirmBackendIdle(1)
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
        val beforeReceipt = controller.state.value.revision
        val pendingNotice = controller.state.value.notice
        clientStop.reply.complete(true)
        until { controller.state.value.revision > beforeReceipt }
        assertEquals(pendingNotice, controller.state.value.notice)
        assertTrue(controller.state.value.busy)
        assertEquals(1, service.histories.size)
        assertFalse(controller.send(payload("另一停止尚在途")))
        canonicalStop.reply.complete(true)
        history(1)
        assertTrue(controller.state.value.busy)
        assertEquals("正在停止后台任务，请稍后再发送。", controller.state.value.notice)
        confirmBackendIdle(1)
        assertTrue(controller.send(payload("全部停止完成后可发")))
    }

    /** 别名规范化后旧停止仅释放原登记，返回后的会话仍需新详情确认空闲。 */
    @Test fun stopReceiptReleasesGateAfterHistoryNormalizesPendingAlias() = scenario {
        controller.stop(); val pending = stop(0)
        controller.newSession("other")
        controller.openSession("s")
        history(0).reply.complete(historyValue("canonical", "历史", metadata = obj("""{"client_session_id":"s"}""")))
        until { !controller.state.value.loading }
        assertEquals("canonical", controller.sessionId)
        assertFalse(controller.send(payload("停止尚在途")))
        pending.reply.complete(true)
        history(1)
        assertTrue(controller.state.value.busy)
        assertEquals("正在停止后台任务，请稍后再发送。", controller.state.value.notice)
        confirmBackendIdle(1)
        assertTrue(controller.send(payload("停止已完成")))
    }

    /** 停止失败不宣称后台完成，本地流取消且错误明确提示可能仍运行。 */
    @Test fun failedStopKeepsAccurateBackendWarning() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        controller.stop(); stop(0).reply.completeExceptionally(IllegalStateException("synthetic"))
        history(0)
        until { main.cancelled }
        assertTrue(controller.state.value.noticeIsError)
        assertTrue(controller.state.value.notice.contains("后台任务可能仍在运行"))
        assertTrue(controller.state.value.busy)
        confirmBackendIdle(0)
    }

    /** stopped=false 不是历史回执；保持忙碌并读取最终详情后才同步内容与空闲状态。 */
    @Test fun stoppedFalseHasExplicitSuccessfulNoTaskFeedback() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"type":"delta","content":"断流前正文"}""")
        until { controller.messages.any { it.content == "断流前正文" } }
        controller.stop(); val pendingStop = stop(0)
        assertTrue(controller.state.value.busy)
        pendingStop.reply.complete(false)
        val authoritative = history(0)
        assertTrue(controller.state.value.busy)
        assertTrue(controller.state.value.backgroundStatusPending)
        assertEquals("当前没有可停止的后台任务，正在同步会话记录。", controller.state.value.notice)
        authoritative.reply.complete(historyValue("s", "后台已完成的最终答复"))
        until { !controller.state.value.busy }
        assertFalse(controller.state.value.noticeIsError)
        assertEquals(listOf("后台已完成的最终答复", "问题", "断流前正文"), controller.messages.map { it.content })
        assertEquals(controller.messages[1].uiId, controller.state.value.unconfirmedStart)
        assertEquals("会话记录已同步，当前没有后台任务。", controller.state.value.notice)
        assertEquals(1, service.streams.size)
        assertEquals(1, service.stops.size)
    }

    /** 无业务终态的 EOF 保留部分内容并报中断，不把结构化运行工具写成 done。 */
    @Test fun unfinishedEofNeverForgesCompletedStructuredTools() = scenario {
        controller.send(payload("问题")); val main = stream(0)
        main.emit("""{"type":"tool","tool_id":"t","tool_name":"search","message":"查询","status":"running"}""")
        main.emit("""{"type":"delta","content":"部分"}""")
        until { controller.messages.any { it.content == "部分" } }
        main.close()
        history(0)
        val message = controller.messages.single { it.role == "assistant" }
        assertEquals("部分", message.content); assertEquals("error", message.status)
        assertEquals("error", message.tools.single().status)
        assertTrue(controller.state.value.noticeIsError)
        assertTrue(controller.state.value.busy)
        confirmBackendIdle(0)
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
        val initialCheck = history(1)
        assertTrue(controller.state.value.busy)
        val historyBefore = AgentConversationCodec.encodeMessage(controller.messages.single())
        assertTrue(controller.send(payload("问题"))); val main = stream(0)
        initialCheck.reply.complete(AgentConversationHistory("s", mutableListOf(), true))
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
        val confirmingIndex = service.histories.size
        main.emit("""{"type":"delta","assistant_message_id":"wire-main","content":"后半"}""")
        main.emit("""{"type":"done","assistant_message_id":"wire-main"}""")
        main.close()
        until { main.cancelled }
        assertEquals("前半后半", controller.messages.single { it.id == "wire-main" }.content)
        assertEquals("done", controller.messages.single { it.id == "wire-main" }.status)
        assertTrue(controller.state.value.busy)
        confirmBackendIdle(confirmingIndex)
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
        until { parallel.cancelled }
        assertEquals("并行保持继续", controller.messages.single { it.content.startsWith("并行保持") }.content)
        if (failure != "own-error") { history(1); assertTrue(controller.state.value.busy); confirmBackendIdle(1) }
        else until { !controller.state.value.busy }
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

    /** 旧服务历史滞后时保留未确认行、不按正文合并、拒绝坏身份，只有明确放弃且成功读取才移除。 */
    @Test fun legacyLaggingHistoryRetainsUnconfirmedAndExplicitDiscardRequiresCurrentRead() {
        for (interrupted in listOf(true, false)) scenario {
            val saved = AgentConversationMessage("saved", role = "assistant", createdAt = 1.0, content = "已保存")
            controller.openSession("s")
            history(0).reply.complete(AgentConversationHistory("s", mutableListOf(saved), false))
            until { !controller.state.value.loading }
            assertTrue(controller.send(payload("重复正文")))
            val main = stream(0)
            main.emit("""{"type":"start","session_id":"s","assistant_message_id":"answer"}""")
            main.emit("""{"type":"delta","content":"流式内容"}""")
            until { controller.messages.any { it.content == "流式内容" } }
            val localUser = controller.messages[1]
            val localAssistant = controller.messages[2]
            if (interrupted) main.close(IllegalStateException("synthetic disconnect"))
            else { main.emit("""{"type":"done"}"""); main.close() }
            if (interrupted) {
                val quiet = history(1)
                quiet.reply.complete(AgentConversationHistory("s", mutableListOf(AgentConversationCodec.cloneMessage(saved)), true))
                nextProcessingCheck()
                assertTrue(controller.state.value.busy)
                assertEquals(3, controller.messages.size)
                assertSame(localUser, controller.messages[1])
                assertSame(localAssistant, controller.messages[2])
                assertEquals(localUser.uiId, controller.state.value.unconfirmedStart)
                // 静默重试返回部分确认，仅相同 ID 替换，同正文不同 ID 绝不合并。
                val persisted = mutableListOf(
                    AgentConversationCodec.cloneMessage(saved),
                    AgentConversationMessage("different", role = "user", createdAt = 2.0, content = "重复正文"),
                    AgentConversationMessage("answer", role = "assistant", createdAt = 3.0, content = "完整答复"),
                )
                history(2).reply.complete(AgentConversationHistory("s", persisted, false))
                until { !controller.state.value.busy }
            } else {
                until { !controller.state.value.busy }
                controller.openSession("s")
                history(1).reply.complete(AgentConversationHistory("s", mutableListOf(AgentConversationCodec.cloneMessage(saved)), false))
                until { !controller.state.value.loading }
                assertEquals(3, controller.messages.size)
                assertSame(localUser, controller.messages[1])
                assertSame(localAssistant, controller.messages[2])
                assertEquals(localUser.uiId, controller.state.value.unconfirmedStart)
                controller.openSession("s")
                val persisted = mutableListOf(
                    AgentConversationCodec.cloneMessage(saved),
                    AgentConversationMessage("different", role = "user", createdAt = 2.0, content = "重复正文"),
                    AgentConversationMessage("answer", role = "assistant", createdAt = 3.0, content = "完整答复"),
                )
                history(2).reply.complete(AgentConversationHistory("s", persisted, false))
                until { !controller.state.value.loading }
            }
            assertEquals(listOf("已保存", "重复正文", "完整答复", "重复正文"), controller.messages.map { it.content })
            assertEquals(localAssistant.uiId, controller.messages[2].uiId)
            assertSame(localUser, controller.messages[3])
            assertEquals(localUser.uiId, controller.state.value.unconfirmedStart)
            // 重复消息 ID 与角色冲突整次原子拒绝，保留现有列表。
            val snapshot = AgentConversationCodec.encodeMessages(controller.messages)
            for (bad in listOf(
                mutableListOf(AgentConversationCodec.cloneMessage(saved), AgentConversationCodec.cloneMessage(saved)),
                mutableListOf(AgentConversationMessage(localUser.id, role = "assistant", createdAt = 4.0, content = "冲突")),
            )) {
                val nextIndex = service.histories.size
                controller.showServerHistory()
                history(nextIndex).reply.complete(AgentConversationHistory("s", bad, false))
                until { !controller.state.value.loading }
                assertEquals(snapshot, AgentConversationCodec.encodeMessages(controller.messages))
                assertTrue(controller.state.value.noticeIsError)
                assertEquals(localUser.uiId, controller.state.value.unconfirmedStart)
            }
            // 网络失败与离页重回均不能放弃本地未确认行。
            val failIndex = service.histories.size
            controller.showServerHistory()
            history(failIndex).reply.completeExceptionally(IllegalStateException("offline"))
            until { !controller.state.value.loading }
            assertEquals(snapshot, AgentConversationCodec.encodeMessages(controller.messages))
            assertEquals(localUser.uiId, controller.state.value.unconfirmedStart)
            val detachIndex = service.histories.size
            controller.showServerHistory()
            val late = history(detachIndex)
            controller.detachPresentation(owner)
            owner = controller.attachPresentation()
            late.reply.complete(AgentConversationHistory("s", mutableListOf(), false))
            repeat(10) { yield() }
            assertEquals(snapshot, AgentConversationCodec.encodeMessages(controller.messages))
            assertEquals(localUser.uiId, controller.state.value.unconfirmedStart)
            // 只有当前可见且本次读取成功才清除本地未确认内容。
            val discardIndex = service.histories.size
            controller.showServerHistory()
            history(discardIndex).reply.complete(AgentConversationHistory("s", mutableListOf(
                AgentConversationCodec.cloneMessage(saved),
                AgentConversationMessage("different", role = "user", createdAt = 2.0, content = "重复正文"),
                AgentConversationMessage("answer", role = "assistant", createdAt = 3.0, content = "完整答复"),
            ), false))
            until { !controller.state.value.loading }
            assertEquals(listOf("saved", "different", "answer"), controller.messages.map { it.id })
            assertNull(controller.state.value.unconfirmedStart)
            assertEquals(1, service.streams.size)
        }
    }

    /** 临时会话名切换为正式 ID 前必须通过完整历史校验，校验失败不改身份也不丢本地行。 */
    @Test fun aliasNormalizationSwitchesSessionOnlyAfterFullHistoryValidation() = scenario {
        controller.newSession("local-temp")
        assertTrue(controller.send(payload("待确认草稿")))
        val main = stream(0)
        main.emit("""{"type":"delta","content":"本地回复"}""")
        main.emit("""{"type":"done"}"""); main.close()
        until { !controller.state.value.busy }
        val localUser = controller.messages[0]
        val localAssistant = controller.messages[1]
        val aliasMeta = obj("""{"client_session_id":"local-temp"}""")
        val duplicate = AgentConversationMessage("dup", role = "assistant", createdAt = 1.0, content = "重复")
        // 重复 ID 和角色冲突都必须拒绝切换 canonical 会话 ID。
        for (bad in listOf(
            mutableListOf(duplicate, AgentConversationCodec.cloneMessage(duplicate)),
            mutableListOf(AgentConversationMessage(localUser.id, role = "assistant", createdAt = 2.0, content = "角色冲突")),
        )) {
            val idx = service.histories.size
            controller.openSession("local-temp")
            history(idx).reply.complete(AgentConversationHistory("canonical-srv", bad, false, aliasMeta))
            until { !controller.state.value.loading }
            assertEquals("local-temp", controller.sessionId)
            assertEquals(listOf("待确认草稿", "本地回复"), controller.messages.map { it.content })
            assertSame(localUser, controller.messages[0])
            assertSame(localAssistant, controller.messages[1])
            assertTrue(controller.state.value.noticeIsError)
        }
        // 合法历史通过后才正式切换 canonical ID，并继续保留未确认的本地行。
        val validIdx = service.histories.size
        controller.openSession("local-temp")
        history(validIdx).reply.complete(AgentConversationHistory(
            "canonical-srv",
            mutableListOf(AgentConversationMessage("srv-1", role = "assistant", createdAt = 1.0, content = "服务端历史")),
            false,
            aliasMeta,
        ))
        until { !controller.state.value.loading }
        assertEquals("canonical-srv", controller.sessionId)
        assertEquals(listOf("服务端历史", "待确认草稿", "本地回复"), controller.messages.map { it.content })
        assertEquals(localUser.uiId, controller.state.value.unconfirmedStart)
        // 别名已记录，再次以临时名读取直接解析到正式会话。
        val aliasIdx = service.histories.size
        controller.openSession("local-temp")
        assertEquals("canonical-srv", history(aliasIdx).sessionId)
    }

    /** 切换会话在内存暂存未确认分支，删除会话与退出账号同步释放，不复活旧内容。 */
    @Test fun switchingSessionsParksResumesForgetsAndClearsUnconfirmed() = scenario {
        assertTrue(controller.send(payload("分支消息")))
        val main = stream(0)
        main.emit("""{"type":"delta","content":"分支回复"}""")
        main.emit("""{"type":"done"}"""); main.close()
        until { !controller.state.value.busy }
        val rows = controller.messages.toList()
        controller.newSession("other")
        assertTrue(controller.messages.isEmpty())
        assertNull(controller.state.value.unconfirmedStart)
        assertEquals(listOf("s"), controller.state.value.pendingSessions)
        // 切回暂存会话立即恢复本地行，即使服务端返回空历史也保留。
        controller.openSession("s")
        assertSame(rows[0], controller.messages[0])
        assertSame(rows[1], controller.messages[1])
        assertEquals(rows[0].uiId, controller.state.value.unconfirmedStart)
        assertTrue(controller.state.value.pendingSessions.isEmpty())
        history(0).reply.complete(AgentConversationHistory("s", mutableListOf(), false))
        until { !controller.state.value.loading }
        assertEquals(2, controller.messages.size)
        assertEquals(rows[0].uiId, controller.state.value.unconfirmedStart)
        // 删除后台暂存会话后不能再出现。
        controller.newSession("other")
        assertEquals(listOf("s"), controller.state.value.pendingSessions)
        controller.forgetDeletedSession("s")
        assertTrue(controller.state.value.pendingSessions.isEmpty())
        controller.newSession("s")
        assertTrue(controller.messages.isEmpty())
        // 删除当前活动会话再新建时不会把已删行重新暂存。
        assertTrue(controller.send(payload("将删")))
        stream(1).apply { emit("""{"type":"done"}"""); close() }
        until { !controller.state.value.busy }
        controller.forgetDeletedSession("s")
        controller.newSession("fresh")
        assertTrue(controller.state.value.pendingSessions.isEmpty())
        // 退出账号（认证失效）同步清空暂存和当前未确认消息。
        assertTrue(controller.send(payload("登出前")))
        stream(2).apply { emit("""{"type":"done"}"""); close() }
        until { !controller.state.value.busy }
        controller.newSession("another")
        assertEquals(listOf("fresh"), controller.state.value.pendingSessions)
        service.current = false
        controller.revokeScope()
        until { controller.state.value.disposed }
        assertTrue(controller.messages.isEmpty())
        assertTrue(controller.state.value.pendingSessions.isEmpty())
        assertNull(controller.state.value.unconfirmedStart)
    }

    /** 首帧前发生中断，unknown 不退役。切换会话再回来只查询原轮次，提交后清空不能复活。 */
    @Test fun unknownTurnSurvivesSwitchUntilCommittedEvenAfterDeletion() = scenario {
        service.modern = true
        assertTrue(controller.send(payload("问题")))
        val main = stream(0)
        main.close()
        history(0).reply.complete(detail("s", "1", listOf(AgentHistoryTurnReceipt.Unknown(main.id()))))
        until { !controller.state.value.busy }
        assertEquals("问题", controller.messages.single().content)
        assertTrue(controller.state.value.pendingReceipts)
        assertFalse(controller.state.value.historyRetryAvailable)
        assertFalse(controller.state.value.notice.contains("保存"))
        assertFalse(controller.state.value.notice.contains("重新读取"))
        controller.newSession("other")
        assertEquals(listOf("s"), controller.state.value.pendingSessions)
        controller.openSession("s")
        val next = history(1)
        assertEquals(listOf("问题"), controller.messages.map { it.content })
        next.reply.complete(detail("s", "3", listOf(AgentHistoryTurnReceipt.Committed(main.id(), serverId, listOf("u"), "2"))))
        until { !controller.state.value.loading }
        assertFalse(controller.state.value.pendingReceipts)
        assertTrue(controller.messages.isEmpty())
        assertEquals(listOf(listOf(main.id()), listOf(main.id())), service.queries)
        assertEquals(listOf("s"), service.preparations)
        assertEquals(1, service.streams.size)
    }

    /** 离页撤销选择回调展示，重入只能查原回执；没有用户气泡也要保留恢复入口。 */
    @Test fun detachedCallbackKeepsReceiptWithoutStartingFollowup() = scenario {
        service.modern = true
        controller.openSession("s")
        val card = AgentConversationCodec.message(obj("""{"id":"a","role":"assistant","createdAt":0,"choices":[{"id":"c","buttons":[{"label":"继续","callback_data":"cb"}]}]}"""))
        history(0).reply.complete(detail("s", "1", rows = listOf(card)))
        until { !controller.state.value.loading }
        assertTrue(controller.choose("c", "a", "cb"))
        val id = callback(0).payload.getValue("client_turn_id").jsonPrimitive.content
        controller.detachPresentation(owner)
        owner = controller.attachPresentation()
        history(1).reply.complete(detail("s", "1", listOf(AgentHistoryTurnReceipt.Unknown(id)), listOf(card)))
        until { !controller.state.value.busy }
        assertTrue(controller.state.value.pendingReceipts)
        assertNull(controller.state.value.unconfirmedStart)
        controller.showServerHistory()
        history(2).reply.complete(detail("s", "2", listOf(AgentHistoryTurnReceipt.Unknown(id))))
        until { !controller.state.value.loading }
        assertEquals(listOf(emptyList(), listOf(id), listOf(id)), service.queries)
        assertFalse(controller.state.value.pendingReceipts)
        assertTrue(service.preparations.isEmpty()); assertTrue(service.streams.isEmpty())
        assertEquals(1, service.callbacks.size)
    }

    /** 回调已持久化的用户选择可以直接被续流引用，不能再创建一个用户气泡。 */
    @Test fun followUpReusesConfirmedSelection() = checkFollowUp("selection", true)

    /** 回调提交后已被删除的选择不再返回输入身份，续流正常展示回答。 */
    @Test fun followUpDoesNotReviveDeletedSelection() = checkFollowUp(null, true)

    /** 即使在同一会话中，未经本次回调确认的输入也不能成为续流的消息身份。 */
    @Test fun followUpRejectsForeignSelection() = checkFollowUp("other-selection", false)

    /** 先检查历史重读前的真实流式正文，避免最终 GET 掩盖客户端错拒 start 的问题。 */
    private fun checkFollowUp(input: String?, accepted: Boolean) = scenario {
        service.modern = true
        controller.openSession("s")
        val card = AgentConversationCodec.message(obj("""{"id":"a","role":"assistant","createdAt":1,"choices":[{"id":"c","buttons":[{"label":"继续","callback_data":"cb"}]}]}"""))
        history(0).reply.complete(detail("s", "1", rows = listOf(card)))
        until { !controller.state.value.loading }
        assertTrue(controller.choose("c", "a", "cb"))
        val feedback = callback(0)
        val id = feedback.payload.getValue("client_turn_id").jsonPrimitive.content
        val result = receipt()
        val meta = obj("""{"version":2,"display_epoch":"$epoch","display_revision":"2","turn_receipts":[{"client_turn_id":"$id","server_turn_id":"$serverId","display_state":"committed","commit_revision":"2","message_ids":["selection"]}]}""")
        val data = result.getValue("data").jsonObject + mapOf("history_meta" to meta, "selection_message_id" to JsonPrimitive("selection"))
        feedback.reply.complete(JsonObject(result + ("data" to JsonObject(data))))
        val follow = stream(0)
        assertNotEquals(id, follow.id())
        assertFalse(follow.payload.containsKey("selection_message_id"))
        val turn = JsonObject(follow.turn(steeringId, input) + ("display_revision" to JsonPrimitive("2")))
        follow.emit("""{"type":"start","session_id":"s","assistant_message_id":"reply","turn":$turn}""")
        follow.emit("""{"type":"delta","content":"续流正文"}""")
        follow.emit("""{"type":"done"}"""); follow.close()
        history(1)
        assertEquals(accepted, controller.messages.any { it.id == "reply" && it.content == "续流正文" })
        assertEquals(!accepted, controller.state.value.noticeIsError)
        assertFalse(controller.messages.any { it.role == "user" })
        assertEquals(listOf(emptyList(), listOf(follow.id())), service.queries)
        assertEquals(1, service.callbacks.size); assertEquals(1, service.streams.size)
    }

    /** 主流先应用补充输入，ACK 后到；两个独立轮次保留原 UI 身份，历史提交后不重放。 */
    @Test fun appliedSteeringBeforeAckBindsToIndependentInput() = scenario {
        service.modern = true
        controller.send(payload("主流"))
        val first = stream(0)
        first.emit("""{"type":"start","session_id":"s","assistant_message_id":"a","turn":${first.turn(serverId, "u")}}""")
        until { controller.messages.last().id == "a" }
        controller.send(payload("补充"))
        val second = stream(1)
        val userUi = controller.messages.last().uiId
        first.emit("""{"type":"steering","status":"applied","message_id":"track","assistant_message_id":"a","display_message":{"id":"v","role":"user","createdAt":0,"content":"补充"},"continuation_message_id":"b","turn":${second.turn(steeringId, "v")}}""")
        until { controller.messages.last().id == "b" || controller.state.value.noticeIsError }
        assertEquals(listOf("u", "a", "v", "b"), controller.messages.map { it.id })
        second.emit("""{"type":"start","session_id":"s","turn":${second.turn(steeringId)}}""", control = "steering")
        second.emit("""{"type":"steering","status":"queued","message_id":"track","turn":${second.turn(steeringId)}}""", control = "steering")
        second.emit("""{"type":"done"}""", control = "steering"); second.close()
        first.emit("""{"type":"delta","content":"续答"}"""); first.emit("""{"type":"done"}"""); first.close()
        val read = history(0)
        assertEquals(listOf(first.id(), second.id()), service.queries.single())
        assertEquals(listOf(first.id(), first.id(), second.id(), second.id()), controller.messages.map { it.localTurnId })
        assertEquals("续答", controller.messages.last().content)
        assertEquals(userUi, controller.messages[2].uiId)
        val ui = controller.messages.map { it.uiId }
        val snapshot = controller.messages.map { AgentConversationCodec.message(AgentConversationCodec.encodeMessage(it)) }
        read.reply.complete(detail("s", "1", listOf(
            AgentHistoryTurnReceipt.Committed(first.id(), serverId, listOf("u", "a"), "1"),
            AgentHistoryTurnReceipt.Committed(second.id(), steeringId, listOf("v", "b"), "1"),
        ), snapshot))
        until { !controller.state.value.busy }
        assertFalse(controller.state.value.pendingReceipts)
        assertEquals(ui, controller.messages.map { it.uiId })
        assertEquals(2, service.streams.size)
    }

    /** 普通聊天里的确认文本即使缺失轮次字段也不能按敏感控制请求移除。 */
    @Test fun missingTurnWithoutControlHeaderKeepsConfirmationText() = scenario {
        service.modern = true
        controller.send(payload("确认"))
        val main = stream(0)
        main.emit("""{"type":"start","session_id":"s"}""")
        main.close()
        history(0).reply.complete(detail("s", "0", listOf(AgentHistoryTurnReceipt.Unknown(main.id()))))
        until { !controller.state.value.busy }
        assertEquals("确认", controller.messages.single().content)
        assertTrue(controller.state.value.pendingReceipts)
        assertEquals(listOf(listOf(main.id())), service.queries)
        assertEquals(1, service.streams.size)
    }

    /** 经过服务端明确标记的敏感控制帧不进入历史或回执队列。 */
    @Test fun secretControlIsNotAnOrdinaryHistoryTurn() = scenario {
        service.modern = true
        controller.send(payload("取消"))
        val main = stream(0)
        main.emit("""{"type":"start","session_id":"s"}""", control = "secret-confirmation")
        main.emit("""{"type":"done"}""", control = "secret-confirmation"); main.close()
        until { !controller.state.value.busy && main.cancelled }
        assertTrue(controller.messages.isEmpty())
        assertFalse(controller.state.value.pendingReceipts)
        assertTrue(service.queries.isEmpty())
    }

    /** 复查回调使用新轮次，最终续流沿用首次请求并在提交后清除核对入口。 */
    @Test fun modernChoiceRechecksWithFreshCallbackAndResumesExactInput() = scenario {
        val first = interruptedChoice()
        assertFalse(controller.choose("c", "a", "cb"))
        assertFalse(controller.recoverChoice("c", "other"))
        assertTrue(controller.recoverChoice("c", "a"))
        assertFalse(controller.recoverChoice("c", "a"))
        val check = callback(1)
        val id = check.payload.getValue("client_turn_id")
        assertNotEquals(callback(0).payload["client_turn_id"], id)
        assertNotEquals(first.payload["client_turn_id"], id)
        check.completeChoice("3")
        val follow = stream(1)
        assertEquals(first.payload, follow.payload)
        val turn = JsonObject(follow.turn(steeringId, "selection") + ("display_revision" to JsonPrimitive("3")))
        follow.emit("""{"type":"start","session_id":"s","assistant_message_id":"reply","turn":$turn}""")
        follow.emit("""{"type":"delta","content":"已保留"}""")
        follow.emit("""{"type":"done"}"""); follow.close()
        history(2)
        assertEquals("已保留", controller.messages.last().content)
        assertEquals(listOf(first.id()), service.queries.last())
        val result = AgentHistoryTurnReceipt.Committed(first.id(), steeringId, listOf("selection", "reply"), "4")
        history(2).reply.complete(detail("s", "4", listOf(result),
            listOf(choiceCard(), AgentConversationMessage("selection", role = "user"), AgentConversationMessage("reply", content = "已保留"))))
        until { !controller.state.value.busy }
        assertFalse(controller.state.value.pendingReceipts)
        assertNull(controller.choiceRecovery("c", "a"))
        assertEquals(listOf("a", "selection", "reply"), controller.messages.map { it.id })
    }

    /** 首次选择已经领取只读取最新历史，不能把领取当作原续流已提交。 */
    @Test fun claimedChoiceOnlyReadsAndRetainsUnknownReceipt() = scenario {
        val first = interruptedChoice()
        assertTrue(controller.recoverChoice("c", "a"))
        callback(1).completeChoice("3", claimed = true)
        history(2).reply.complete(detail("s", "3", listOf(AgentHistoryTurnReceipt.Unknown(first.id())), listOf(choiceCard())))
        until { !controller.state.value.busy }
        assertTrue(controller.state.value.pendingReceipts)
        assertNull(controller.choiceRecovery("c", "a"))
        assertFalse(controller.choose("c", "a", "cb"))
        assertEquals(1, service.streams.size)
    }

    /** 回执改变执行参数时拒绝重发，仍保留原操作等待复查。 */
    @Test fun changedChoiceReceiptCannotAuthorizeDifferentStream() = scenario {
        interruptedChoice()
        assertTrue(controller.recoverChoice("c", "a"))
        callback(1).completeChoice("3", changed = true)
        history(2)
        assertEquals(1, service.streams.size)
        assertEquals(AgentChoiceRecovery.RECHECK, controller.choiceRecovery("c", "a"))
        assertFalse(controller.choose("c", "a", "cb"))
    }

    /** 准入后不再发起反馈或执行，历史提交时只撤销对应入口。 */
    @Test fun acceptedChoiceCannotStartAnotherCallbackOrStream() = scenario {
        val first = interruptedChoice()
        controller.openSession("s")
        history(2).reply.complete(detail("s", "3", listOf(AgentHistoryTurnReceipt.Accepted(first.id(), steeringId)), listOf(choiceCard())))
        history(3)
        assertEquals(AgentChoiceRecovery.READ_ONLY, controller.choiceRecovery("c", "a"))
        assertFalse(controller.recoverChoice("c", "a"))
        val result = AgentHistoryTurnReceipt.Committed(first.id(), steeringId, listOf("reply"), "4")
        history(3).reply.complete(detail("s", "4", listOf(result), listOf(choiceCard(), AgentConversationMessage("reply"))))
        until { !controller.state.value.busy }
        assertNull(controller.choiceRecovery("c", "a"))
        assertEquals(1, service.callbacks.size); assertEquals(1, service.streams.size)
    }

    /** 传统命令先查原回执，仍未知时使用完整原请求，不再翻译按钮。 */
    @Test fun traditionalUnknownResumesOnlyAfterExplicitSameTurnRead() = scenario {
        val first = interruptedChoice(traditional = true)
        assertTrue(controller.recoverChoice("c", "a"))
        assertFalse(controller.recoverChoice("c", "a"))
        val check = history(2)
        assertEquals(1, service.streams.size)
        assertEquals(listOf(first.id()), service.queries.last())
        check.reply.complete(detail("s", "2", listOf(AgentHistoryTurnReceipt.Unknown(first.id())), listOf(choiceCard())))
        assertEquals(first.payload, stream(1).payload)
        assertEquals(1, service.callbacks.size)
    }

    /** 传统命令复查收到已提交回执时不再发流。 */
    @Test fun traditionalCommitPreventsReplay() = scenario {
        val first = interruptedChoice(traditional = true)
        assertTrue(controller.recoverChoice("c", "a"))
        val result = AgentHistoryTurnReceipt.Committed(first.id(), steeringId, listOf("a"), "3")
        history(2).reply.complete(detail("s", "3", listOf(result), listOf(choiceCard())))
        until { !controller.state.value.loading }
        assertNull(controller.choiceRecovery("c", "a"))
        assertFalse(controller.state.value.pendingReceipts)
        assertEquals(1, service.callbacks.size); assertEquals(1, service.streams.size)
    }

    /** 离页时使传统命令核对失效，迟到的未知回执不再发送任何内容。 */
    @Test fun detachedTraditionalCheckCannotSendLateResult() = scenario {
        val first = interruptedChoice(traditional = true)
        controller.recoverChoice("c", "a")
        val check = history(2)
        controller.detachPresentation(owner)
        check.reply.complete(detail("s", "2", listOf(AgentHistoryTurnReceipt.Unknown(first.id())), listOf(choiceCard())))
        until { !controller.state.value.loading }
        assertEquals(1, service.streams.size)
    }

    /** 旧协议的传统命令只能重新读取，不能再提交翻译或执行。 */
    @Test fun legacyTraditionalButtonOnlyReadsHistory() = scenario {
        loadCard()
        controller.choose("c", "a", "cb")
        callback(0).reply.complete(obj("""{"success":true,"message":"","data":{"traditional":true,"message":"CALLBACK:cb","display_message":"继续","already_selected":false}}"""))
        stream(0).close()
        confirmBackendIdle(1)
        assertEquals(AgentChoiceRecovery.READ_ONLY, controller.choiceRecovery("c", "a"))
        assertTrue(controller.recoverChoice("c", "a"))
        history(2)
        assertEquals(1, service.callbacks.size); assertEquals(1, service.streams.size)
    }

    /** 切走时保存原选择，回到原消息仍可复查，删除时释放。 */
    @Test fun interruptedChoiceSurvivesSwitchUntilDeletion() = scenario {
        loadCard()
        controller.choose("c", "a", "cb")
        callback(0).reply.complete(receipt())
        stream(0)
        controller.newSession("other")
        assertTrue("s" in controller.state.value.pendingSessions)
        assertNull(controller.choiceRecovery("c", "a"))
        controller.openSession("s")
        history(1).reply.complete(AgentConversationHistory("s", mutableListOf(choiceCard()), false))
        until { !controller.state.value.loading }
        assertEquals(AgentChoiceRecovery.RECHECK, controller.choiceRecovery("c", "a"))
        assertFalse(controller.choose("c", "a", "cb"))
        assertTrue(controller.recoverChoice("c", "a"))
        callback(1).reply.complete(receipt())
        assertEquals(stream(0).payload, stream(1).payload)
        controller.forgetDeletedSession("s")
        controller.newSession("another")
        assertFalse("s" in controller.state.value.pendingSessions)
    }

    /** 业务已完成后传输失败仍报告网络错误，但不会开放任何再次执行的路径。 */
    @Test fun completedChoiceWithLateFailureCannotResume() = scenario {
        loadCard()
        assertTrue(controller.choose("c", "a", "cb"))
        callback(0).reply.complete(receipt())
        val follow = stream(0)
        follow.emit("""{"type":"done","message":"已完成"}""")
        until { controller.messages.any { it.content == "已完成" } }
        follow.close(IllegalStateException("late EOF"))
        until { controller.state.value.noticeIsError }
        assertNull(controller.choiceRecovery("c", "a"))
        assertFalse(controller.recoverChoice("c", "a"))
        assertEquals(1, service.streams.size)
    }

    /** 停止未结束的选择仍保留原操作，不能在后台停止等待期间继续。 */
    @Test fun stoppedChoiceCanRecheckOnlyAfterStopSettles() = scenario {
        loadCard()
        assertTrue(controller.choose("c", "a", "cb"))
        callback(0).reply.complete(receipt())
        stream(0)
        controller.stop()
        assertFalse(controller.recoverChoice("c", "a"))
        stop(0).reply.complete(true)
        until { !controller.state.value.busy }
        assertTrue(controller.recoverChoice("c", "a"))
        callback(1).reply.complete(receipt(alreadySelected = true))
        confirmBackendIdle(1)
        assertNull(controller.choiceRecovery("c", "a"))
        assertEquals(1, service.streams.size)
    }

    /** 返回历史中按钮已被替换，即使轮次未知也不能执行旧命令。 */
    @Test fun replacedTraditionalCardOnlyAllowsHistory() = scenario {
        val first = interruptedChoice(traditional = true)
        assertTrue(controller.recoverChoice("c", "a"))
        val changed = choiceCard().also { it.choices.single().buttons.single().callbackData = "different" }
        history(2).reply.complete(detail("s", "3", listOf(AgentHistoryTurnReceipt.Unknown(first.id())), listOf(changed)))
        until { !controller.state.value.loading }
        assertEquals(AgentChoiceRecovery.READ_ONLY, controller.choiceRecovery("c", "a"))
        assertFalse(controller.choose("c", "a", "different"))
        assertEquals(1, service.streams.size)
    }

    /** 历史清空全部按钮后仍能复查原选择，沿用首次续流的完整请求。 */
    @Test fun clearedSelectedCardResumesOnce() = scenario {
        val first = interruptedChoice(restored = clearedChoiceCard())
        assertFalse(controller.choose("c", "a", "cb"))
        assertTrue(controller.recoverChoice("c", "a"))
        assertFalse(controller.recoverChoice("c", "a"))
        callback(1).completeChoice("3")
        assertEquals(first.payload, stream(1).payload)
        assertEquals(2, service.callbacks.size)
        assertEquals(2, service.streams.size)
    }

    /** 已领取的选择即使已清空按钮也只读取历史，不执行第二次。 */
    @Test fun clearedClaimedCardOnlyRefreshesHistory() = scenario {
        val first = interruptedChoice(restored = clearedChoiceCard())
        assertTrue(controller.recoverChoice("c", "a"))
        callback(1).completeChoice("3", claimed = true)
        history(2).reply.complete(detail("s", "3", listOf(AgentHistoryTurnReceipt.Unknown(first.id())), listOf(clearedChoiceCard())))
        until { !controller.state.value.busy }
        assertNull(controller.choiceRecovery("c", "a"))
        assertEquals(2, service.callbacks.size)
        assertEquals(1, service.streams.size)
    }

    /** 缺少明确选择、文字或选值变化以及二维按钮被替换均不能继续执行。 */
    @Test fun changedSelectedCardOnlyAllowsHistory() {
        for (variant in listOf("status", "label", "value", "empty", "row", "original")) scenario {
            val row = clearedChoiceCard()
            val card = row.choices.single()
            when (variant) {
                "status" -> row.choices[0] = AgentConversationCodec.choice(
                    JsonObject(AgentConversationCodec.encodeChoice(card) - "status"),
                )
                "label" -> card.selectedLabel = "已更改"
                "value" -> card.selectedValue = "other"
                "empty" -> card.selectedValue = null
                "row" -> card.buttonRows.add(mutableListOf(AgentConversationChoiceButton("改选", "other")))
                "original" -> {
                    card.buttons.add(AgentConversationChoiceButton("继续", "cb"))
                    card.selectedLabel = "已更改"
                }
            }
            interruptedChoice(restored = row, expected = AgentChoiceRecovery.READ_ONLY)
            assertTrue(controller.recoverChoice("c", "a"))
            history(2)
            assertEquals(1, service.callbacks.size)
            assertEquals(1, service.streams.size)
        }
    }

    /** 复查在途期间选值发生变化，迟到的成功回执也不能授权续流。 */
    @Test fun replacedCardDuringRecheckRejectsLateFeedback() = scenario {
        interruptedChoice(restored = clearedChoiceCard())
        assertTrue(controller.recoverChoice("c", "a"))
        val check = callback(1)
        controller.messages.first { it.id == "a" }.choices.single().selectedValue = "other"
        check.completeChoice("3")
        history(2)
        assertEquals(AgentChoiceRecovery.READ_ONLY, controller.choiceRecovery("c", "a"))
        assertEquals(1, service.streams.size)
    }

    /** 清理凭据后原选择和恢复目录都必须释放，迟到回调不得再次执行。 */
    @Test fun revokedChoiceRecheckCannotSend() = scenario {
        interruptedChoice()
        assertTrue(controller.recoverChoice("c", "a"))
        val check = callback(1)
        service.current = false
        check.completeChoice("3")
        until { controller.state.value.disposed }
        assertNull(controller.choiceRecovery("c", "a"))
        assertTrue(controller.state.value.pendingSessions.isEmpty())
        assertEquals(1, service.streams.size)
    }

    /** 在真实控制器中建立版本 2 选择并模拟首帧之前断流和未知回执。 */
    private suspend fun Environment.interruptedChoice(
        traditional: Boolean = false, restored: AgentConversationMessage = choiceCard(),
        expected: AgentChoiceRecovery = AgentChoiceRecovery.RECHECK,
    ): Stream {
        service.modern = true
        controller.openSession("s")
        history(0).reply.complete(detail("s", "1", rows = listOf(choiceCard())))
        until { !controller.state.value.loading }
        assertTrue(controller.choose("c", "a", "cb"))
        if (traditional) callback(0).reply.complete(obj("""{"success":true,"message":"","data":{"traditional":true,"message":"CALLBACK:cb"}}"""))
        else callback(0).completeChoice("2")
        val first = stream(0)
        first.close(IllegalStateException("EOF"))
        history(1).reply.complete(detail("s", "2", listOf(AgentHistoryTurnReceipt.Unknown(first.id())), listOf(restored)))
        until { !controller.state.value.busy }
        assertTrue(controller.state.value.pendingReceipts)
        assertEquals(expected, controller.choiceRecovery("c", "a"))
        return first
    }

    /** 从服务端历史格式解码已经移除普通与分行按钮的选择。 */
    private fun clearedChoiceCard() = AgentConversationCodec.message(obj("""{"id":"a","role":"assistant","createdAt":1,"choices":[{"id":"c","status":"selected","selected_label":"继续","selected_value":"value","buttons":[],"button_rows":[]}]}"""))

    /** 用本次回调的真实输入身份生成独立提交，覆盖已领取和来源变化。 */
    private fun Callback.completeChoice(revision: String, claimed: Boolean = false, changed: Boolean = false) {
        val id = payload.getValue("client_turn_id").jsonPrimitive.content
        val result = receipt(claimed)
        val meta = obj("""{"version":2,"display_epoch":"$epoch","display_revision":"$revision","turn_receipts":[{"client_turn_id":"$id","server_turn_id":"$serverId","display_state":"committed","commit_revision":"$revision","message_ids":["selection"]}]}""")
        val data = result.getValue("data").jsonObject.toMutableMap()
        data["history_meta"] = meta
        data["selection_message_id"] = JsonPrimitive("selection")
        if (changed) data["original_chat_id"] = JsonPrimitive("other")
        reply.complete(JsonObject(result + ("data" to JsonObject(data))))
    }

    /** 每次读取都生成独立的服务端卡片对象，避免共享本地可变状态。 */
    private fun choiceCard() = AgentConversationCodec.message(obj("""{"id":"a","role":"assistant","createdAt":1,"choices":[{"id":"c","buttons":[{"label":"继续","callback_data":"cb"}]}]}"""))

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
        private val processingWaits = Channel<CompletableDeferred<Unit>>(Channel.UNLIMITED)
        val controller = AgentConversationController(service, "scope", "s", dispatcher) {
            val waiting = CompletableDeferred<Unit>()
            processingWaits.send(waiting)
            waiting.await()
        }
        var owner = controller.attachPresentation()
        /** 等待异步效果在同一串行 owner 上登记。 */
        suspend fun stream(index: Int): Stream { until { service.streams.size > index }; return service.streams[index] }
        /** 等待历史读取效果。 */
        suspend fun history(index: Int): History { until { service.histories.size > index }; return service.histories[index] }
        /** 等待选择提交效果。 */
        suspend fun callback(index: Int): Callback { until { service.callbacks.size > index }; return service.callbacks[index] }
        /** 等待后台停止效果。 */
        suspend fun stop(index: Int): Stop { until { service.stops.size > index }; return service.stops[index] }
        /** 只放行生产循环请求的下一次等待，不以直接调用 history 代替触发。 */
        suspend fun nextProcessingCheck() { withTimeout(3_000) { processingWaits.receive().complete(Unit) }; yield() }
        /** 案例明确提供权威 false；此前必须已精确断言正文与工具，服务替身绝不自动返回空闲。 */
        suspend fun confirmBackendIdle(index: Int) {
            val pending = history(index)
            val retained = controller.messages.map(AgentConversationCodec::cloneMessage).toMutableList()
            pending.reply.complete(AgentConversationHistory(controller.sessionId, retained, false))
            until { !controller.state.value.busy }
        }
        /** 使用完整规范历史恢复带真实按钮的卡片。 */
        suspend fun loadCard() {
            controller.openSession("s")
            history(0).reply.complete(AgentConversationHistory("s", mutableListOf(AgentConversationCodec.message(obj("""{"id":"a","role":"assistant","createdAt":1.25,"content":"卡片","choices":[{"id":"c","buttons":[{"label":"继续","callback_data":"cb"}]}]}"""))), false))
            until { !controller.state.value.loading }
        }
    }

    /** 流效果替身只调度已构造的 FFI 帧，不模拟或替代生产网络分帧器。 */
    private class Stream(val payload: JsonObject, private val historyHeader: String? = null) {
        val channel = Channel<NativeAgentSseFrame>(Channel.UNLIMITED)
        var cancelled = false
        /** 交付一帧，事件类型及控制头分别传给真实归约器。 */
        suspend fun emit(data: String, event: String = "message", control: String? = null) {
            channel.send(NativeAgentSseFrame(SseEventFfi(event, data, null, data == "[DONE]"), control, historyHeader))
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
        /** 固定当前账号，便于区分历史浏览和发送资格。 */
        override fun accountId(): String = "42"
        @Volatile var current = true
        var ignoreHistoryCancellation = false
        var modern = false
        var source: JsonObject? = null
        val preparations = mutableListOf<String>()
        val queries = mutableListOf<List<String>>()
        /** 切换合成服务声明；默认只支持旧服务。 */
        override suspend fun historyVersion2Supported() = modern
        /** 合成首次空实例，不把准备动作算作提交。 */
        override suspend fun prepareVersion2History(sessionId: String, continueFrom: JsonObject?): AgentConversationHistory {
            preparations += sessionId
            if (continueFrom != null) {
                source = continueFrom
                return history(sessionId)
            }
            return detail(sessionId, "0")
        }
        /** 所有回执都必须由具体场景显式提供。 */
        override suspend fun version2History(sessionId: String, requestedTurnIds: List<String>): AgentConversationHistory {
            queries += requestedTurnIds
            return history(sessionId)
        }
        /** 仅对该请求返回版本 2 确认头。 */
        override fun version2Stream(payload: JsonObject): Flow<NativeAgentSseFrame> = flow {
            val stream = Stream(payload, "2").also { streams += it }
            try { for (frame in stream.channel) emit(frame) } finally { stream.cancelled = true }
        }
        val streams = mutableListOf<Stream>()
        val histories = mutableListOf<History>()
        val callbacks = mutableListOf<Callback>()
        val stops = mutableListOf<Stop>()
        val remembered = mutableListOf<String?>()
        /** 记录写入时机，验证离页后仍能更新规范编号。 */
        override fun rememberSession(sessionId: String?) { remembered.add(sessionId) }
        /** 模拟仓库不可变认证快照有效性。 */
        override fun isCurrentScope(): Boolean = current
        /** 记录一次历史效果并等待外部给出结果。 */
        override suspend fun history(sessionId: String): AgentConversationHistory {
            val pending = History(sessionId).also { histories += it }
            return if (ignoreHistoryCancellation) withContext(NonCancellable) { pending.reply.await() } else pending.reply.await()
        }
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

    /** 版本历史与事件的合成身份。 */
    companion object {
        private const val epoch = "00000000-0000-4000-8000-000000000001"
        private const val serverId = "00000000-0000-4000-8000-000000000002"
        private const val steeringId = "00000000-0000-4000-8000-000000000003"

        /** 合成经过版本校验的会话快照，默认不包含任何回执。 */
        private fun detail(sessionId: String, revision: String, receipts: List<AgentHistoryTurnReceipt> = emptyList(),
            rows: List<AgentConversationMessage> = emptyList()) = AgentConversationHistory(sessionId, rows.toMutableList(), false,
                historyMetadata = AgentConversationHistoryMetadata(2, epoch, revision, receipts))

        /** 模拟已授权的 Telegram 展示快照。 */
        private fun channelHistory() = historyValue("telegram", "来源正文", obj("""{"user_id":"42","channel":"Telegram"}"""))
            .copy(historyMetadata = AgentConversationHistoryMetadata(2, epoch, "7", emptyList()), allowsChannelContinuation = true)

        /** 模拟来源正文已带入独立 Web 会话后的严格版本详情。 */
        private fun continuedHistory(seed: String, owner: String = "42") = historyValue("web-agent:42:copy", "来源正文",
            obj("""{"user_id":"$owner","channel":"WebAgent","client_session_id":"$seed"}"""))
            .copy(historyMetadata = AgentConversationHistoryMetadata(2, serverId, "1", emptyList()))

        /** 读取生产分配的客户端输入身份。 */
        private fun Stream.id() = payload.getValue("client_turn_id").jsonPrimitive.content

        /** 按服务器的真实 start 和 steering 形状生成已准入轮次。 */
        private fun Stream.turn(server: String, input: String? = null) = buildJsonObject {
            put("client_turn_id", id()); put("server_turn_id", server); put("display_state", "accepted")
            put("message_ids", JsonArray(emptyList())); put("commit_revision", JsonNull)
            put("display_epoch", epoch); put("display_revision", "0"); put("replayed", false)
            input?.let { put("input_message_id", it) }
        }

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
