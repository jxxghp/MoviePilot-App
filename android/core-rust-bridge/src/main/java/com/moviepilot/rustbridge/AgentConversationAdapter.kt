package com.moviepilot.rustbridge

import java.security.MessageDigest
import kotlinx.serialization.json.*

/** 单次请求的不可变归属；请求序号独立于回调及历史的撤销代次。 */
data class AgentConversationRunContext(
    val scopeId: String, val runId: String, val sessionId: String,
    val assistantUiId: String, val channel: String = "main", val generation: Long,
)

/** 历史读取的独立身份，不借用流式请求制造忙碌状态。 */
data class AgentConversationHistoryContext(
    val scopeId: String, val sessionId: String, val generation: Long, val sequence: Long,
)

/** 只在当前可见周期内保留的秘密文本，不属于普通消息和持久化快照。 */
data class AgentConversationProtectedDelivery(val id: String, val content: String)

/** 归约结果描述调用方反馈，不在核心触发网络或界面副作用。 */
data class AgentConversationApplyResult(
    val kind: String, val message: String? = null, val isError: Boolean = false,
    val historyFeedback: String? = null,
)

/** 请求私有状态只记录归属，不保存第二份可写正文、工具或选择投影。 */
private class AgentConversationRequestState(
    val context: AgentConversationRunContext,
    val userUiId: String,
    val protectedGeneration: Long,
) {
    var channel: String = "pending"
    var open: Boolean = true
    var cancelled: Boolean = false
    var currentAssistantId: String = context.assistantUiId
    val ownedAssistantIds: MutableSet<String> = mutableSetOf()
    val toolOwners: MutableMap<String, String> = mutableMapOf()
    var historyClientTurnId: String? = null
    var confirmedSelectionId: String? = null
    var controlCandidate = false
    var started = false
}

/** 每个实例仅保留版本、不可逆快照摘要和待确认输入的身份，不复制可写消息。 */
private class AgentHistoryState(val epoch: String, var revision: String, var digest: List<Byte>?) {
    val pending = linkedMapOf<String, String?>()
    var cursor = 0

    /** 准入和选择回执只能提高下界，不把流事件当作完整历史。 */
    fun observe(value: String) {
        if (AgentConversationCodec.compareRevision(value, revision) > 0) {
            revision = value
            digest = null
        }
    }
}

/**
 * 无网络和界面依赖的规范会话核心；普通状态只存在 messages 中。
 * 所有入口由同一个串行 owner 调用，网络与 Main 调度由生产 Controller 负责。
 */
