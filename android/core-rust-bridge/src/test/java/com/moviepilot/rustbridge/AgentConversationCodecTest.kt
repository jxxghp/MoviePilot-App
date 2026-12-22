package com.moviepilot.rustbridge

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

/** 使用实际规范 codec 执行共享夹具与无损、原子性和严格类型边界。 */
class AgentConversationCodecTest {
    /** 共享事件、历史和展示附件逐项经过生产解码；未知事件按消费合同忽略。 */
    @Test fun sharedContractCasesUseProductionCodec() {
        val fixture = javaClass.classLoader!!.getResourceAsStream("contracts/agent-conversation.json")!!
            .use { Json.parseToJsonElement(it.bufferedReader().readText()).jsonObject }
        val seen = mutableSetOf<String>()
        fixture.getValue("cases").jsonArray.forEach { element ->
            val row = element.jsonObject
            val schema = row.getValue("schema").jsonPrimitive.content.substringAfterLast('/')
            if (schema !in setOf("Event", "SSEFrame", "Attachment", "SessionDetail", "Message")) return@forEach
            val id = row.getValue("id").jsonPrimitive.content
            val instance = row.getValue("instance")
            val valid = row.getValue("valid").jsonPrimitive.boolean
            seen += id
            if (id == "agent-unknown-event") {
                val event = instance.jsonObject
                assertEquals(event.getValue("type").jsonPrimitive.content,
                    AgentConversationCodec.validateEvent(event.getValue("type").jsonPrimitive.content, event).type)
                return@forEach
            }
            val decode = {
                when (schema) {
                    "Event" -> AgentConversationCodec.validateEvent(instance.jsonObject.getValue("type").jsonPrimitive.content, instance.jsonObject)
                    "SSEFrame" -> {
                        val frame = instance.jsonObject
                        val data = frame.getValue("data")
                        if (data is JsonPrimitive) assertEquals("[DONE]", data.content)
                        else AgentConversationCodec.validateEvent(
                            if (frame["event"] == JsonPrimitive("interaction-protected")) "interaction-protected"
                            else data.jsonObject.getValue("type").jsonPrimitive.content, data.jsonObject)
                    }
                    "Attachment" -> AgentConversationCodec.validateEvent("attachment", buildJsonObject { put("attachment", instance) })
                    "SessionDetail" -> AgentConversationCodec.history(instance)
                    "Message" -> AgentConversationCodec.message(instance)
                    else -> error("未覆盖的测试分支")
                }
            }
            if (valid) decode() else rejects(id, decode)
        }
        assertEquals(setOf(
            "agent-event-start", "agent-event-delta", "agent-event-tool", "agent-event-choice", "agent-event-attachment",
            "agent-event-message_update", "agent-event-thinking", "agent-event-steering", "agent-event-done", "agent-event-error",
            "agent-unknown-event", "agent-message-update-missing-target", "agent-choice-bad-row",
            "agent-generated-attachment-event-above-upload-limit", "agent-steering-applied-missing-display-message",
            "agent-steering-applied-missing-continuation-message-id", "agent-steering-applied-nonuser-display",
            "agent-data-type-priority", "agent-protected-named", "agent-done-sentinel", "agent-attachment-bad-hash",
            "agent-generated-attachment-above-upload-limit", "agent-history-processing", "agent-history-no-processing",
            "agent-response-model-session", "agent-response-model-message"), seen)
    }

