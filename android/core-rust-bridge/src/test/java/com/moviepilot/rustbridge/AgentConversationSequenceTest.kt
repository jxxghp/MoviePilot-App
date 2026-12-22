package com.moviepilot.rustbridge

import com.moviepilot.rustcore.NativeSseParser
import com.moviepilot.rustcore.SseEventFfi
import java.math.BigDecimal
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** 共享黄金序列实际经过宿主 Rust SSE、规范归约和回调核心，不能以资源存在代替消费。 */
@RunWith(Parameterized::class)
class AgentConversationSequenceTest(private val sequenceId: String, private val sequence: JsonObject) {
    /** 每条序列独立执行，逐个核对全部预期，并拒绝未知动作或新增但未消费的预期字段。 */
    @Test fun consumesSharedGoldenSequenceThroughProductionCore() {
        val environment = sequence.getValue("environment").jsonObject
        val sessionId = environment.text("sessionId")
        val adapter = AgentConversationAdapter(
            "fixture-scope", sessionId,
            sequence.getValue("initial").jsonArray.map(AgentConversationCodec::message),
        ) { environment.getValue("clockMs").jsonPrimitive.double }
        adapter.setProtectedPresentationActive(true)
        val main = adapter.registerRequest(environment.text("mainRunId"), environment.text("localAssistantId"))
        val contexts = mutableMapOf(main.runId to main)
        val callbacks = AgentConversationCallbacks(adapter)
        val streams = linkedMapOf<String, SequenceStream>()
        val followUps = mutableListOf<JsonObject>()
        var transaction: AgentConversationCallbackTransaction? = null
        var malformed = 0
        var recoveryRequired = false
        var businessFailures = 0

        /** 历史身份动作保留旧上下文，不登记旧请求来制造本不该有效的状态。 */
        fun contextFor(action: JsonObject): AgentConversationRunContext {
            val raw = action.getValue("context").jsonObject
            val runId = raw.text("runId")
            var context = contexts[runId]
            if (context == null && sequence["phase"]?.jsonPrimitive?.content != "identity-history") {
                context = adapter.registerRequest(runId, "local-$runId")
                contexts[runId] = context
            }
            val channel = raw.text("channel").let { if (it == "steeringAck") "main" else it }
            return (context ?: main.copy(runId = runId)).copy(sessionId = raw.text("sessionId"), channel = channel)
        }

        /** 只允许夹具声明的坏 JSON 计入错误；其它解析或业务异常立即使序列失败。 */
        fun consume(frames: List<SseEventFfi>, stream: SequenceStream) {
            for (frame in frames) {
                try {
                    val result = adapter.apply(frame.event, frame.data, stream.controlHeader, stream.context)
                    recoveryRequired = recoveryRequired || result.kind == "recoveryRequired"
                } catch (error: IllegalArgumentException) {
                    assertEquals("$sequenceId: unexpected invalid event: ${error.message}", "{broken}", frame.data)
                    malformed++
                }
            }
        }

        try {
            for (rawAction in sequence.getValue("actions").jsonArray) {
                val action = rawAction.jsonObject
                val context = contextFor(action)
                when (val kind = action.text("kind")) {
                    "history" -> {
                        val result = adapter.replaceHistory(AgentConversationCodec.history(action.getValue("value")), context)
                        recoveryRequired = recoveryRequired || result.kind == "recoveryRequired"
                    }
                    "callback" -> {
                        val source = adapter.messages.first { it.choices.isNotEmpty() }
                        val card = source.choices.first()
                        val button = card.buttons.firstOrNull() ?: card.buttonRows.first().first()
                        if (transaction == null) transaction = callbacks.begin(card.id, source.uiId, button.callbackData)
                        assertNotNull(transaction)
                        val outcome = callbacks.applyEnvelope(action.getValue("value"), requireNotNull(transaction))
                        when (outcome.kind) {
                            "followUp" -> {
                                val payload = requireNotNull(outcome.payload)
                                followUps += payload
                                assertEquals(JsonPrimitive(false), payload["echo_user"])
                                assertEquals(JsonPrimitive(sessionId), payload["session_id"])
                                assertEquals(JsonPrimitive(source.id), payload["original_message_id"])
                                assertEquals("selected", source.choices.first().status)
                                val expectedSelection = action.getValue("value").jsonObject.getValue("data")
                                    .jsonObject.getValue("choice_selection").jsonObject
                                assertEquals(expectedSelection["selected_description"],
                                    AgentConversationCodec.encodeChoice(source.choices.first())["selected_description"])
                            }
                            "businessFailure" -> businessFailures++
                            "feedbackOnly", "rejected" -> Unit
                            else -> error("$sequenceId: unknown callback result ${outcome.kind}")
                        }
                    }
                    "event", "frame", "transport" -> {
                        val stream = streams.getOrPut(context.runId) {
                            SequenceStream(RustCoreBridge.createSseParser(), context,
                                action["controlHeader"]?.jsonPrimitive?.content)
                        }
                        val wire = when (kind) {
                            "transport" -> action.text("raw")
                            "frame" -> action.getValue("value").jsonObject.let {
                                "event: ${it.text("event")}\ndata: ${it.getValue("data")}\n\n"
                            }
                            else -> "data: ${action.getValue("value")}\n\n"
                        }
                        // UniFFI 接收 String；逐 Unicode 码点分块验证 Rust 行边界，不声称覆盖 OkHttp UTF-8 字节解码。
                        var offset = 0
                        while (offset < wire.length) {
                            val length = Character.charCount(wire.codePointAt(offset))
                            consume(stream.parser.pushChunk(wire.substring(offset, offset + length)), stream)
                            offset += length
                        }
                    }
                    else -> error("$sequenceId: unhandled action $kind")
                }
            }
            streams.values.forEach { consume(it.parser.finish(), it) }
            val encoded = AgentConversationCodec.encodeMessages(adapter.messages)
            val snapshot = requireNotNull(adapter.snapshot(main))
            val persisted = snapshot.getValue("messages").jsonArray
            val current = adapter.currentMessage(main)
            val currentWire = current?.let(AgentConversationCodec::encodeMessage)
            for ((key, expected) in sequence.getValue("expected").jsonObject) {
                val actual = when (key) {
                    "timeline" -> encoded
                    "history", "roundTripMessages" -> persisted
                    "uiMessageIds" -> JsonArray(adapter.messages.map { JsonPrimitive(it.uiId) })
                    "content", "tools", "segments", "choices", "attachments" -> currentWire?.get(key) ?: JsonNull
                    "followUpCount" -> JsonPrimitive(followUps.size)
                    "choiceSelection" -> followUps.lastOrNull()?.get("choice_selection") ?: JsonNull
                    "protectedOutput" -> JsonPrimitive(adapter.protectedDeliveries.joinToString("\n") { it.content })
                    "copyText" -> JsonPrimitive(adapter.messages.joinToString("\n") { it.content })
                    "exportText" -> JsonPrimitive(persisted.joinToString("\n") { it.jsonObject.text("content") })
                    "mainStreamOpen" -> JsonPrimitive(adapter.isRequestOpen(main))
                    "activeAssistantId" -> current?.id?.let(::JsonPrimitive) ?: JsonNull
                    "malformedEventCount" -> JsonPrimitive(malformed)
                    "recoveryRequired" -> JsonPrimitive(recoveryRequired)
                    "isProcessing" -> JsonPrimitive(adapter.isProcessing)
                    else -> error("$sequenceId: unhandled expectation $key")
                }
                assertEquals("$sequenceId: $key", normalized(expected), normalized(actual))
            }
            assertEquals(if (sequenceId == "agent-transport-heartbeat-and-malformed") 1 else 0, malformed)
            assertEquals(if (sequenceId == "agent-callback-business-rejection") 1 else 0, businessFailures)
            for (secret in adapter.protectedDeliveries) {
                assertFalse(snapshot.toString().contains(secret.content))
                assertTrue(adapter.messages.none { it.content.contains(secret.content) })
            }
        } finally {
            streams.values.forEach { it.parser.close() }
        }
    }

