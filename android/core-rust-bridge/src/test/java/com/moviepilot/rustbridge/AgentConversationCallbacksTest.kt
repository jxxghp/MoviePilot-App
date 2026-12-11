package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.*
import org.junit.Test

/** 生产回调事务的纯 JVM 边界回归，不用另一套回调归约替代真实实现。 */
class AgentConversationCallbacksTest {
    /** 完整现代回执只领取一次，真实业务值与 callback 编码必须分别保留。 */
    @Test fun modernReceiptClaimsOnlyOneFollowUpWithCompleteSelection() {
        val (adapter, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        val result = callbacks.applyEnvelope(response(), transaction)
        assertEquals("followUp", result.kind)
        assertEquals(transaction.id, result.effectId)
        val payload = result.payload!!
        assertEquals(JsonPrimitive(false), payload["echo_user"])
        assertEquals(JsonPrimitive("execute accepted"), payload["text"])
        assertEquals(JsonPrimitive("visible receipt"), payload["display_text"])
        assertEquals(JsonPrimitive("session"), payload["session_id"])
        assertEquals(JsonPrimitive("assistant-wire"), payload["original_message_id"])
        val selection = payload["choice_selection"] as JsonObject
        assertEquals(JsonPrimitive("actual-business-value"), selection["selected_value"])
        assertEquals(1, (selection["button_rows"] as JsonArray).size)
        val choice = adapter.messages.single().choices.single()
        assertEquals("selected", choice.status)
        assertEquals("actual-business-value", choice.selectedValue)
        assertEquals("receipt description", choice.selectedDescription)
        assertEquals("updated title", choice.title)
        assertFalse(callbacks.isPending("choice"))
        assertNull(callbacks.requestPayload(transaction))
        assertEquals("rejected", callbacks.applyEnvelope(response(), transaction).kind)
        assertNull(callbacks.begin("choice", "assistant-ui", "choice:encoded:0"))
    }

    /** 在途、已领取和伪造同值事务均不能双发，旧取消不能释放新的请求。 */
    @Test fun duplicateClickCopiedTransactionAndOldCancellationCannotClaimOrCancel() {
        val (_, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        assertNull(callbacks.begin("choice", "assistant-ui", "choice:encoded:0"))
        assertEquals("rejected", callbacks.applyEnvelope(response(), transaction.copy()).kind)
        callbacks.cancel(transaction.copy())
        assertTrue(callbacks.isPending("choice"))
        callbacks.cancel(transaction)
        val retry = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        callbacks.cancel(transaction)
        assertTrue(callbacks.isPending("choice"))
        assertNotEquals(transaction.id, retry.id)
        assertEquals("followUp", callbacks.applyEnvelope(response(), retry).kind)
    }

    /** 完整 already_selected 回执更新反馈但没有 text 续流，不依赖空指令判断。 */
    @Test fun alreadySelectedProducesFeedbackWithoutContinuation() {
        val (adapter, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        val result = callbacks.applyEnvelope(response(data = data().changed("already_selected" to JsonPrimitive(true),
            "message" to JsonPrimitive(""))), transaction)
        assertEquals("feedbackOnly", result.kind)
        assertNull(result.payload)
        assertNull(result.effectId)
        assertEquals("selected", adapter.messages.single().choices.single().status)
        assertEquals("rejected", callbacks.applyEnvelope(response(), transaction).kind)
    }

    /** HTTP 200 中的业务拒绝不修改卡片，释放原事务后用户可明确重试。 */
    @Test fun businessFailureDoesNotSelectAndAllowsExplicitRetry() {
        val (adapter, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        val before = snapshot(adapter)
        val outcome = callbacks.applyEnvelope(json("""{"success":false,"message":"合成拒绝","data":null}"""), transaction)
        assertEquals("businessFailure", outcome.kind)
        assertEquals("合成拒绝", outcome.message)
        assertNull(outcome.payload)
        assertEquals(before, snapshot(adapter))
        assertFalse(callbacks.isPending("choice"))
        val retry = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        assertEquals("followUp", callbacks.applyEnvelope(response(), retry).kind)
    }

    /** 明确取消未领取请求后可重试，迟到原回执不再具有提交权限。 */
    @Test fun cancellationReleasesUnclaimedEffectAndRejectsLateResponse() {
        val (adapter, callbacks) = fixture()
        val old = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        callbacks.cancel(old)
        val retry = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        val before = snapshot(adapter)
        assertEquals("rejected", callbacks.applyEnvelope(response(), old).kind)
        assertEquals(before, snapshot(adapter))
        assertTrue(callbacks.isPending("choice"))
        assertEquals("followUp", callbacks.applyEnvelope(response(), retry).kind)
    }

    /** 认证或停止撤销代次后，旧事务既不能请求也不能消费，不能把数据写入新会话。 */
    @Test fun changedGenerationAndSessionRejectLateTransactions() {
        for (changeSession in listOf(false, true)) {
            val (adapter, callbacks) = fixture()
            val old = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
            if (changeSession) adapter.invalidate("other-session") else adapter.cancelRequests()
            val before = snapshot(adapter)
            assertNull(callbacks.requestPayload(old))
            assertFalse(callbacks.isPending("choice"))
            assertEquals("rejected", callbacks.applyEnvelope(response(), old).kind)
            assertEquals(before, snapshot(adapter))
        }
    }

    /** 平铺和二维行按钮都可提交，但不存在的卡片、按钮、界面身份或已选卡片不能提交。 */
    @Test fun onlyRealPendingButtonCanBegin() {
        val (adapter, callbacks) = fixture()
        assertNull(callbacks.begin("", "assistant-ui", "choice:encoded:0"))
        assertNull(callbacks.begin("choice", "assistant-ui", ""))
        assertNull(callbacks.begin("missing", "assistant-ui", "choice:encoded:0"))
        assertNull(callbacks.begin("choice", "assistant-wire", "choice:encoded:0"))
        assertNull(callbacks.begin("choice", "assistant-ui", "unrelated"))
        val choice = adapter.messages.single().choices.single()
        choice.buttons.clear()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        callbacks.cancel(transaction)
        choice.status = "selected"
        assertNull(callbacks.begin("choice", "assistant-ui", "choice:encoded:0"))
    }

    /** 传统回执可缺少现代选择快照；发起来源的字符串、整数和 null 在请求与续发中保持原型。 */
    @Test fun traditionalReceiptsPreserveRequestOriginTypesAndExplicitNull() {
        for (origin in listOf(JsonPrimitive("legacy-id"), JsonPrimitive(42), JsonNull)) {
            val (adapter, callbacks) = fixture()
            val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0", origin, origin)!!
            assertEquals(origin, callbacks.requestPayload(transaction)!!["original_message_id"])
            assertEquals(origin, callbacks.requestPayload(transaction)!!["original_chat_id"])
            val result = callbacks.applyEnvelope(response(data = traditional()), transaction)
            assertEquals(origin, result.payload!!["original_message_id"])
            assertEquals(origin, result.payload!!["original_chat_id"])
            assertEquals("selected", adapter.messages.single().choices.single().status)
        }
    }

    /** 服务端返回的明确来源覆盖发起默认值，包括显式 null，不能通过空合并丢掉它。 */
    @Test fun receiptOriginsOverrideFallbackWithoutStringification() {
        for (origin in listOf(JsonPrimitive("server-id"), JsonPrimitive(7), JsonNull)) {
            val (_, callbacks) = fixture()
            val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0",
                JsonPrimitive("old-id"), JsonPrimitive("old-chat"))!!
            val result = callbacks.applyEnvelope(response(data = traditional().changed(
                "original_message_id" to origin, "original_chat_id" to origin)), transaction)
            assertEquals(origin, result.payload!!["original_message_id"])
            assertEquals(origin, result.payload!!["original_chat_id"])
        }
    }

    /** 没有传统 chat 来源时不虚构 null 字段，原消息默认使用 wire 身份而非 uiId。 */
    @Test fun omittedChatOriginRemainsOmittedAndWireIdIsFallback() {
        val (_, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        assertFalse(callbacks.requestPayload(transaction)!!.containsKey("original_chat_id"))
        val outcome = callbacks.applyEnvelope(response(data = traditional()), transaction)
        assertEquals(JsonPrimitive("assistant-wire"), outcome.payload!!["original_message_id"])
        assertFalse(outcome.payload!!.containsKey("original_chat_id"))
        assertFalse(outcome.payload!!.containsKey("choice_selection"))
    }

    /** 回调来源只接受字符串、数学整数或 null，布尔、分数和容器都必须在登记前拒绝。 */
    @Test fun rejectsInvalidOriginTypesBeforeTransactionRegistration() {
        for (origin in listOf(json("true"), json("false"), json("1.5"), json("[]"), json("{}"))) {
            val (_, callbacks) = fixture()
            assertThrows(IllegalArgumentException::class.java) {
                callbacks.begin("choice", "assistant-ui", "choice:encoded:0", origin)
            }
            assertFalse(callbacks.isPending("choice"))
            assertThrows(IllegalArgumentException::class.java) {
                AgentConversationCallbacks.decodeData(traditional().changed("original_chat_id" to origin))
            }
        }
    }

    /** 原始 JSON 中的整数值指数或小数写法均保留数字，不先截断或转字符串。 */
    @Test fun integralJsonNumberFormsRetainTheirOriginalRepresentation() {
        for (origin in listOf(json("42.0"), json("4.2e1"), json("123456789012345678901234567890"))) {
            val (_, callbacks) = fixture()
            val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0", origin)!!
            assertEquals(origin, callbacks.requestPayload(transaction)!!["original_message_id"])
            assertEquals(origin, callbacks.applyEnvelope(response(data = traditional()), transaction)
                .payload!!["original_message_id"])
        }
    }

    /** 明确 null 可清空旧可空字段，并在重新编码时保留 presence；省略字段才保留旧值。 */
    @Test fun explicitNullClearsOldFieldsWhileAbsentFieldsRetainThem() {
        val (adapter, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        val selection = (data()["choice_selection"] as JsonObject).changed(
            "title" to JsonNull, "selected_description" to JsonNull)
        val feedback = (data()["feedback"] as JsonObject).changed(
            "title" to JsonNull, "selected_description" to JsonNull)
        callbacks.applyEnvelope(response(data = data().changed("choice_selection" to selection,
            "feedback" to feedback)), transaction)
        val updated = adapter.messages.single().choices.single()
        assertNull(updated.title)
        assertNull(updated.selectedDescription)
        val encoded = AgentConversationCodec.encodeChoice(updated)
        assertEquals(JsonNull, encoded["title"])
        assertEquals(JsonNull, encoded["selected_description"])
        val (other, otherCallbacks) = fixture()
        val pending = otherCallbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        otherCallbacks.applyEnvelope(response(data = traditional()), pending)
        assertEquals("old title", other.messages.single().choices.single().title)
        assertEquals("old description", other.messages.single().choices.single().selectedDescription)
    }

    /** 反馈明确空按钮行、按钮和 prompt 时真实替换旧值，不用非空回退恢复旧内容。 */
    @Test fun emptyReceiptCollectionsAndPromptReplaceOldValues() {
        val (adapter, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        val empty = mapOf("buttons" to JsonArray(emptyList()), "button_rows" to JsonArray(emptyList()),
            "prompt" to JsonPrimitive(""))
        val changed = data().changed("choice_selection" to (data()["choice_selection"] as JsonObject).changed(*empty.toList().toTypedArray()),
            "feedback" to (data()["feedback"] as JsonObject).changed(*empty.toList().toTypedArray()))
        callbacks.applyEnvelope(response(data = changed), transaction)
        val selected = adapter.messages.single().choices.single()
        assertTrue(selected.buttons.isEmpty())
        assertTrue(selected.buttonRows.isEmpty())
        assertEquals("", selected.prompt)
    }

    /** 回执缺少必填字段、信封或包含错类型时不修改状态，也不吞掉尚未取消的事务。 */
    @Test fun malformedEnvelopeAndNestedDataAreAtomicAndRemainPending() {
        val malformed = listOf(
            JsonNull, json("[]"), json("true"), json("""{"success":true,"message":""}"""),
            json("""{"success":"true","message":"","data":null}"""),
            json("""{"success":false,"message":"","data":{}}"""),
            response().changed("unknown" to JsonPrimitive(1)),
            response().without("message"),
            response(data = data().without("already_selected")),
            response(data = data().changed("already_selected" to JsonPrimitive("true"))),
            response(data = data().changed("traditional" to JsonPrimitive(1))),
            response(data = data().changed("session_id" to JsonPrimitive(42))),
            response(data = data().changed("choice_selection" to JsonArray(emptyList()))),
            response(data = data().changed("feedback" to (data()["feedback"] as JsonObject).changed(
                "buttons" to json("""[{"label":"new","callback_data":false}]""")))),
            response(data = data().changed("feedback" to (data()["feedback"] as JsonObject).changed(
                "selected_value" to JsonNull))),
        )
        for (raw in malformed) {
            val (adapter, callbacks) = fixture()
            val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
            val before = snapshot(adapter)
            assertThrows(raw.toString(), IllegalArgumentException::class.java) {
                callbacks.applyEnvelope(raw, transaction)
            }
            assertEquals(raw.toString(), before, snapshot(adapter))
            assertTrue(callbacks.isPending("choice"))
        }
    }

    /** 结构合法但归属、卡片或双份反馈冲突的回执仍必须拒绝，不能先选中再报错。 */
    @Test fun semanticallyInvalidReceiptNeverPartiallyMutatesChoice() {
        val badData = listOf(
            data().changed("session_id" to JsonPrimitive("other")),
            data().without("session_id"), data().changed("feedback" to JsonNull),
            data().changed("choice_selection" to JsonNull),
            data().changed("message" to JsonPrimitive(" \n\t")),
            data().changed("feedback" to (data()["feedback"] as JsonObject).changed("request_id" to JsonPrimitive("other-choice"))),
            data().changed("choice_selection" to (data()["choice_selection"] as JsonObject).changed("choice_id" to JsonPrimitive("other-choice"))),
            data().changed("feedback" to (data()["feedback"] as JsonObject).changed("selected_value" to JsonPrimitive("conflicting"))),
            data().changed("feedback" to (data()["feedback"] as JsonObject).changed("selected_description" to JsonNull)),
        )
        for (raw in badData) {
            val (adapter, callbacks) = fixture()
            val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
            val before = snapshot(adapter)
            assertThrows(raw.toString(), IllegalArgumentException::class.java) {
                callbacks.applyEnvelope(response(data = raw), transaction)
            }
            assertEquals(before, snapshot(adapter))
            assertTrue(callbacks.isPending("choice"))
        }
    }

    /** 等待 HTTP 回执期间消息、卡片或按钮被移除后不能提交到失效目标。 */
    @Test fun changedCardProvenanceIsCheckedAgainBeforeClaim() {
        for (change in 0..2) {
            val (adapter, callbacks) = fixture()
            val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
            when (change) {
                0 -> adapter.messages.clear()
                1 -> adapter.messages.single().choices.clear()
                2 -> adapter.messages.single().choices.single().apply { buttons.clear(); buttonRows.clear() }
            }
            val before = snapshot(adapter)
            assertThrows(IllegalArgumentException::class.java) { callbacks.applyEnvelope(response(), transaction) }
            assertEquals(before, snapshot(adapter))
        }
    }

    /** 真实回执在途期间同一合法卡片已显示选中时，仍可按服务器幂等回执只完成反馈。 */
    @Test fun alreadySelectedReceiptCanCompleteAnInFlightSelectedCard() {
        val (adapter, callbacks) = fixture()
        val transaction = callbacks.begin("choice", "assistant-ui", "choice:encoded:0")!!
        adapter.messages.single().choices.single().status = "selected"
        val result = callbacks.applyEnvelope(response(data = data().changed(
            "already_selected" to JsonPrimitive(true))), transaction)
        assertEquals("feedbackOnly", result.kind)
        assertNull(result.payload)
        assertFalse(callbacks.isPending("choice"))
    }

    /** 共享回调信封与数据正反例直接进入生产解码，不用复制 JSON 夹具维护另一套期望。 */
    @Test fun sharedCallbackGoldenCasesUseProductionDecoders() {
        val cases = goldenCases().filter {
            (it["schema"] as JsonPrimitive).content.substringAfter("#/\$defs/") in
                setOf("CallbackResponse", "CallbackData")
        }
        assertEquals(setOf("agent-callback-first", "agent-callback-repeated", "agent-callback-business-failure",
            "agent-callback-conflicting", "agent-response-model-callback", "agent-callback-invalid-already-type",
            "agent-callback-missing-envelope-message"), cases.map { (it["id"] as JsonPrimitive).content }.toSet())
        assertEquals(7, cases.size)
        for (case in cases) {
            val schema = (case["schema"] as JsonPrimitive).content.substringAfter("#/\$defs/")
            val valid = case["valid"] == JsonPrimitive(true)
            val result = runCatching {
                if (schema == "CallbackResponse") AgentConversationCallbacks.decodeEnvelope(case["instance"]!!)
                else AgentConversationCallbacks.decodeData(case["instance"]!!)
            }
            assertEquals((case["id"] as JsonPrimitive).content, valid, result.isSuccess)
        }
    }

    /** 共享请求正例由生产事务实际生成，数字传统来源不能被转换成展示字符串。 */
    @Test fun sharedCallbackRequestGoldenUsesProductionPayload() {
        val cases = goldenCases()
        val requests = cases.filter { (it["schema"] as JsonPrimitive).content.endsWith("#/\$defs/CallbackRequest") }
        assertEquals(listOf("agent-callback-request"), requests.map { (it["id"] as JsonPrimitive).content })
        val request = requests.single()["instance"] as JsonObject
        val response = cases.single { it["id"] == JsonPrimitive("agent-callback-first") }["instance"] as JsonObject
        val selection = ((response["data"] as JsonObject)["choice_selection"] as JsonObject).toMutableMap()
        val choiceId = selection.remove("choice_id")!!
        selection["id"] = choiceId
        val choice = AgentConversationCodec.choice(JsonObject(selection))
        val message = AgentConversationMessage("wire", uiId = "ui", choices = mutableListOf(choice))
        val adapter = AgentConversationAdapter("scope", (request["session_id"] as JsonPrimitive).content, listOf(message))
        val callbacks = AgentConversationCallbacks(adapter)
        val transaction = callbacks.begin((choiceId as JsonPrimitive).content, "ui",
            (request["callback_data"] as JsonPrimitive).content,
            request["original_message_id"], request["original_chat_id"])!!
        assertEquals(request, callbacks.requestPayload(transaction))
    }

    /** 构造单一规范消息，wire 与界面身份不同以检验真实来源，而非示例 UI 投影。 */
    private fun fixture(): Pair<AgentConversationAdapter, AgentConversationCallbacks> {
        val message = AgentConversationCodec.message(json("""{
            "id":"assistant-wire","role":"assistant","createdAt":1.5,"content":"old content","status":"done",
            "choices":[{"id":"choice","title":"old title","prompt":"old prompt","status":"pending",
            "selected_description":"old description","buttons":[{"label":"accept","callback_data":"choice:encoded:0"}],
            "button_rows":[[{"label":"accept","callback_data":"choice:encoded:0","description":"button description"}]]}]
        }"""))
        message.uiId = "assistant-ui"
        val adapter = AgentConversationAdapter("scope", "session", listOf(message))
        return adapter to AgentConversationCallbacks(adapter)
    }

    /** 返回有明确业务值、显示文本和按钮行的现代完整回执数据。 */
    private fun data(): JsonObject = json("""{
        "message":"execute accepted","already_selected":false,"display_message":"visible receipt",
        "traditional":false,"session_id":"session",
        "choice_selection":{"choice_id":"choice","title":"updated title","prompt":"new prompt",
        "selected_label":"accept","selected_value":"actual-business-value","selected_description":"receipt description",
        "buttons":[{"label":"accept","callback_data":"choice:encoded:0"}],
        "button_rows":[[{"label":"accept","callback_data":"choice:encoded:0","description":"button description"}]]},
        "feedback":{"request_id":"choice","title":"updated title","prompt":"new prompt",
        "selected_label":"accept","selected_value":"actual-business-value","selected_description":"receipt description",
        "buttons":[{"label":"accept","callback_data":"choice:encoded:0"}],
        "button_rows":[[{"label":"accept","callback_data":"choice:encoded:0","description":"button description"}]]}
    }""") as JsonObject

    /** 传统回调没有现代反馈时仍保留原来源，由事务严格绑定可执行按钮。 */
    private fun traditional(): JsonObject = json("""{
        "message":"legacy execute","already_selected":false,"display_message":"legacy display","traditional":true
    }""") as JsonObject

    /** 以真实信封包装数据，避免测试跳过业务 success 判断。 */
    private fun response(data: JsonObject = data()): JsonObject = JsonObject(mapOf(
        "success" to JsonPrimitive(true), "message" to JsonPrimitive(""), "data" to data,
    ))

    /** 捕获规范消息 wire 内容，用于证明畸形或迟到回执没有部分修改。 */
    private fun snapshot(adapter: AgentConversationAdapter): JsonArray = AgentConversationCodec.encodeMessages(adapter.messages)

    /** 从共享同步资源读取唯一黄金夹具，新增或删除回调样本需要显式调整覆盖集合。 */
    private fun goldenCases(): List<JsonObject> = javaClass.classLoader!!
        .getResourceAsStream("contracts/agent-conversation.json")!!.use {
            val root = json(it.bufferedReader().readText()) as JsonObject
            (root["cases"] as JsonArray).map { row -> row as JsonObject }
        }

    /** 只解析本测试合成 JSON，不访问网络、设备或真实凭据。 */
    private fun json(value: String): JsonElement = Json.parseToJsonElement(value)

    /** 构造不同边界输入时保持未涉及的回执字段完整。 */
    private fun JsonObject.changed(vararg fields: Pair<String, JsonElement>): JsonObject =
        JsonObject(toMutableMap().apply { putAll(fields) })

    /** 明确删除合同字段以验证必填与缺省语义。 */
    private fun JsonObject.without(key: String): JsonObject = JsonObject(filterKeys { it != key })
}