    /** 历史小数时间戳、嵌套 null 与缺省字段不能在 round-trip 中丢失或补写。 */
    @Test fun roundTripPreservesFractionalTimeAndOptionalPresence() {
        val source = parse("""{"id":"a","role":"assistant","createdAt":123.125,"content":"正文", "tools":[{"id":"t","message":"工具","tool_name":null}],"segments":[{"type":"text","content":"正文","toolIndex":null}],"attachments":[{"kind":"file","url":"/f","name":null,"size":33554433}],"choices":[{"id":"c","title":null,"buttons":[{"label":"继续","callback_data":"cb","description":null}]}],"choice_selection":null,"steering_message_id":null,"thinking":false,"thinking_started_at":null,"thinking_elapsed_ms":12.5}""")
        val message = AgentConversationCodec.message(source)
        val encoded = AgentConversationCodec.encodeMessage(message)
        assertEquals(123.125, message.createdAt, 0.0)
        assertEquals(123.125, encoded.getValue("createdAt").jsonPrimitive.double, 0.0)
        assertEquals(JsonNull, encoded["choice_selection"])
        assertEquals(JsonNull, encoded["thinking_started_at"])
        assertEquals(JsonNull, encoded.getValue("segments").jsonArray[0].jsonObject["toolIndex"])
        assertEquals(JsonNull, encoded.getValue("tools").jsonArray[0].jsonObject["tool_name"])
        val attachment = encoded.getValue("attachments").jsonArray[0].jsonObject
        assertEquals(JsonNull, attachment["name"])
        assertFalse(attachment.containsKey("sha256"))
        assertEquals(33554433L, message.attachments.single().size)
        val choice = encoded.getValue("choices").jsonArray[0].jsonObject
        assertEquals(JsonNull, choice["title"])
        assertFalse(choice.containsKey("selected_value"))
        assertEquals(JsonNull, choice.getValue("buttons").jsonArray[0].jsonObject["description"])
        val minimal = AgentConversationCodec.encodeMessage(AgentConversationCodec.message(base()))
        assertFalse(minimal.containsKey("choice_selection")); assertFalse(minimal.containsKey("thinking"))
    }

    /** 版本历史回执必须与有序请求集合完全对应，并校验同快照提交水位。 */
    @Test fun versionedHistoryBindsOrderedReceiptsAndWatermarks() {
        val first = "00000000-0000-4000-8000-000000000001"
        val second = "00000000-0000-4000-8000-000000000002"
        val third = "00000000-0000-4000-8000-000000000003"
        val serverOne = "00000000-0000-4000-8000-000000000011"
        val serverTwo = "00000000-0000-4000-8000-000000000012"
        val epoch = "00000000-0000-4000-8000-000000000099"
        val source = parse("""{"session_id":"s","messages":[],"is_processing":false,"history_meta":{"version":2,"display_epoch":"$epoch","display_revision":"10","turn_receipts":[{"client_turn_id":"$first","display_state":"unknown"},{"client_turn_id":"$second","display_state":"accepted","server_turn_id":"$serverOne","message_ids":[],"commit_revision":null},{"client_turn_id":"$third","display_state":"committed","server_turn_id":"$serverTwo","message_ids":["input-3","assistant-3"],"commit_revision":"9"}]}}""")
        val history = AgentConversationCodec.history(source, listOf(first, second, third))
        assertEquals(2, history.historyMetadata?.version)
        assertEquals(epoch, history.historyMetadata?.displayEpoch)
        assertEquals("10", history.historyMetadata?.displayRevision)
        assertTrue(history.historyMetadata?.turnReceipts?.get(0) is AgentHistoryTurnReceipt.Unknown)
        assertTrue(history.historyMetadata?.turnReceipts?.get(1) is AgentHistoryTurnReceipt.Accepted)
        assertTrue(history.historyMetadata?.turnReceipts?.get(2) is AgentHistoryTurnReceipt.Committed)
        rejects { AgentConversationCodec.history(source, listOf(first, third, second)) }
        rejects { AgentConversationCodec.history(source, listOf(first, second)) }
        rejects { AgentConversationCodec.history(source) }
        rejects {
            val meta = source.jsonObject.getValue("history_meta").jsonObject
            val receipts = meta.getValue("turn_receipts").jsonArray.toMutableList()
            receipts[0] = JsonObject(receipts[0].jsonObject + ("server_turn_id" to JsonPrimitive(serverOne)))
            AgentConversationCodec.history(JsonObject(source.jsonObject + ("history_meta" to JsonObject(meta + ("turn_receipts" to JsonArray(receipts))))), listOf(first, second, third))
        }
        rejects {
            val meta = source.jsonObject.getValue("history_meta").jsonObject
            val receipts = meta.getValue("turn_receipts").jsonArray.toMutableList()
            val committed = receipts[2].jsonObject + ("commit_revision" to JsonPrimitive("11"))
            receipts[2] = JsonObject(committed)
            AgentConversationCodec.history(JsonObject(source.jsonObject + ("history_meta" to JsonObject(meta + ("turn_receipts" to JsonArray(receipts))))), listOf(first, second, third))
        }
    }

