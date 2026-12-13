package com.moviepilot.rustbridge

import java.math.BigDecimal
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 单次选择提交的不可变归属；来源身份保持 JSON 字符串、整数或显式 null。 */
data class AgentConversationCallbackTransaction(
    val id: String,
    val choiceId: String,
    val messageUiId: String,
    val callbackData: String,
    val scopeId: String,
    val sessionId: String,
    val generation: Long,
    val originalMessageId: JsonElement?,
    val originalChatId: JsonElement?,
    val recovery: AgentChoiceDelivery? = null,
)

/** 仅在本次认证内保留首次选择和不可变的续流参数，客户端轮次在发送前登记。 */
class AgentChoiceDelivery internal constructor(
    internal val original: AgentConversationCallbackTransaction,
    internal val messageId: String,
    internal val epoch: String?,
    internal val selectionId: String?,
    internal val payload: JsonObject,
    internal val traditional: Boolean,
) {
    internal var turnId: String? = null
}

/** 卡片允许的恢复操作由控制器决定，界面不得直接重发按钮命令。 */
enum class AgentChoiceRecovery { RECHECK, READ_ONLY }

/** 已校验回调数据；Kotlin null 表示省略，JsonNull 来源身份仍表示明确空值。 */
data class AgentConversationCallbackData(
    val message: String,
    val alreadySelected: Boolean,
    val displayMessage: String,
    val traditional: Boolean,
    val sessionId: String? = null,
    val originalMessageId: JsonElement? = null,
    val originalChatId: JsonElement? = null,
    val choiceSelection: AgentConversationSelection? = null,
    val feedback: JsonObject? = null,
)

/** HTTP 成功不能代替业务成功；成功数据经过完整回调合同校验。 */
data class AgentConversationCallbackReceipt(
    val success: Boolean,
    val message: String,
    val data: AgentConversationCallbackData? = null,
    val confirmedSelectionId: String? = null,
)

/** 只有首次领取返回 followUp 与唯一效果；拒收、业务失败和反馈不产生续发。 */
data class AgentConversationCallbackOutcome(
    val kind: String,
    val effectId: String? = null,
    val payload: JsonObject? = null,
    val message: String? = null,
    val confirmedSelectionId: String? = null,
    val delivery: AgentChoiceDelivery? = null,
)

/**
 * 绑定唯一规范状态的选择事务，所有调用须与 adapter 在同一个串行 owner 执行。
 * 明确网络失败可取消未领取事务后由用户重试；已领取效果不因网络丢失自动重放。
 */
class AgentConversationCallbacks(private val adapter: AgentConversationAdapter) {
    private val transactions = mutableMapOf<String, AgentConversationCallbackTransaction>()
    private val consumed = mutableSetOf<String>()
    private var nextId = 0L
    private var generation = adapter.generation
    private var scopeId = adapter.scopeId
    private var sessionId = adapter.sessionId

    /** 仅真实消息上的实际按钮可提交；双击、已选卡片及已消费选择不会重复登记。 */
    fun begin(
        choiceId: String,
        messageUiId: String,
        callbackData: String,
        originalMessageId: JsonElement? = null,
        originalChatId: JsonElement? = null,
    ): AgentConversationCallbackTransaction? {
        synchronize()
        if (choiceId.isEmpty() || callbackData.isEmpty() || transactions.containsKey(choiceId) ||
            consumed.contains(choiceId)
        ) return null
        val message = adapter.messages.find { it.uiId == messageUiId } ?: return null
        val choice = message.choices.find { it.id == choiceId } ?: return null
        if (choice.status == "selected" || !hasButton(choice, callbackData)) return null
        validateOrigin(originalMessageId)
        validateOrigin(originalChatId)
        val transaction = AgentConversationCallbackTransaction(
            id = "callback_${nextId++}", choiceId = choiceId, messageUiId = messageUiId,
            callbackData = callbackData, scopeId = scopeId, sessionId = sessionId,
            generation = generation, originalMessageId = originalMessageId ?: JsonPrimitive(message.id),
            originalChatId = originalChatId,
        )
        transactions[choiceId] = transaction
        return transaction
    }