    /** 每个请求使用真正 UniFFI 解析器，控制头独立保存，不修改生成的 SSE 绑定。 */
    private data class SequenceStream(
        val parser: NativeSseParser,
        val context: AgentConversationRunContext,
        val controlHeader: String?,
    )

    /** 严格读取测试协议字符串，不对坏夹具静默补默认值。 */
    private fun JsonObject.text(key: String): String = getValue(key).jsonPrimitive.let {
        require(it.isString) { "$sequenceId: $key must be a string" }
        it.content
    }

    /** 与后端 exclude_none 一致忽略对象空值，数值按 JSON 数学值比较；空集合和字符串保留。 */
    private fun normalized(value: JsonElement): JsonElement = when (value) {
        is JsonObject -> JsonObject(value.filterValues { it != JsonNull }.mapValues { normalized(it.value) })
        is JsonArray -> JsonArray(value.map(::normalized))
        is JsonPrimitive -> if (value.isString || value == JsonNull || value.content in setOf("true", "false")) value
            else JsonPrimitive(BigDecimal(value.content).stripTrailingZeros())
    }

    /** 固定所有黄金身份；新增、删除或重复序列都会在参数化测试装载时失败。 */
    companion object {
        private val expectedIds = setOf(
            "agent-order-and-replacement", "agent-callback-replay", "agent-protected-output",
            "agent-transport-heartbeat-and-malformed", "agent-steering-ack-keeps-main-open",
            "agent-steering-applied-timeline-boundary", "agent-identity-target-replacement",
            "agent-replacement-legacy-segments", "agent-history-full-roundtrip", "agent-replacement-target-missing",
            "agent-identity-stale-context", "agent-processing-empty-history", "agent-order-without-replacement",
            "agent-protected-mixed-content", "agent-callback-double-unclaimed", "agent-callback-business-rejection",
        )

        /** 直接加载已同步资源，同一十六条数据驱动真实业务执行。 */
        @JvmStatic @Parameterized.Parameters(name = "{0}")
        fun sequences(): Collection<Array<Any>> {
            val text = requireNotNull(AgentConversationSequenceTest::class.java.classLoader)
                .getResourceAsStream("contracts/agent-conversation.json")!!.bufferedReader().use { it.readText() }
            val values = Json.parseToJsonElement(text).jsonObject.getValue("sequences").jsonArray
                .map { it.jsonObject }
            val ids = values.map { it.getValue("id").jsonPrimitive.content }
            assertEquals(expectedIds.size, ids.size)
            assertEquals(expectedIds, ids.toSet())
            return values.map { arrayOf(it.getValue("id").jsonPrimitive.content, it) }
        }
    }
}