    /** SSE 准入回执必须具备规范身份；提交型流事件只能来自显式回放。 */
    @Test fun versionedTurnEventsRequireReplayForCommittedReceipt() {
        val client = "00000000-0000-4000-8000-000000000001"
        val server = "00000000-0000-4000-8000-000000000002"
        val epoch = "00000000-0000-4000-8000-000000000003"
        val accepted = parse("""{"type":"start","session_id":"s","turn":{"client_turn_id":"$client","display_state":"accepted","server_turn_id":"$server","message_ids":[],"commit_revision":null,"display_epoch":"$epoch","display_revision":"7","replayed":false}}""")
        assertEquals(client, AgentConversationCodec.validateEvent("start", accepted, versioned = true).historyTurn?.receipt?.clientTurnId)
        val committed = JsonObject(accepted + ("turn" to parse("""{"client_turn_id":"$client","display_state":"committed","server_turn_id":"$server","message_ids":["input"],"commit_revision":"7","display_epoch":"$epoch","display_revision":"7","replayed":true}""")))
        assertTrue(AgentConversationCodec.validateEvent("start", committed, versioned = true).historyTurn?.receipt is AgentHistoryTurnReceipt.Committed)
        val invalid = JsonObject(committed + ("turn" to JsonObject(committed.getValue("turn").jsonObject + ("replayed" to JsonPrimitive(false)))))
        rejects { AgentConversationCodec.validateEvent("start", invalid, versioned = true) }
    }