    /** 校验原消息、按钮和账号归属，不能在替换后的其他卡片上继续。 */
    internal fun matches(delivery: AgentChoiceDelivery, messageUiId: String): Boolean {
        val original = delivery.original
        if (original.sessionId != adapter.sessionId || original.scopeId != adapter.scopeId ||
            delivery.epoch != adapter.historyEpoch) return false
        val row = adapter.messages.singleOrNull { it.id == delivery.messageId && it.uiId == messageUiId && it.role == "assistant" }
        val card = row?.choices?.singleOrNull { it.id == original.choiceId } ?: return false
        val hasOriginal = hasButton(card, original.callbackData)
        if (delivery.traditional) return hasOriginal
        val selection = delivery.payload["choice_selection"] as? JsonObject ?: return false
        val value = card.selectedValue
        val label = card.selectedLabel
        if (value != null && JsonPrimitive(value) != selection["selected_value"] ||
            label != null && JsonPrimitive(label) != selection["selected_label"]) return false
        // 服务端可移除全部按钮。此时必须由已选状态、选值和文字共同确认原选择。
        return hasOriginal || (card.buttons.isEmpty() && card.buttonRows.all { it.isEmpty() } &&
            card.status == "selected" && !value.isNullOrEmpty() && !label.isNullOrEmpty())
    }

    /** 仅允许复查首次现代选择，普通点击仍受消费标记约束。 */
    internal fun beginRecovery(delivery: AgentChoiceDelivery, messageUiId: String): AgentConversationCallbackTransaction? {
        synchronize()
        val original = delivery.original
        if (delivery.traditional || original.choiceId in transactions || !matches(delivery, messageUiId)) return null
        val transaction = original.copy(id = "callback_${nextId++}", messageUiId = messageUiId,
            generation = generation, recovery = delivery)
        transactions[original.choiceId] = transaction
        return transaction
    }

    /** 只释放原事务对象，旧取消或同值副本不能取消更新的提交。 */
    fun cancel(transaction: AgentConversationCallbackTransaction) {
        synchronize()
        if (transactions[transaction.choiceId] === transaction) transactions.remove(transaction.choiceId)
    }

    /** 回调请求保留来源类型和显式 null，过期事务不会产生可发送负载。 */
    fun requestPayload(transaction: AgentConversationCallbackTransaction): JsonObject? {
        if (!isCurrent(transaction)) return null
        return JsonObject(mutableMapOf<String, JsonElement>(
            "session_id" to JsonPrimitive(transaction.sessionId),
            "callback_data" to JsonPrimitive(transaction.callbackData),
        ).apply {
            transaction.originalMessageId?.let { put("original_message_id", it) }
            transaction.originalChatId?.let { put("original_chat_id", it) }
        })
    }

    /** 先预检完整回执、归属与最终卡片，再原子更新唯一状态和领取至多一次续发。 */
    fun applyEnvelope(
        raw: JsonElement,
        transaction: AgentConversationCallbackTransaction,
        feedbackTurnId: String? = null,
    ): AgentConversationCallbackOutcome {
        if (!isCurrent(transaction)) return AgentConversationCallbackOutcome("rejected")
        val (receipt, revision) = if (feedbackTurnId == null) decodeEnvelope(raw) to null
            else decodeVersionedEnvelope(raw, feedbackTurnId, checkNotNull(adapter.historyEpoch), checkNotNull(adapter.historyRevision))
        if (!receipt.success) {
            cancel(transaction)
            return AgentConversationCallbackOutcome("businessFailure", message = receipt.message)
        }
        val data = receipt.data ?: invalid()
        val message = adapter.messages.find { it.uiId == transaction.messageUiId } ?: invalid()
        val cardIndex = message.choices.indexOfFirst { it.id == transaction.choiceId }
        if (cardIndex < 0) invalid()
        val old = message.choices[cardIndex]
        val prior = transaction.recovery
        if (prior == null) {
            if (!hasButton(old, transaction.callbackData)) invalid()
        } else if (!matches(prior, transaction.messageUiId)) invalid()
        val feedback = data.feedback
        val selection = data.choiceSelection
        if ((data.sessionId != null && data.sessionId != sessionId) ||
            (feedback != null && string(feedback, "request_id") != transaction.choiceId) ||
            (selection != null && selection.choiceId != transaction.choiceId) ||
            (!data.traditional && (data.sessionId != sessionId || feedback == null || selection == null)) ||
            (!data.alreadySelected && data.message.isBlank())
        ) invalid()
        val selected = selection?.let(AgentConversationCodec::encodeSelection)
        if (feedback != null && selected != null) {
            for (key in listOf("selected_label", "selected_value", "selected_description")) {
                if ((feedback[key] ?: JsonNull) != (selected[key] ?: JsonNull)) invalid()
            }
        }
        val updated = AgentConversationCodec.encodeChoice(old).toMutableMap()
        for (key in listOf("title", "prompt", "buttons", "button_rows", "selected_label",
            "selected_value", "selected_description")
        ) {
            // 明确 null 是合法反馈；只有字段省略时才继续使用选择快照或旧卡片。
            val field = if (feedback?.containsKey(key) == true) feedback[key] else selected?.get(key)
            if (field != null) updated[key] = field
        }
        if (updated["selected_label"] == null || updated["selected_label"] == JsonNull) {
            val button = old.buttons.find { it.callbackData == transaction.callbackData }
                ?: old.buttonRows.flatten().find { it.callbackData == transaction.callbackData }
            if (button != null) updated["selected_label"] = JsonPrimitive(button.label)
        }
        updated["status"] = JsonPrimitive("selected")
        val choice = AgentConversationCodec.choice(JsonObject(updated))
        val payload = if (data.alreadySelected) null else JsonObject(
            mutableMapOf<String, JsonElement>(
                "text" to JsonPrimitive(data.message), "display_text" to JsonPrimitive(data.displayMessage),
                "session_id" to JsonPrimitive(sessionId), "echo_user" to JsonPrimitive(false),
            ).apply {
                (data.originalMessageId ?: transaction.originalMessageId)?.let { put("original_message_id", it) }
                (data.originalChatId ?: transaction.originalChatId)?.let { put("original_chat_id", it) }
                selected?.let { put("choice_selection", it) }
            },
        )
        if (prior != null) {
            val previous = prior.payload["choice_selection"] as? JsonObject ?: invalid()
            if (data.traditional ||
                prior.selectionId != receipt.confirmedSelectionId || selected == null ||
                listOf("selected_value", "selected_label").any { previous[it] != selected[it] } ||
                (payload != null && (payload != prior.payload || prior.turnId?.let { !adapter.isUnbound(it) } == true))) invalid()
        }
        revision?.let(adapter::observeCallback)
        message.choices[cardIndex] = choice
        consumed.add(transaction.choiceId)
        transactions.remove(transaction.choiceId)
        return if (payload == null) AgentConversationCallbackOutcome("feedbackOnly") else
            AgentConversationCallbackOutcome("followUp", effectId = transaction.id, payload = payload,
                confirmedSelectionId = receipt.confirmedSelectionId,
                delivery = prior ?: AgentChoiceDelivery(transaction, message.id, adapter.historyEpoch,
                    receipt.confirmedSelectionId, payload, data.traditional))
    }