class AgentConversationAdapter(
    val scopeId: String,
    sessionId: String,
    messages: List<AgentConversationMessage> = emptyList(),
    private val clock: () -> Double = { System.currentTimeMillis().toDouble() },
) {
    var sessionId: String = sessionId
        private set
    var generation: Long = 0
        private set
    val messages: MutableList<AgentConversationMessage> = messages.toMutableList()
    private val protectedItems = mutableListOf<AgentConversationProtectedDelivery>()
    val protectedDeliveries: List<AgentConversationProtectedDelivery> get() = protectedItems.toList()
    var isProcessing: Boolean = false
    var activeRun: AgentConversationRunContext? = null
        private set
    val hasOpenRequests: Boolean get() = requests.values.any { it.open }
    private var nextRequestOrder = 0L
    private var nextLocalIdentity = 0L
    private var historySequence = 0L
    private var protectedGeneration = 0L
    private var protectedPresentationActive = false
    private val requests = mutableMapOf<String, AgentConversationRequestState>()
    private val unconfirmed = mutableSetOf<String>()
    private val steeringUsers = mutableMapOf<String, String>()
    private val histories = mutableMapOf<String, AgentHistoryState>()

    /** 仅允许已通过整份快照校验的实例为后续请求提供前置条件。 */
    val historyEpoch: String? get() = histories[sessionId]?.epoch
    val historyRevision: String? get() = histories[sessionId]?.revision
    val hasPendingTurns: Boolean get() = histories[sessionId]?.pending?.isNotEmpty() == true

    /** 分批轮询所有输入，包括没有本地用户回显的选择续流。 */
    fun nextHistoryQuery(): List<String> {
        val history = histories[sessionId] ?: return emptyList()
        val ids = history.pending.keys.toList()
        if (ids.isEmpty()) return emptyList()
        val start = history.cursor % ids.size
        val batch = (ids.drop(start) + ids.take(start)).take(100)
        history.cursor = (start + batch.size) % ids.size
        return batch
    }

    /** 删除仅清理指定会话，账号撤销时由 invalidate 清理全部实例。 */
    fun forgetHistory(id: String) { histories.remove(id) }

    /** 请求发出前登记独立的选择反馈轮次，断线或离页后仍可按原身份查询。 */
    fun beginFeedback(clientTurnId: String) {
        val history = checkNotNull(histories[sessionId])
        check(clientTurnId !in history.pending && AgentConversationCodec.isHistoryUuid(clientTurnId))
        history.pending[clientTurnId] = null
    }

    /** 明确的成功或业务拒绝结束反馈等待，不连带清除随后发出的续流。 */
    fun finishFeedback(clientTurnId: String) {
        histories[sessionId]?.pending?.remove(clientTurnId)
    }

    /** 切换到没有本地气泡的会话也要能找到待确认的回调或续流。 */
    fun otherPendingSessions(): List<String> = histories.filter { it.key != sessionId && it.value.pending.isNotEmpty() }.keys.toList()

    /** 现代选择提交可抬高读取水位，不代表续流执行完成。 */
    fun observeCallback(revision: String) { histories[sessionId]?.observe(revision) }

    /** 明确替换旧运行；先校验身份，不能借清空登记抢占仍开放的助手。 */
    fun beginRun(runId: String, assistantUiId: String, userUiId: String = ""): AgentConversationRunContext {
        requireAvailableAssistant(assistantUiId)
        requests.values.forEach(::cancelRequestState)
        requests.clear()
        return registerRequest(runId, assistantUiId, userUiId)
    }

    /** 登记独立请求，ACK 尚未确认主流时不创建空助手气泡。 */
    fun registerRequest(runId: String, assistantUiId: String, userUiId: String = ""): AgentConversationRunContext {
        requireAvailableAssistant(assistantUiId)
        requests[runId]?.let(::cancelRequestState)
        val context = AgentConversationRunContext(
            scopeId, runId, sessionId, assistantUiId, generation = nextRequestOrder++,
        )
        if (userUiId.isNotEmpty()) unconfirmed.add(userUiId)
        requests[runId] = AgentConversationRequestState(context, userUiId, protectedGeneration)
        activeRun = context
        return context
    }

    /** 只在显式新建后的首次发送准备实例，先原子校验快照再变更别名，保留已登记的并发请求。 */
    fun acceptPreparation(history: AgentConversationHistory): Boolean {
        if (historyEpoch != null || histories.containsKey(history.sessionId) || history.historyMetadata?.turnReceipts?.isEmpty() != true ||
            (history.sessionId != sessionId && history.metadata["client_session_id"] != JsonPrimitive(sessionId))) return false
        if (applyHistory(history, canonical = history.sessionId).kind != "applied") return false
        sessionId = history.sessionId
        return true
    }

    /** 仅原实例已登记且从未绑定服务端轮次的输入可进入选择恢复核对。 */
    internal fun isUnbound(id: String): Boolean {
        val pending = histories[sessionId]?.pending ?: return false
        return id in pending && pending[id] == null
    }

    /** 普通输入只登记一次，选择恢复仅能复用经过核对的原续流身份。 */
    fun bindVersionedTurn(
        context: AgentConversationRunContext, clientTurnId: String, controlCandidate: Boolean = false,
        confirmedSelectionId: String? = null, resumeChoice: Boolean = false,
    ) {
        val history = checkNotNull(histories[sessionId])
        val state = checkNotNull(requests[context.runId])
        check(isRequestOpen(context) && state.historyClientTurnId == null)
        if (resumeChoice) check(!controlCandidate && state.userUiId.isEmpty() && isUnbound(clientTurnId))
        else check(clientTurnId !in history.pending)
        require(AgentConversationCodec.isHistoryUuid(clientTurnId))
        require(confirmedSelectionId == null || (state.userUiId.isEmpty() && confirmedSelectionId.isNotEmpty()))
        state.confirmedSelectionId = confirmedSelectionId
        if (state.userUiId.isNotEmpty()) {
            messages.single { it.uiId == state.userUiId && it.role == "user" }.localTurnId = clientTurnId
        }
        history.pending[clientTurnId] = null
        state.historyClientTurnId = clientTurnId
        state.controlCandidate = controlCandidate
    }

    /** 开放请求拥有的初始身份及 steering 续答身份均不能被新请求复用。 */
    private fun requireAvailableAssistant(assistantUiId: String) {
        require(requests.values.none {
            it.open && (it.context.assistantUiId == assistantUiId ||
                it.currentAssistantId == assistantUiId || assistantUiId in it.ownedAssistantIds)
        }) { "AGENT_ASSISTANT_IDENTITY_IN_USE" }
    }

    /** 核对发起时完整身份；start 规范化会话名称不撤销已登记的旧请求。 */
    fun isCurrent(context: AgentConversationRunContext): Boolean {
        val state = requests[context.runId] ?: return false
        return !state.cancelled && context.scopeId == scopeId && context.channel == "main" &&
            state.context == context
    }

    /** 只有尚未终态、失败或取消的本请求继续接收事件。 */
    fun isRequestOpen(context: AgentConversationRunContext): Boolean =
        isCurrent(context) && requests[context.runId]?.open == true

    /** 按本请求稳定身份读取当前助手，不猜测列表最后一条消息。 */
    fun currentMessage(context: AgentConversationRunContext): AgentConversationMessage? {
        if (!isCurrent(context)) return null
        val state = requests[context.runId] ?: return null
        return messages.find { it.uiId == state.currentAssistantId }
    }

    /** 停止撤销全部旧上下文，只将其开放条目写为取消，保留已有正文和终态。 */
    fun cancelRequests() {
        requests.values.forEach(::cancelRequestState)
        generation++
        isProcessing = false
        protectedItems.clear()
        protectedGeneration++
    }

    /** 请求退役前明确取消其开放展示，不修改无归属历史或普通 callback 的撤销代次。 */
    private fun cancelRequestState(state: AgentConversationRequestState) {
        state.cancelled = true
        if (!state.open) return
        state.open = false
        messages.filter { it.uiId in state.ownedAssistantIds }.forEach { message ->
            if (message.status == "streaming") message.status = "cancelled"
            if (message.thinking != null) message.thinking = false
            message.tools.filter { it.status == "running" }.forEach { it.status = "cancelled" }
        }
    }

    /** 会话、认证或账号变化撤销请求、回调与历史读取，不伪装成业务完成。 */
    fun invalidate(sessionId: String? = null) {
        requests.clear()
        steeringUsers.clear()
        unconfirmed.clear()
        activeRun = null
        generation++
        isProcessing = false
        protectedItems.clear()
        protectedGeneration++
        if (sessionId != null) this.sessionId = sessionId else histories.clear()
    }

    /** 离页清除秘密并撤销旧流接收资格，重新打开不会接纳迟到秘密。 */
    fun setProtectedPresentationActive(active: Boolean) {
        if (!active) {
            protectedItems.clear()
            protectedGeneration++
        }
        protectedPresentationActive = active
    }

    /** 已知事件完整解码后再路由和修改，坏 JSON、坏嵌套值不留下半次公开状态。 */
    fun apply(
        eventName: String, data: String, controlHeader: String?, context: AgentConversationRunContext,
    ): AgentConversationApplyResult {
        if (!isRequestOpen(context)) return result("ignored")
        val state = requests[context.runId] ?: return result("ignored")
        val channel = if (controlHeader?.lowercase() == "steering") "steering"
            else if (state.channel == "pending") "main" else state.channel
        val raw = data.trim()
        if (raw == "[DONE]") {
            if (state.historyClientTurnId != null && !state.started) return result("recoveryRequired")
            state.channel = channel
            close(state, false)
            return result("ignored")
        }
        if (raw.isEmpty()) return result("ignored")
        val value = AgentConversationCodec.objectValue(Json.parseToJsonElement(data))
        val suppliedType = value["type"]
        require(suppliedType == null || suppliedType is JsonPrimitive && suppliedType.isString) {
            "AGENT_INVALID_EVENT"
        }
        val named = eventName.lowercase()
        val type = if (named == "interaction-protected") named else (text(suppliedType) ?: named).lowercase()
        if (type !in KNOWN_EVENTS) return result("ignored")
        require("assistant_message_id" !in value || identity(value["assistant_message_id"]) != null) {
            "AGENT_INVALID_EVENT"
        }
        val versioned = state.historyClientTurnId != null
        // 敏感确认控制帧没有普通轮次，不能为它生成展示回执。
        val control = state.controlCandidate && type == "start" && "turn" !in value &&
            (channel == "steering" || controlHeader.equals("secret-confirmation", ignoreCase = true))
        val validated = AgentConversationCodec.validateEvent(type, value, versioned && !control)
        val eventTurnId = validated.historyTurn?.receipt?.clientTurnId
        if (versioned && type == "start" && (state.started || identity(value["session_id"]) != sessionId)) {
            return result("recoveryRequired")
        }
        if (versioned && !state.started && type !in setOf("start", "error", "interaction-protected")) {
            return result("recoveryRequired")
        }
        validated.historyTurn?.let { turn ->
            val history = histories[sessionId] ?: return result("recoveryRequired")
            val id = turn.receipt.clientTurnId
            val applied = type == "steering" && text(value["status"]) == "applied"
            val server = turn.receipt.serverId ?: return result("recoveryRequired")
            if (turn.displayEpoch != history.epoch || id !in history.pending ||
                (if (applied) id == state.historyClientTurnId else id != state.historyClientTurnId) ||
                (type == "steering" && applied == (channel == "steering")) ||
                history.pending[id]?.let { it != server } == true || history.pending.any { it.key != id && it.value == server }) {
                return result("recoveryRequired")
            }
            val user = messages.singleOrNull { it.localTurnId == id && it.role == "user" }
            val input = turn.inputMessageId
            val steering = identity(value["message_id"])
            if ((applied && user == null) || (steering != null &&
                (steeringUsers[steering]?.let { it != user?.uiId } == true ||
                    user?.steeringMessageId?.let { it != steering } == true))) return result("recoveryRequired")
            if (input != null) {
                if (input == identity(value["assistant_message_id"])) return result("recoveryRequired")
                if (user != null) {
                    if (messages.any { it.id == input && it !== user }) return result("recoveryRequired")
                } else {
                    // 续流可以引用回调已提交的选择，无本地回显时不得借用其他轮次或助手消息。
                    if (type != "start" || input != state.confirmedSelectionId ||
                        messages.any { it.id == input && it.role != "user" }) return result("recoveryRequired")
                }
            }
            if (type == "start" && identity(value["assistant_message_id"])?.let { wire ->
                    messages.any { it.id == wire && it.uiId != state.currentAssistantId }
                } == true) return result("recoveryRequired")
            if (applied) {
                val incoming = validated.steeringMessage ?: return result("recoveryRequired")
                val next = identity(value["continuation_message_id"]) ?: return result("recoveryRequired")
                if (next == incoming.id || messages.any { it.id == incoming.id && it !== user || it.uiId == next || it.id == next } ||
                    identity(value["assistant_message_id"])?.let { wire ->
                        messages.none { it.id == wire && it.role == "assistant" && it.uiId == state.currentAssistantId }
                    } == true) return result("recoveryRequired")
            }
            history.pending[id] = server
            history.observe(turn.displayRevision)
            if (!applied && input != null && user != null) user.id = input
        }
        if (control) {
            histories[sessionId]?.pending?.remove(state.historyClientTurnId)
            messages.removeAll { it.uiId == state.userUiId }
            unconfirmed.remove(state.userUiId)
            state.historyClientTurnId = null
        }
        if (type == "start") state.started = true
        // 尚未拥有普通助手的真实 ACK 可直接结束；已归属主流不能借控制头绕过终态身份检查。
        val acknowledgement = channel == "steering" && state.channel != "main" &&
            state.ownedAssistantIds.isEmpty() && messages.none {
                it.role == "assistant" && it.uiId == state.currentAssistantId
            }
        if (!acknowledgement && (type == "done" || type == "error") && "assistant_message_id" in value) {
            val target = messages.find { it.id == identity(value["assistant_message_id"]) }
            if (target == null || target.role != "assistant" ||
                target.uiId != state.currentAssistantId && target.uiId !in state.ownedAssistantIds) {
                return result("recoveryRequired")
            }
        }
        state.channel = channel
        if (type == "interaction-protected") {
            val content = text(value["content"]) ?: text(value["message"])
            if (protectedPresentationActive && state.protectedGeneration == protectedGeneration && !content.isNullOrEmpty()) {
                protectedItems.add(AgentConversationProtectedDelivery(localIdentity("protected"), content))
                return result("applied")
            }
            return result("ignored")
        }
        if (state.channel == "steering") return applyAcknowledgement(type, value, state)
        return when (type) {
            "start" -> {
                val session = identity(value["session_id"])
                val wireId = identity(value["assistant_message_id"])
                if (wireId != null && !bindAssistant(wireId, state)) result("recoveryRequired")
                else {
                    if (session != null) sessionId = session
                    result("applied")
                }
            }
            "message_update" -> {
                val target = AgentConversationCodec.objectValue(value.getValue("target_message"))
                val index = messages.indexOfFirst { it.id == text(target["id"]) }
                if (index < 0) result("recoveryRequired") else {
                    messages[index] = AgentConversationCodec.replacement(target, messages[index])
                    result("applied")
                }
            }
            "steering" -> if (text(value["status"]) != "applied") result("ignored") else {
                val user = requireNotNull(validated.steeringMessage) { "AGENT_INVALID_EVENT" }
                applySteering(value, user, state, eventTurnId)
            }
            "done" -> {
                val content = identity(value["message"]) ?: identity(value["content"])
                // 合法显式终态仍需登记初始助手；正文缺省时也不能让 close 漏掉所属展示。
                val index = if ("assistant_message_id" in value || content != null) currentIndex(value, state) else -1
                if (content != null && index >= 0 && messages[index].content.isEmpty()) appendText(content, messages[index])
                close(state, false)
                result("applied")
            }
            "error" -> {
                val message = errorText(value)
                val index = currentIndex(value, state)
                if (index >= 0 && messages[index].content.isEmpty()) appendText(message, messages[index])
                close(state, true)
                feedback(message, true)
            }
            else -> applyDisplay(type, value, validated, state)
        }
    }

    /** HTTP EOF 不能冒充业务终态；保留部分内容并明确连接中断。 */
    fun finishRequest(context: AgentConversationRunContext): AgentConversationApplyResult =
        failRequest("智能助手连接中断，请重新打开会话记录。", context)

    /** 失败只结束所属请求的助手和工具，不影响另一条并行主流。 */
    fun failRequest(message: String, context: AgentConversationRunContext): AgentConversationApplyResult {
        if (!isRequestOpen(context)) return result("ignored")
        val state = requests[context.runId] ?: return result("ignored")
        close(state, true)
        return feedback(message, true)
    }

    /** 同会话历史恢复保留行身份，过期运行不能借历史路径重获写资格。 */
    fun replaceHistory(history: AgentConversationHistory, context: AgentConversationRunContext): AgentConversationApplyResult =
        if (isCurrent(context)) applyHistory(history) else result("ignored")

    /** 历史读取独立登记，不制造 SSE 开放状态或撤销在途 callback。 */
    fun beginHistoryRead(): AgentConversationHistoryContext =
        AgentConversationHistoryContext(scopeId, sessionId, generation, ++historySequence)

    /** 只转移未确认行的引用，切换会话不创建额外的正文副本。 */
    fun pendingRows(): List<AgentConversationMessage> = messages.filter { it.uiId in unconfirmed }

    /** 恢复同一认证范围内暂存的会话，同时保留只读视图的底层列表身份。 */
    fun resumePending(rows: List<AgentConversationMessage>) {
        messages.clear()
        messages.addAll(rows)
        unconfirmed.clear()
        rows.mapTo(unconfirmed) { it.uiId }
    }

    /** 只有最后一次且仍属原会话、原撤销代次的历史读取可恢复状态。 */
    fun restoreHistory(
        history: AgentConversationHistory, context: AgentConversationHistoryContext,
        serverOnly: Boolean = false, canonical: String = sessionId,
    ): AgentConversationApplyResult {
        if (context.scopeId != scopeId || context.sessionId != sessionId ||
            context.generation != generation || context.sequence != historySequence) return result("ignored")
        if (canonical != sessionId && (history.metadata["client_session_id"] != JsonPrimitive(sessionId) ||
                historyEpoch != null || histories[canonical]?.pending?.isNotEmpty() == true)) {
            return result("recoveryRequired")
        }
        val outcome = applyHistory(history, serverOnly, canonical)
        if (outcome.kind == "applied" && canonical != sessionId) {
            sessionId = canonical
            generation++
            requests.clear()
            activeRun = null
            steeringUsers.clear()
            protectedItems.clear()
            protectedGeneration++
        }
        return outcome
    }

    /** JSON 对象键顺序不改变相同版本的展示内容，数组顺序仍然有意义。 */
    private fun sortedFields(value: JsonElement): JsonElement = when (value) {
        is JsonObject -> JsonObject(value.toSortedMap().mapValues { sortedFields(it.value) })
        is JsonArray -> JsonArray(value.map(::sortedFields))
        else -> value
    }

    /** 按唯一消息身份整行替换。旧服务没有轮次回执，缺席的本地行独立保留，绝不按文本去重。 */
    private fun applyHistory(
        history: AgentConversationHistory, serverOnly: Boolean = false, canonical: String = sessionId,
    ): AgentConversationApplyResult {
        if (history.sessionId != canonical) return result("recoveryRequired")
        val meta = history.historyMetadata
        val prior = histories[canonical]
        if (prior != null && meta == null) return result("recoveryRequired")
        // 旧服务可能先报告空闲再保存历史，此时保留未确认消息之前的上下文。
        if (meta == null && !serverOnly && history.messages.isEmpty() && (history.isProcessing || unconfirmed.isNotEmpty())) {
            isProcessing = history.isProcessing
            return result("applied")
        }
        val digest = meta?.let {
            val serialized = sortedFields(AgentConversationCodec.encodeMessages(history.messages)).toString()
            MessageDigest.getInstance("SHA-256").digest(serialized.toByteArray()).asList()
        }
        val sameEpoch = prior == null || prior.epoch == meta?.displayEpoch
        if (prior != null && meta != null) {
            if (!sameEpoch && !serverOnly) return AgentConversationApplyResult("recoveryRequired", historyFeedback = "epoch_conflict")
            if (sameEpoch) {
                val order = AgentConversationCodec.compareRevision(meta.displayRevision, prior.revision)
                if (order < 0) return result("ignored")
                if (order == 0 && prior.digest != null && prior.digest != digest) {
                    return AgentConversationApplyResult("recoveryRequired", historyFeedback = "revision_conflict")
                }
            }
        }
        val previous = messages.associateBy { it.id }
        val incoming = history.messages.associateBy { it.id }
        if (previous.size != messages.size || incoming.size != history.messages.size ||
            messages.distinctBy { it.uiId }.size != messages.size) return result("recoveryRequired")
        val pending = pendingRows()
        val groups = pending.filter { it.localTurnId != null }.groupBy { it.localTurnId!! }
        val bindings = prior?.pending?.toMutableMap() ?: linkedMapOf()
        if (groups.values.any { rows -> rows.count { it.role == "user" } > 1 }) return result("recoveryRequired")
        val retired = mutableSetOf<String>()
        val mapped = mutableMapOf<String, AgentConversationMessage>()
        val claimed = mutableSetOf<Pair<String, String>>()
        if (meta != null && sameEpoch && !serverOnly) for (receipt in meta.turnReceipts) {
            val id = receipt.clientTurnId
            if (id !in bindings && receipt !is AgentHistoryTurnReceipt.Committed) return result("recoveryRequired")
            if (receipt is AgentHistoryTurnReceipt.Unknown && bindings[id] != null) return result("recoveryRequired")
            receipt.serverId?.let { server ->
                if (bindings[id]?.let { it != server } == true ||
                    bindings.any { it.key != id && it.value == server }) return result("recoveryRequired")
                bindings[id] = server
            }
            if (receipt !is AgentHistoryTurnReceipt.Committed) continue
            // 提交当版必须能看到映射；之后显式编辑、清空允许删除已经提交的行。
            if (receipt.messageIds.any { !claimed.add(receipt.commitRevision to it) } ||
                (receipt.commitRevision == meta.displayRevision && receipt.messageIds.any { it !in incoming })) {
                return result("recoveryRequired")
            }
            val local = groups[id].orEmpty()
            val visible = receipt.messageIds.mapNotNull(incoming::get)
            for (row in visible) {
                val exact = previous[row.id]
                if (exact?.localTurnId?.let { it != id } == true) return result("recoveryRequired")
                // 优先使用服务端的有序映射；缺少本地行时只沿用轮次中唯一同角色身份。
                val match = if (local.size == receipt.messageIds.size) {
                    val aligned = local[receipt.messageIds.indexOf(row.id)]
                    if (exact != null && exact !== aligned) return result("recoveryRequired")
                    aligned
                } else exact ?: local.singleOrNull { it.role == row.role }?.takeIf {
                    visible.count { other -> other.role == row.role } == 1
                }
                if (match != null) mapped[row.id] = match
            }
            retired.add(id)
        }
        val local = if (serverOnly) emptyList() else pending.filter { row ->
            if (meta != null) row.localTurnId !in retired else row.id !in incoming
        }
        val retained = local.associateBy { it.id }
        if (meta != null && retained.values.any { it.localTurnId == null && it.id in incoming }) {
            return result("recoveryRequired")
        }
        val restored = mutableListOf<AgentConversationMessage>()
        for (row in history.messages) {
            val old = if (prior != null && !sameEpoch) null else mapped[row.id] ?: previous[row.id]
            if (old != null && old.role != row.role) return result("recoveryRequired")
            if (row.id in retained) continue
            restored += AgentConversationCodec.cloneMessage(row).also {
                it.uiId = old?.uiId ?: row.id
                it.localTurnId = null
            }
        }
        restored.addAll(local)
        if (restored.distinctBy { it.uiId }.size != restored.size) return result("recoveryRequired")
        // 所有冲突都在此处之前返回，正文、回执索引和水位一起生效。
        messages.clear()
        messages.addAll(restored)
        unconfirmed.clear()
        local.mapTo(unconfirmed) { it.uiId }
        isProcessing = history.isProcessing
        if (meta != null) {
            val next = AgentHistoryState(meta.displayEpoch, meta.displayRevision, digest)
            if (!serverOnly) {
                next.pending.putAll(bindings.filterKeys { it !in retired })
                next.cursor = prior?.cursor ?: 0
            }
            histories[canonical] = next
        }
        val feedback = when {
            meta == null && local.isNotEmpty() -> "legacy_confirmation_unavailable"
            !serverOnly && meta?.turnReceipts?.any { it is AgentHistoryTurnReceipt.Unknown } == true -> "receipt_unknown"
            else -> null
        }
        return AgentConversationApplyResult("applied", historyFeedback = feedback)
    }

    /** 纯快照只含普通 wire 消息，本地 uiId 与秘密通道都不会持久化。 */
    fun snapshot(context: AgentConversationRunContext): JsonObject? {
        if (!isCurrent(context) || sessionId.isEmpty()) return null
        val firstUser = messages.firstOrNull { it.role == "user" && it.content.isNotEmpty() }
        return buildJsonObject {
            put("title", firstUser?.content?.take(40) ?: "新会话")
            put("messages", AgentConversationCodec.encodeMessages(messages))
        }
    }

    /** ACK 仅由真实响应头决定，不创建助手或结束另一条主流。 */
    private fun applyAcknowledgement(
        type: String, value: JsonObject, state: AgentConversationRequestState,
    ): AgentConversationApplyResult = when (type) {
        "start" -> result("applied")
        "steering" -> {
            val id = identity(value["message_id"])
            if (text(value["status"]) == "queued" && id != null && state.userUiId.isNotEmpty()) {
                mergeQueuedUser(id, state.userUiId)
                feedback("已将追问补充传达给正在执行的智能助手。", false)
            } else result("ignored")
        }
        "done" -> {
            state.open = false
            result("applied")
        }
        "error" -> {
            state.open = false
            feedback(errorText(value), true)
        }
        else -> result("ignored")
    }

    /** start 只绑定本请求助手，不能抢占历史或别的主流拥有的气泡。 */
    private fun bindAssistant(wireId: String, state: AgentConversationRequestState): Boolean {
        val existing = messages.indexOfFirst { it.id == wireId }
        if (existing >= 0) {
            val message = messages[existing]
            if (message.role != "assistant" || message.uiId != state.currentAssistantId && message.uiId !in state.ownedAssistantIds) return false
            state.ownedAssistantIds.add(message.uiId)
            return true
        }
        val current = messages.indexOfFirst { it.uiId == state.currentAssistantId }
        if (current >= 0) {
            if (messages[current].role != "assistant") return false
            messages[current].id = wireId
            messages[current].localTurnId = state.historyClientTurnId
        } else {
            messages.add(assistant(state.currentAssistantId, clock()).also {
                it.id = wireId
                it.localTurnId = state.historyClientTurnId
            })
            unconfirmed.add(state.currentAssistantId)
        }
        state.ownedAssistantIds.add(state.currentAssistantId)
        return true
    }

    /** 显式服务端身份必须属于本请求；只在旧协议省略身份时使用当前助手。 */
    private fun currentIndex(value: JsonObject, state: AgentConversationRequestState): Int {
        val wireId = identity(value["assistant_message_id"])
        if (wireId != null) {
            val index = messages.indexOfFirst { it.id == wireId }
            if (index < 0 || messages[index].role != "assistant" ||
                messages[index].uiId != state.currentAssistantId && messages[index].uiId !in state.ownedAssistantIds) return -1
            state.ownedAssistantIds.add(messages[index].uiId)
            return index
        }
        val index = messages.indexOfFirst { it.uiId == state.currentAssistantId }
        if (index >= 0) {
            if (messages[index].role != "assistant") return -1
            state.ownedAssistantIds.add(messages[index].uiId)
            return index
        }
        messages.add(assistant(state.currentAssistantId, clock()).also {
            it.localTurnId = state.historyClientTurnId
        })
        unconfirmed.add(state.currentAssistantId)
        state.ownedAssistantIds.add(state.currentAssistantId)
        return messages.lastIndex
    }

    /** 正文、工具、思考、附件和选择均在唯一消息模型上按抵达顺序归约。 */
    private fun applyDisplay(
        type: String, value: JsonObject, validated: AgentConversationValidatedEvent,
        state: AgentConversationRequestState,
    ): AgentConversationApplyResult {
        val toolId = identity(value["tool_id"]) ?: identity(value["tool_call_id"]) ?: identity(value["id"])
        var index = if (type == "tool" && "assistant_message_id" !in value && toolId != null) {
            val owner = state.toolOwners[toolId]
            messages.indexOfFirst { it.uiId == owner }
        } else -1
        if (index < 0) index = currentIndex(value, state)
        if (index < 0) return result("recoveryRequired")
        val message = messages[index]
        when (type) {
            "thinking" -> {
                message.thinking = text(value["status"]) == "running"
                if (message.thinking == true) {
                    message.thinkingStartedAt = number(value["started_at"])
                    message.thinkingElapsedMs = 0.0
                } else message.thinkingElapsedMs = number(value["elapsed_ms"]) ?: message.thinkingElapsedMs ?: 0.0
            }
            "delta" -> {
                finishLegacyTools(message)
                appendText(text(value["content"]) ?: text(value["delta"]) ?: text(value["text"]) ?: "", message)
            }
            "tool" -> applyTool(value, toolId, message, state)
            "attachment" -> {
                val attachment = validated.attachment ?: return result("recoveryRequired")
                val old = message.attachments.indexOfFirst { it.url == attachment.url }
                if (old >= 0) message.attachments[old] = attachment else message.attachments.add(attachment)
            }
            "choice" -> {
                val choice = validated.choice ?: return result("recoveryRequired")
                if (choice.status == null) choice.status = "pending"
                val old = message.choices.indexOfFirst { it.id == choice.id }
                if (old >= 0) message.choices[old] = choice else message.choices.add(choice)
            }
        }
        return result("applied")
    }

    /** 结构化工具按请求内稳定身份更新，重复 running 不能复活已有终态。 */
    private fun applyTool(
        value: JsonObject, toolId: String?, message: AgentConversationMessage,
        state: AgentConversationRequestState,
    ) {
        val status = text(value["status"]) ?: "running"
        val name = identity(value["tool_name"])
        val content = (text(value["message"]) ?: name ?: "调用工具").replace(Regex("^=>\\s*"), "").trim()
        if (toolId != null) {
            val normalized = if (status == "done" || status == "error") status else "running"
            val old = message.tools.indexOfFirst { it.id == toolId }
            if (old >= 0) {
                if (message.tools[old].status == "running") message.tools[old].status = normalized
                if (message.tools[old].message.isEmpty()) message.tools[old].message = content
            } else {
                message.tools.add(AgentConversationTool(toolId, content, normalized, name, structured = true))
                message.segments.add(AgentConversationSegment("tool", toolIndex = message.tools.lastIndex))
            }
            state.toolOwners[toolId] = message.uiId
        } else if (status != "done" && status != "error" && content.isNotEmpty()) {
            finishLegacyTools(message)
            message.tools.add(AgentConversationTool(localIdentity("tool"), content, "running", name))
            message.segments.add(AgentConversationSegment("tool", toolIndex = message.tools.lastIndex))
        }
    }

    /** applied 把用户回显放到应用点，续答后迟到的旧工具仍归原助手。 */
    private fun applySteering(
        value: JsonObject, user: AgentConversationMessage, state: AgentConversationRequestState,
        eventTurnId: String?,
    ): AgentConversationApplyResult {
        val steeringId = identity(value["message_id"]) ?: return result("recoveryRequired")
        val continuation = identity(value["continuation_message_id"]) ?: return result("recoveryRequired")
        if (messages.any { it.id == continuation }) return result("ignored")
        val old = currentIndex(value, state)
        if (old < 0) return result("recoveryRequired")
        val oldId = messages[old].uiId
        if (messages[old].status != "error") messages[old].status = "done"
        user.steeringMessageId = steeringId
        user.localTurnId = eventTurnId
        val local = eventTurnId?.let { turn -> messages.singleOrNull { it.role == "user" && it.localTurnId == turn } }
        (local?.uiId ?: steeringUsers[steeringId])?.let { pendingId ->
            val pending = messages.indexOfFirst { it.uiId == pendingId }
            if (pending >= 0) {
                user.uiId = messages[pending].uiId
                messages.removeAt(pending)
            }
        }
        steeringUsers[steeringId] = user.uiId
        val relocated = messages.indexOfFirst { it.uiId == oldId }
        if (relocated < 0) return result("recoveryRequired")
        val timestamp = number(value["createdAt"]) ?: clock()
        val continuationMessage = assistant(continuation, timestamp).also { it.localTurnId = eventTurnId }
        messages.addAll(relocated + 1, listOf(user, continuationMessage))
        unconfirmed.add(user.uiId)
        unconfirmed.add(continuation)
        state.currentAssistantId = continuation
        state.ownedAssistantIds.add(continuation)
        return feedback("智能助手已接收你的实时补充指令。", false)
    }

    /** queued 和 applied 乱序时只通过稳定消息身份合并，不按相同正文猜测。 */
    private fun mergeQueuedUser(id: String, userId: String) {
        val existing = messages.indexOfFirst { it.steeringMessageId == id }
        if (existing >= 0) {
            if (messages[existing].uiId != userId) {
                val pending = messages.indexOfFirst { it.uiId == userId }
                if (pending >= 0) {
                    unconfirmed.remove(messages[existing].uiId)
                    messages[existing].uiId = userId
                    messages.removeAt(pending)
                }
            }
        } else messages.find { it.uiId == userId }?.steeringMessageId = id
        steeringUsers[id] = userId
    }

    /** 终态只收口本请求拥有的助手，缺少结束的结构化工具明确失败。 */
    private fun close(state: AgentConversationRequestState, failed: Boolean) {
        state.open = false
        messages.filter { it.uiId in state.ownedAssistantIds }.forEach { message ->
            if (message.thinking != null) message.thinking = false
            if (message.status == "streaming") message.status = if (failed) "error" else "done"
            message.tools.filter { it.status == "running" }.forEach {
                it.status = if (failed || it.structured) "error" else "done"
            }
        }
    }

    /** 旧无身份工具在下一条正文或工具到来时结束，不无限展示运行中。 */
    private fun finishLegacyTools(message: AgentConversationMessage) {
        message.tools.filter { !it.structured && it.status == "running" }.forEach { it.status = "done" }
    }

    /** 主流确认后才构造稳定助手占位，保留注入时钟的小数精度。 */
    private fun assistant(id: String, createdAt: Double): AgentConversationMessage =
        AgentConversationMessage(id = id, uiId = id, role = "assistant", createdAt = createdAt, status = "streaming")

    /** 正文同步追加有序片段，工具前后文本保持独立位置。 */
    private fun appendText(text: String, message: AgentConversationMessage) {
        if (text.isEmpty()) return
        message.content += text
        val last = message.segments.lastOrNull()
        if (last?.type == "text") last.content = (last.content ?: "") + text
        else message.segments.add(AgentConversationSegment("text", content = text))
    }

    /** 正文保留空串和空白，不以宽松转换接受其它 JSON 类型。 */
    private fun text(value: JsonElement?): String? =
        (value as? JsonPrimitive)?.takeIf { it.isString }?.content

    /** 标识拒绝空白字符串；合法正文不使用这个规则。 */
    private fun identity(value: JsonElement?): String? = text(value)?.takeIf { it.isNotBlank() }

    /** 数值已通过 codec 校验，此处不接受字符串或布尔值强制转换。 */
    private fun number(value: JsonElement?): Double? =
        (value as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull

    /** 错误反馈只接纳规范字符串，不把任意对象公开展示。 */
    private fun errorText(value: JsonObject): String =
        text(value["message"]) ?: text(value["error"]) ?: "智能助手执行出错。"

    /** 单调本地序号避免同一时钟值产生重复工具或秘密条目身份。 */
    private fun localIdentity(kind: String): String = "agent-local-$kind-${nextLocalIdentity++}"

    /** 构造不携带额外状态的归约结果。 */
    private fun result(kind: String): AgentConversationApplyResult = AgentConversationApplyResult(kind)

    /** 返回明确的用户反馈，由串行 owner 决定如何展示。 */
    private fun feedback(message: String, isError: Boolean): AgentConversationApplyResult =
        AgentConversationApplyResult("feedback", message, isError)

    /** 已知事件只有通过完整合同校验后才可修改规范消息。 */
    private companion object {
        val KNOWN_EVENTS = setOf("start", "delta", "tool", "thinking", "attachment", "choice", "message_update", "steering", "done", "error", "interaction-protected")
    }
}