    /** 逐条执行 v2 的接收端黄金合同，负例必须由生产校验拒绝。 */
    @Test fun versionedSharedReceptionContracts() {
        val fixture = javaClass.classLoader!!.getResourceAsStream("contracts/agent-conversation-v2.json")!!
            .bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }
        val client = "00000000-0000-4000-8000-000000000002"
        val epoch = "00000000-0000-4000-8000-000000000001"
        var count = 0
        for (element in fixture.getValue("cases").jsonArray) {
            val row = element.jsonObject
            val schema = row.getValue("schema").jsonPrimitive.content
            val type = schema.substringAfterLast('/')
            val modern = schema.startsWith("agent-conversation-v2")
            if (type !in setOf("Capabilities", "TurnReceipt", "HistoryMeta", "SessionDetail", "Turn", "CommittedTurn",
                    "Event", "SSEFrame", "CallbackResponse", "HistoryQuery")) continue
            val value = row.getValue("instance").jsonObject
            val success = runCatching {
                when (type) {
                    "Capabilities" -> AgentConversationCodec.supportsVersion2(value)
                    "HistoryQuery" -> AgentConversationCodec.validateQuery(value["client_turn_id"]?.jsonArray.orEmpty().map { it.jsonPrimitive.content })
                    "SessionDetail", "HistoryMeta", "TurnReceipt" -> {
                        val meta = when (type) {
                            "TurnReceipt" -> buildJsonObject {
                                put("version", 2); put("display_epoch", epoch); put("display_revision", "12")
                                put("turn_receipts", JsonArray(listOf(value)))
                            }
                            "HistoryMeta" -> value
                            else -> value["history_meta"]?.jsonObject
                        }
                        val ids = meta?.get("turn_receipts")?.jsonArray.orEmpty().map { it.jsonObject.getValue("client_turn_id").jsonPrimitive.content }
                        if (type == "SessionDetail") AgentConversationCodec.history(value, if (modern) ids else null)
                        else AgentConversationCodec.validateHistoryMetadata(requireNotNull(meta), ids)
                    }
                    "Turn", "CommittedTurn" -> AgentConversationCodec.validateEvent("start", buildJsonObject {
                        put("type", "start"); put("session_id", "session-fixture"); put("turn", value)
                    }, true)
                    "Event", "SSEFrame" -> {
                        val event = value["data"]?.jsonObject ?: value
                        val kind = (event["type"] ?: value.getValue("event")).jsonPrimitive.content
                        AgentConversationCodec.validateEvent(kind, event, modern)
                    }
                    "CallbackResponse" -> AgentConversationCallbacks.decodeVersionedEnvelope(value, client, epoch, "10")
                }
            }
            assertEquals(row.getValue("id").jsonPrimitive.content + " " + success.exceptionOrNull(),
                row.getValue("valid").jsonPrimitive.boolean, success.isSuccess)
            count++
        }
        assertEquals(60, count)
    }

    /** typed 变更覆盖旧 raw 值，清空原有可空字段写 null，而非恢复旧值。 */
    @Test fun typedEditsOverridePreservedOptionalFields() {
        val message = AgentConversationCodec.message(parse("""{"id":"a","role":"assistant","createdAt":0,"steering_message_id":"old","choices":[{"id":"c","title":"old","selected_value":"old"}]}"""))
        message.steeringMessageId = "new"
        message.thinking = true
        message.choices[0].title = null
        message.choices[0].selectedValue = "new-value"
        val encoded = AgentConversationCodec.encodeMessage(message)
        assertEquals(JsonPrimitive("new"), encoded["steering_message_id"])
        assertEquals(JsonPrimitive(true), encoded["thinking"])
        val card = encoded.getValue("choices").jsonArray[0].jsonObject
        assertEquals(JsonNull, card["title"]); assertEquals(JsonPrimitive("new-value"), card["selected_value"])
    }

    /** 手工构造的可选字典不能注入未知字段，也不能绕过字段类型合同。 */
    @Test fun optionalFieldMapsCannotSmuggleUnknownWireData() {
        rejects { AgentConversationCodec.encodeMessage(AgentConversationMessage("a", optionalFields = parse("""{"secret":"x"}"""))) }
        rejects { AgentConversationCodec.encodeChoice(AgentConversationChoice("c", optionalFields = parse("""{"unexpected":null}"""))) }
        rejects { AgentConversationCodec.encodeSelection(AgentConversationSelection("c", optionalFields = parse("""{"buttons":null}"""))) }
    }

    /** 旧历史缺少片段可重建，明确空数组表示移除全部片段。 */
    @Test fun absentAndExplicitEmptySegmentsStayDifferent() {
        val source = parse("""{"id":"a","role":"assistant","createdAt":1,"content":"后文","tools":[{"tool_id":"t","text":"先工具"}]}""")
        val absent = AgentConversationCodec.message(source)
        assertEquals(listOf("tool", "text"), absent.segments.map { it.type })
        val empty = AgentConversationCodec.message(JsonObject(source + ("segments" to JsonArray(emptyList()))))
        assertTrue(empty.segments.isEmpty())
        listOf(JsonNull, JsonPrimitive("legacy"), JsonPrimitive(false), JsonObject(emptyMap())).forEach { bad ->
            rejects { AgentConversationCodec.message(JsonObject(source + ("segments" to bad))) }
        }
    }

    /** 替换只修改六字段，保留 UI 身份、时间、thinking 和选择来源。 */
    @Test fun replacementClearsAllSixFieldsWithoutLosingIdentity() {
        val current = populated()
        current.uiId = "stable-ui"
        current.thinking = true
        val replaced = AgentConversationCodec.replacement(parse("""{"id":"a","role":"user","createdAt":999,"content":"","status":"error","tools":[],"segments":[],"attachments":[],"choices":[]}"""), current)
        assertEquals("stable-ui", replaced.uiId); assertEquals("a", replaced.id)
        assertEquals("assistant", replaced.role); assertEquals(10.25, replaced.createdAt, 0.0)
        assertEquals("", replaced.content); assertEquals("error", replaced.status)
        assertTrue(replaced.tools.isEmpty()); assertTrue(replaced.segments.isEmpty())
        assertTrue(replaced.attachments.isEmpty()); assertTrue(replaced.choices.isEmpty())
        assertEquals(true, replaced.thinking); assertEquals("s", replaced.steeringMessageId)
        assertEquals("c", replaced.choiceSelection?.choiceId)
        assertEquals("旧内容", current.content); assertFalse(current.tools.isEmpty())
    }

    /** 坏嵌套字段不得留下半次替换，旧消息与子集合保持不变。 */
    @Test fun replacementRejectsAtomicallyAndRetainsExistingMessage() {
        val current = populated()
        val before = AgentConversationCodec.encodeMessage(current)
        val target = parse("""{"id":"a","content":"不得替换","status":"done","tools":[],"attachments":[],"choices":[{"id":"c","buttons":[{"label":"坏按钮","callback_data":42}]}]}""")
        rejects { AgentConversationCodec.replacement(target, current) }
        assertEquals(before, AgentConversationCodec.encodeMessage(current))
        assertEquals("旧内容", current.content)
        listOf("content", "status", "tools", "attachments", "choices").forEach { key ->
            rejects { AgentConversationCodec.replacement(JsonObject(target - key), current) }
        }
    }

    /** 旧替换快照的非数组片段按明确兼容路径重建，数组中的坏片段仍拒绝。 */
    @Test fun legacyReplacementSegmentsAreExplicitAndStrict() {
        val target = parse("""{"id":"a","content":"后文","status":"done","tools":[{"id":"t","message":"工具"}],"attachments":[],"choices":[],"segments":null}""")
        val replaced = AgentConversationCodec.replacement(target, populated())
        assertEquals(listOf("tool", "text"), replaced.segments.map { it.type })
        rejects { AgentConversationCodec.replacement(JsonObject(target + ("segments" to JsonArray(listOf(parse("""{"type":"tool","toolIndex":-1}"""))))), populated()) }
    }

    /** 深拷贝保留本地渲染标记但不把它及 UI 身份写到 wire，子集合不共享。 */
    @Test fun cloningKeepsLocalFlagsAndIndependentCollections() {
        val current = populated()
        current.uiId = "local-only"
        current.localTurnId = "local-turn"
        current.tools[0].structured = true
        val copy = AgentConversationCodec.cloneMessage(current)
        assertEquals("local-only", copy.uiId); assertEquals("local-turn", copy.localTurnId)
        assertTrue(copy.tools[0].structured)
        copy.tools[0].message = "新工具"; copy.choices[0].buttons.clear()
        assertEquals("工具", current.tools[0].message); assertEquals(1, current.choices[0].buttons.size)
        val wire = AgentConversationCodec.encodeMessage(current)
        assertFalse(wire.containsKey("localTurnId")); assertFalse(wire.containsKey("uiId")); assertFalse(wire.getValue("tools").jsonArray[0].jsonObject.containsKey("structured"))
    }

    /** 历史缺少 busy、额外字段、错误元数据或嵌套坏消息都应失败。 */
    @Test fun historyMetadataIsStrictAndPreservesNulls() {
        val history = AgentConversationCodec.history(parse("""{"session_id":"s","messages":[],"is_processing":true,"id":null,"title":null,"message_count":0,"created_at":"now"}"""))
        assertTrue(history.isProcessing); assertEquals(JsonNull, history.metadata["title"])
        assertFalse(history.metadata.containsKey("preview")); assertEquals(JsonPrimitive(0), history.metadata["message_count"])
        listOf("""{"session_id":"s","messages":[]}""", """{"session_id":"s","messages":[],"is_processing":"true"}""",
            """{"session_id":"s","messages":[],"is_processing":false,"token":"x"}""",
            """{"session_id":"s","messages":[],"is_processing":false,"message_count":0.5}""",
            """{"session_id":"s","messages":[{"id":"a","role":"assistant","createdAt":"1"}],"is_processing":false}""")
            .forEach { rejects { AgentConversationCodec.history(parse(it)) } }
    }

    /** 所有已知标量必须类型准确，不能接受数字字符串、布尔数字或伪数组。 */
    @Test fun knownPrimitiveAndNestedTypesAreStrict() {
        val invalidFields = mapOf("id" to JsonPrimitive(1), "role" to JsonPrimitive("developer"),
            "createdAt" to JsonPrimitive("1"), "thinking" to JsonPrimitive(1), "content" to JsonNull,
            "tools" to JsonObject(emptyMap()), "attachments" to JsonPrimitive(false), "choices" to JsonNull,
            "thinking_started_at" to JsonPrimitive("2"), "steering_message_id" to JsonPrimitive(""))
        invalidFields.forEach { (key, value) -> rejects(key) { AgentConversationCodec.message(JsonObject(base() + (key to value))) } }
        listOf("""{"type":"tool","toolIndex":0.5}""", """{"type":"text","content":"x","toolIndex":0}""",
            """{"type":"text","content":null}""", """{"type":"text","content":"x","extra":1}""")
            .forEach { bad -> rejects { AgentConversationCodec.message(JsonObject(base() + ("segments" to JsonArray(listOf(parse(bad)))))) } }
        listOf(JsonNull, JsonArray(emptyList()), JsonPrimitive("{}"), JsonPrimitive(1), JsonPrimitive(false)).forEach {
            rejects { AgentConversationCodec.objectValue(it) }
        }
    }

    /** 事件先完整校验全部字段及嵌套对象，未知类型可被安全忽略。 */
    @Test fun knownEventFieldsAndNestedObjectsAreValidatedBeforeApplication() {
        listOf("""{"type":"delta","content":12}""", """{"type":"tool","tool_name":false}""",
            """{"type":"tool","status":"cancelled"}""", """{"type":"thinking","status":"done","elapsed_ms":-1}""",
            """{"type":"start","session_id":""}""", """{"type":"done","extra":1}""",
            """{"type":"attachment","attachment":{"kind":"file","url":"/f","size":1.5}}""",
            """{"type":"choice","choice":{"id":"c","buttons":[{"label":"x","callback_data":""}]}}""",
            """{"type":"error","message":null}""", """{"type":"interaction-protected","content":false}""")
            .forEach { bad -> val row = parse(bad); rejects { AgentConversationCodec.validateEvent(row.getValue("type").jsonPrimitive.content, row) } }
        rejects { AgentConversationCodec.validateEvent("done", parse("""{"type":"delta","content":"x"}""")) }
        assertEquals("future", AgentConversationCodec.validateEvent("future", parse("""{"arbitrary":[1,2]}""")).type)
    }

    /** 集合编码使用同一生产 codec，空集合及多条消息不损失行顺序。 */
    @Test fun messageCollectionEncodingUsesCanonicalOrder() {
        assertEquals(JsonArray(emptyList()), AgentConversationCodec.encodeMessages(emptyList()))
        val messages = listOf(AgentConversationMessage("first"), AgentConversationMessage("second"))
        assertEquals(listOf("first", "second"), AgentConversationCodec.encodeMessages(messages).map { it.jsonObject.getValue("id").jsonPrimitive.content })
    }

    /** 创建最小规范消息对象供字段失败测试复用。 */
    private fun base(): JsonObject = parse("""{"id":"a","role":"assistant","createdAt":1.25}""")

    /** 创建带全部可替换集合和独立交互元数据的旧消息。 */
    private fun populated(): AgentConversationMessage = AgentConversationCodec.message(parse("""{"id":"a","role":"assistant","createdAt":10.25,"content":"旧内容","tools":[{"id":"t","message":"工具"}],"attachments":[{"kind":"file","url":"/f"}],"choices":[{"id":"c","buttons":[{"label":"继续","callback_data":"cb"}]}],"choice_selection":{"choice_id":"c"},"steering_message_id":"s"}"""))

    /** 只解析合成 JSON，禁止此回归读取真实账号或服务资料。 */
    private fun parse(value: String): JsonObject = Json.parseToJsonElement(value).jsonObject

    /** 断言生产边界明确拒绝，不把任意异常当作合法失败。 */
    private fun rejects(label: String = "边界", operation: () -> Any?) {
        try { operation(); fail("$label 应拒绝") } catch (expected: IllegalArgumentException) {
            assertTrue(expected.message?.startsWith("Agent 会话合同：") == true)
        }
    }
}