    /** 仅当前代次的未领取事务对界面表现为在途。 */
    fun isPending(choiceId: String): Boolean {
        synchronize()
        return transactions.containsKey(choiceId)
    }

    /** 生命周期改变后丢弃旧在途与领取集合，同会话普通刷新不会撤销事务。 */
    private fun synchronize() {
        if (generation != adapter.generation || scopeId != adapter.scopeId || sessionId != adapter.sessionId) {
            transactions.clear()
            consumed.clear()
            generation = adapter.generation
            scopeId = adapter.scopeId
            sessionId = adapter.sessionId
        }
    }

    /** 只有原始事务对象可在原会话与代次领取，数据类同值复制不是授权。 */
    private fun isCurrent(transaction: AgentConversationCallbackTransaction): Boolean {
        synchronize()
        return transaction.scopeId == scopeId && transaction.sessionId == sessionId &&
            transaction.generation == generation && transactions[transaction.choiceId] === transaction &&
            (transaction.recovery != null || !consumed.contains(transaction.choiceId))
    }

    /** 同时识别平铺按钮与行布局，绝不按标题猜测可执行身份。 */
    private fun hasButton(choice: AgentConversationChoice, data: String): Boolean =
        choice.buttons.any { it.callbackData == data } ||
            choice.buttonRows.any { row -> row.any { it.callbackData == data } }

