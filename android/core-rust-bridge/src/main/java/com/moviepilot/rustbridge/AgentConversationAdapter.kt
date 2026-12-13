package com.moviepilot.rustbridge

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
        if (sessionId != null) this.sessionId = sessionId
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
        val validated = AgentConversationCodec.validateEvent(type, value)
        // 显式空白身份不能在 identity 读取时降级成旧协议的省略字段。
        require("assistant_message_id" !in value || identity(value["assistant_message_id"]) != null) {
            "AGENT_INVALID_EVENT"
        }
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
                applySteering(value, user, state)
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
        if (canonical != sessionId && history.metadata["client_session_id"] != JsonPrimitive(sessionId)) {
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

    /** 按唯一消息身份整行替换。旧服务没有轮次回执，缺席的本地行独立保留，绝不按文本去重。 */
    private fun applyHistory(
        history: AgentConversationHistory, serverOnly: Boolean = false, canonical: String = sessionId,
    ): AgentConversationApplyResult {
        if (history.sessionId != canonical) return result("recoveryRequired")
        // 断流后服务端可能先返回空闲、稍后才写入历史。保留未确认轮次之前的上下文。
        if (!serverOnly && history.messages.isEmpty() && (history.isProcessing || unconfirmed.isNotEmpty())) {
            isProcessing = history.isProcessing
            return result("applied")
        }
        val previous = messages.associateBy { it.id }
        if (previous.size != messages.size) return result("recoveryRequired")
        val seen = mutableSetOf<String>()
        val uiIds = mutableSetOf<String>()
        val restored = history.messages.map { incoming ->
            if (!seen.add(incoming.id)) return result("recoveryRequired")
            val message = AgentConversationCodec.cloneMessage(incoming)
            previous[message.id]?.let {
                if (it.role != message.role) return result("recoveryRequired")
                message.uiId = it.uiId
            }
            if (!uiIds.add(message.uiId)) return result("recoveryRequired")
            message
        }
        val local = if (serverOnly) emptyList() else pendingRows().filter { it.id !in seen }
        if (local.any { !uiIds.add(it.uiId) }) return result("recoveryRequired")
        messages.clear()
        messages.addAll(restored)
        messages.addAll(local)
        unconfirmed.clear()
        local.mapTo(unconfirmed) { it.uiId }
        isProcessing = history.isProcessing
        return result("applied")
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
        } else {
            messages.add(assistant(state.currentAssistantId, clock()).also { it.id = wireId })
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
        messages.add(assistant(state.currentAssistantId, clock()))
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
    ): AgentConversationApplyResult {
        val steeringId = identity(value["message_id"]) ?: return result("recoveryRequired")
        val continuation = identity(value["continuation_message_id"]) ?: return result("recoveryRequired")
        if (messages.any { it.id == continuation }) return result("ignored")
        val old = currentIndex(value, state)
        if (old < 0) return result("recoveryRequired")
        val oldId = messages[old].uiId
        if (messages[old].status != "error") messages[old].status = "done"
        user.steeringMessageId = steeringId
        steeringUsers[steeringId]?.let { pendingId ->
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
        messages.addAll(relocated + 1, listOf(user, assistant(continuation, timestamp)))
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