    /** 无网络依赖的严格回执解码入口，可与生产事务共用合同测试。 */
    companion object {
        /** 现代反馈必须证明本轮选择已经落库，传统按钮只转换为文本，不伪造回执。 */
        internal fun decodeVersionedEnvelope(
            raw: JsonElement, clientId: String, epoch: String, revision: String,
        ): Pair<AgentConversationCallbackReceipt, String?> {
            val envelope = objectValue(raw)
            if (!boolean(envelope, "success")) {
                if (envelope["data"] != JsonNull || string(envelope, "message").isEmpty()) invalid()
                return decodeEnvelope(envelope) to null
            }
            val data = objectValue(envelope["data"] ?: invalid())
            val normalized = data.toMutableMap()
            var next: String? = null
            var confirmedSelectionId: String? = null
            if (boolean(data, "traditional")) {
                onlyKeys(data, setOf("message", "traditional", "display_message", "original_message_id", "original_chat_id"))
                normalized["already_selected"] = JsonPrimitive(false)
                if (data["display_message"] == null || data["display_message"] == JsonNull) {
                    normalized["display_message"] = JsonPrimitive("")
                }
            } else {
                val meta = AgentConversationCodec.validateHistoryMetadata(normalized.remove("history_meta") ?: invalid(), listOf(clientId))
                val receipt = meta.turnReceipts.single() as? AgentHistoryTurnReceipt.Committed ?: invalid()
                val selectionId = string(data, "selection_message_id")
                if (meta.displayEpoch != epoch || AgentConversationCodec.compareRevision(meta.displayRevision, revision) < 0 ||
                    selectionId !in receipt.messageIds || data["choice_selection"] !is JsonObject ||
                    data["feedback"] !is JsonObject || string(data, "session_id").isBlank()) invalid()
                confirmedSelectionId = selectionId
                normalized.remove("selection_message_id")
                next = meta.displayRevision
            }
            val result = decodeEnvelope(JsonObject(envelope + ("data" to JsonObject(normalized))))
            return result.copy(confirmedSelectionId = confirmedSelectionId) to next
        }

        /** 成功信封必须含完整数据，业务失败只能带省略或 null 数据。 */
        fun decodeEnvelope(raw: JsonElement): AgentConversationCallbackReceipt {
            val envelope = objectValue(raw)
            onlyKeys(envelope, setOf("success", "message", "data"))
            val success = boolean(envelope, "success")
            val message = string(envelope, "message")
            if (!success) {
                if (envelope["data"] != null && envelope["data"] != JsonNull) invalid()
                return AgentConversationCallbackReceipt(false, message)
            }
            return AgentConversationCallbackReceipt(true, message, decodeData(envelope["data"] ?: invalid()))
        }

        /** 反馈嵌套集合全部经过规范 codec，来源类型不转字符串、不丢显式 null。 */
        fun decodeData(raw: JsonElement): AgentConversationCallbackData {
            val value = objectValue(raw)
            onlyKeys(value, setOf("message", "already_selected", "display_message", "traditional", "session_id",
                "original_message_id", "original_chat_id", "choice_selection", "feedback"))
            val session = value["session_id"]
            if (session != null && session != JsonNull && (session !is JsonPrimitive || !session.isString)) invalid()
            validateOrigin(value["original_message_id"])
            validateOrigin(value["original_chat_id"])
            val selection = value["choice_selection"]?.takeUnless { it == JsonNull }
                ?.let(AgentConversationCodec::selection)
            val feedback = value["feedback"]?.takeUnless { it == JsonNull }?.let(::objectValue)
            if (feedback != null) {
                onlyKeys(feedback, setOf("request_id", "title", "prompt", "selected_label", "selected_value",
                    "selected_description", "buttons", "button_rows"))
                val requestId = string(feedback, "request_id")
                if (requestId.isEmpty()) invalid()
                string(feedback, "selected_label")
                string(feedback, "selected_value")
                val projected = feedback.toMutableMap()
                projected.remove("request_id")
                projected["choice_id"] = JsonPrimitive(requestId)
                AgentConversationCodec.selection(JsonObject(projected))
            }
            return AgentConversationCallbackData(
                message = string(value, "message"), alreadySelected = boolean(value, "already_selected"),
                displayMessage = string(value, "display_message"), traditional = boolean(value, "traditional"),
                sessionId = (session as? JsonPrimitive)?.takeIf { it.isString }?.content,
                originalMessageId = value["original_message_id"], originalChatId = value["original_chat_id"],
                choiceSelection = selection, feedback = feedback,
            )
        }

        /** 数组、null 与基本类型都不能冒充业务对象。 */
        private fun objectValue(raw: JsonElement): JsonObject = raw as? JsonObject ?: invalid()

        /** 已知合同拒绝拼写错误与未知字段，防止默默丢失服务端语义。 */
        private fun onlyKeys(value: JsonObject, allowed: Set<String>) {
            if (value.keys.any { it !in allowed }) invalid()
        }

        /** 必填文本只接受 JSON 字符串，不自动格式化数字或 null。 */
        private fun string(value: JsonObject, key: String): String {
            val text = value[key] as? JsonPrimitive ?: invalid()
            if (!text.isString) invalid()
            return text.content
        }

        /** 业务布尔标志拒绝字符串、数字、null 和缺失。 */
        private fun boolean(value: JsonObject, key: String): Boolean {
            val flag = value[key] as? JsonPrimitive ?: invalid()
            if (flag.isString) invalid()
            return flag.booleanOrNull ?: invalid()
        }

        /** JSON Schema 的整数允许整数值小数表示，但不接受分数、布尔或容器身份。 */
        private fun validateOrigin(value: JsonElement?) {
            if (value == null || value == JsonNull) return
            val primitive = value as? JsonPrimitive ?: invalid()
            if (primitive.isString) return
            val number = try { BigDecimal(primitive.content) } catch (_: NumberFormatException) { invalid() }
            if (number.stripTrailingZeros().scale() > 0) invalid()
        }

        /** 对外统一报告协议错误，不将任意服务端负载拼接到异常文本。 */
        private fun invalid(): Nothing = throw IllegalArgumentException("AGENT_CALLBACK_INVALID")
    }
}
