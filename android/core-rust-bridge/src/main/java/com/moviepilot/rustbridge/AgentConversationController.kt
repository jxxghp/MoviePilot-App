package com.moviepilot.rustbridge

import java.util.Collections
import java.math.BigDecimal
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.*

/** 只携带 HTTP 状态，失败提示不展示服务器的原始响应。 */
internal class AgentConversationHttpFailure(val status: Int) : IllegalStateException("智能助手请求失败 (HTTP $status)")

/** 仓库提供固定认证作用域的网络效果；控制器不持有令牌或复制 HTTP 实现。 */
interface AgentConversationService {
    /** 判断构造时认证归属仍然有效，同身份重登也必须使旧服务失效。 */
    fun isCurrentScope(): Boolean
    /** 仅用于判断会话归属，账号未知时不可续写明确标注归属的记录。 */
    fun accountId(): String? = null
    /** 记录当前账号最后建立的会话，显式新建时传 null 清除。 */
    fun rememberSession(sessionId: String?)
    /** 返回经过规范 codec 严格解码的完整会话详情。 */
    suspend fun history(sessionId: String): AgentConversationHistory
    /** 查询历史协商能力；默认服务实现保持旧协议，避免旧服务端被误判为版本 2。 */
    suspend fun historyVersion2Supported(): Boolean = false
    /** 显式创建或接续版本 2 历史实例；未实现时拒绝使用旧请求。 */
    suspend fun prepareVersion2History(sessionId: String, continueFrom: JsonObject? = null): AgentConversationHistory = error("不支持版本历史")
    /** 读取版本 2 历史及本次请求列出的输入回执。 */
    suspend fun version2History(sessionId: String, requestedTurnIds: List<String>): AgentConversationHistory = error("不支持版本历史")
    /** 保留完整业务回执，HTTP 成功不得替代选择事务校验。 */
    suspend fun callback(payload: JsonObject): JsonElement
    /** 合法 false 表示当前没有后台任务，业务拒绝或协议失败应抛出。 */
    suspend fun stop(sessionId: String): Boolean
    /** 每次收集只创建一个独立原生请求，响应头与 Rust 帧一并交付。 */
    fun stream(payload: JsonObject): Flow<NativeAgentSseFrame>
    /** 以版本 2 响应确认头创建流；未实现时禁止无确认头发送。 */
    fun version2Stream(payload: JsonObject): Flow<NativeAgentSseFrame> = error("不支持版本流")
}

/** 页面只观察呈现元信息；普通正文、工具和卡片仍只存在 adapter 中。 */
data class AgentConversationPresentation(
    val revision: Long = 0, val sessionId: String, val busy: Boolean = false,
    val loading: Boolean = false, val notice: String = "", val noticeIsError: Boolean = false,
    val pendingChoiceIds: Set<String> = emptySet(), val presentationEpoch: Long = 0,
    val attached: Boolean = false, val disposed: Boolean = false,
    val conversationEpoch: Long = 0, val sessionEstablished: Boolean = false,
    val backgroundStatusPending: Boolean = false,
    val unconfirmedStart: String? = null, val pendingSessions: List<String> = emptyList(),
    val pendingReceipts: Boolean = false,
    val historyRetryAvailable: Boolean = false, val readOnly: Boolean = false,
    val canContinueChannel: Boolean = false,
)

/** 请求只记录归属与网络任务，不保存第二份可写消息投影。 */
private class AgentConversationLiveRequest(
    val context: AgentConversationRunContext, val conversation: Long,
    val delivery: AgentChoiceDelivery?,
) {
    var job: Job? = null
    var channel: String = "main"
    var failed: Boolean = false
    var versioned: Boolean = false
}

/**
 * 规范会话的唯一串行 owner，所有同步命令由生产 Main 或测试注入的串行调度器调用。
 * 网络返回也进入同一 dispatcher；离页只撤销保护与回调资格，普通流继续。
 */
class AgentConversationController(
    private val service: AgentConversationService,
    val scopeId: String,
    initialSessionId: String,
    dispatcher: CoroutineDispatcher = Dispatchers.Main.immediate,
    restoringSavedSession: Boolean = false,
    private val awaitNextProcessingCheck: suspend () -> Unit = { delay(2_000) },
) {
    private val scope = CoroutineScope(SupervisorJob() + dispatcher)
    private val adapter = AgentConversationAdapter(scopeId, initialSessionId)
    private val callbacks = AgentConversationCallbacks(adapter)
    private val messageView: List<AgentConversationMessage> = Collections.unmodifiableList(adapter.messages)
    /** 普通消息直接读取唯一核心对象，调用方不得修改对象或其嵌套集合。 */
    val messages: List<AgentConversationMessage> get() = messageView
    /** 秘密仅存于独立内存通道，不进入普通历史、复制或朗读。 */
    val protectedDeliveries: List<AgentConversationProtectedDelivery> get() = adapter.protectedDeliveries
    /** 服务端 start 规范化后的当前会话身份。 */
    val sessionId: String get() = adapter.sessionId
    private val presentation = MutableStateFlow(AgentConversationPresentation(sessionId = initialSessionId))
    /** 呈现版本显式传递给 Compose 行，避免可变规范对象同引用导致跳过重绘。 */
    val state: StateFlow<AgentConversationPresentation> = presentation.asStateFlow()
    /** 未发送文字只驻留在本次认证的内存中，离页后可继续编辑。 */
    var draft: String = ""
        private set
    private var historyBehind = false
    private var disposed = false
    private var attached = false
    private var presentationEpoch = 0L
    private var presentationOwner = 0L
    private var conversation = 0L
    private var sessionEstablished = false
    private var contentRevision = 0L
    private var revision = 0L
    private var identity = 0L
    private var loading = false
    private var latestHistorySequence = 0L
    private var historyVersion2: Boolean? = null
    private val negotiation = Mutex()
    private val preparation = Mutex()
    private var newConversation = !restoringSavedSession
    private var receiptRetries = 0
    private var historyRetryAvailable = false
    private var historyJob: Job? = null
    private var processingJob: Job? = null
    private var processingQueryInFlight = false
    private var processingFlight = 0L
    private var processingCheckEpoch = 0L
    private var processingRecoveryNeeded = false
    private var backgroundStatusPending = false
    private val processingRetryNotice = "后台状态暂未确认，稍后将重试。"
    private var notice = ""
    private var noticeIsError = false
    private var originalChatId: JsonElement? = null
    private var readOnly = false
    private var channelSource: AgentConversationHistoryMetadata? = null

    /** 旧详情省略归属时兼容原行为，显式无主或他人的记录只允许浏览。 */
    private fun updateAccess(detail: AgentConversationHistory) {
        val owner = (detail.metadata["user_id"] as? JsonPrimitive)?.takeIf { it.isString }?.content
        val channel = (detail.metadata["channel"] as? JsonPrimitive)?.contentOrNull
        val external = !channel.isNullOrBlank() && channel != "WebAgent"
        readOnly = external || ("user_id" in detail.metadata && (owner.isNullOrBlank() || owner != service.accountId()))
        channelSource = detail.historyMetadata?.takeIf {
            external && detail.allowsChannelContinuation && !detail.isProcessing && detail.messages.isNotEmpty()
        }
    }
    private val live = mutableMapOf<String, AgentConversationLiveRequest>()
    private val choices = mutableMapOf<String, Pair<AgentConversationCallbackTransaction, Job?>>()
    private val interrupted = mutableMapOf<Pair<String, String>, AgentChoiceDelivery>()
    private val pendingStops = mutableMapOf<String, MutableSet<Long>>()
    private val parked = mutableMapOf<String, List<AgentConversationMessage>>()
    private var unconfirmedStart: String? = null
    private val sessionAliases = mutableMapOf<String, String>()

    /** 只判断认证及生命周期，不将旧对象重新绑定到当前实例。 */
    fun isCurrentScope(): Boolean = !disposed && service.isCurrentScope()

    /** 仅允许当前可见页面更新输入，旧页面退出时无需回写。 */
    fun updateDraft(text: String, epoch: Long) {
        if (isPresentationCurrent(epoch)) draft = text
    }

    /** 新展示先撤销旧展示资格，返回不可变 token 保护异步上传和页面退出。 */
    fun attachPresentation(): Long {
        if (!checkScope()) return presentationEpoch
        if (attached) revokePresentation()
        attached = true
        presentationEpoch++
        presentationOwner = presentationEpoch
        adapter.setProtectedPresentationActive(true)
        if ((historyBehind || adapter.hasPendingTurns) && !processingRecoveryNeeded) {
            receiptRetries = 0
            historyBehind = false
            requireProcessingRecovery()
        }
        changed()
        return presentationEpoch
    }

    /** 旧页面的退出不能撤销后打开页面；普通流不因有效离页停止。 */
    fun detachPresentation(token: Long) {
        if (!attached || token != presentationOwner) return
        revokePresentation()
        changed()
    }

    /** 上传和录音在每个等待返回后核对同一展示周期，换会话也会使 token 失效。 */
    fun isPresentationCurrent(token: Long): Boolean =
        isCurrentScope() && attached && token == presentationEpoch

    /** 会话代次跨越短暂后台保持有效；新建、切换、停止和注销使旧系统返回失效。 */
    fun isConversationCurrent(epoch: Long): Boolean = isCurrentScope() && conversation == epoch

    /** 跨线程认证撤销只排队清理，先 yield 避免在仓库认证锁内重入 Main。 */
    fun revokeScope() {
        scope.launch { yield(); dispose() }
    }

    /** 认证撤销清理所有私有状态，显式取消网络而不伪装为业务 done。 */
    fun dispose() {
        if (disposed) return
        disposed = true
        draft = ""
        cancelProcessingCheck()
        processingRecoveryNeeded = false; backgroundStatusPending = false
        conversation++
        cancelLocal(keepChoices = false)
        interrupted.clear()
        historyJob?.cancel(); historyJob = null
        adapter.invalidate()
        adapter.messages.clear()
        pendingStops.clear()
        sessionAliases.clear()
        parked.clear(); unconfirmedStart = null
        loading = false
        notice = ""; noticeIsError = false
        revokePresentation()
        changed()
        scope.cancel()
    }

    /** 同会话历史读取独立于 SSE，较早详情不得覆盖新消息或新读取。 */
    fun openSession(requestedId: String) = readSession(requestedId, false)

    /** 用户明确选择只看服务器，离页、读取失败或身份冲突都不丢弃本地消息。 */
    fun showServerHistory() {
        if (!attached || loading || live.isNotEmpty() || choices.isNotEmpty() ||
            (unconfirmedStart == null && !adapter.hasPendingTurns)) return
        readSession(sessionId, true)
    }

    /** 成功删除后清理对应的本地分支，防止下次切换时重新出现。 */
    fun forgetDeletedSession(id: String) {
        if (!checkScope()) return
        val target = resolveSession(id)
        parked.remove(id)
        parked.remove(target)
        interrupted.keys.removeAll { it.first == target }
        adapter.forgetHistory(target)
        if (target == sessionId) {
            conversation++
            cancelProcessingCheck()
            processingRecoveryNeeded = false
            backgroundStatusPending = false
            historyRetryAvailable = false
            cancelLocal(keepChoices = false)
            historyJob?.cancel(); historyJob = null; loading = false
            adapter.resumePending(emptyList())
            unconfirmedStart = null
        }
        changed()
    }

    /** 普通详情和明确放弃均通过同一套序号、归属及会话内容校验。 */
    private fun readSession(requestedId: String, serverOnly: Boolean, traditional: AgentChoiceDelivery? = null) {
        val expectedPresentation = presentationEpoch
        if (!checkScope() || requestedId.isBlank()) return
        val id = resolveSession(requestedId)
        if (id == sessionId && rejectDuringStop()) return
        if (id != sessionId) resetConversation(id)
        newConversation = false
        receiptRetries = 0
        cancelProcessingCheck()
        val expectedConversation = conversation
        val expectedContent = contentRevision
        val read = adapter.beginHistoryRead()
        latestHistorySequence = read.sequence
        historyJob?.cancel()
        loading = true; clearNotice(); changed()
        historyJob = scope.launch {
            try {
                val history = if (traditional == null) loadHistory(id) else
                    service.version2History(id, listOf(checkNotNull(traditional.turnId)))
                if (!accepts(expectedConversation) || read.sequence != latestHistorySequence) return@launch
                if ((serverOnly || traditional != null) && !isPresentationCurrent(expectedPresentation)) return@launch
                if (adapter.hasOpenRequests) {
                    setNotice("会话仍在更新，已保留当前消息。")
                } else if (expectedContent != contentRevision) {
                    // 切回会话后，旧停止回执也会使读取失效。此时正等待后台状态确认，不能宣称收到了新消息。
                    if (!backgroundStatusPending && notice.isEmpty()) setNotice("已保留当前会话的新消息。")
                } else if (traditional != null) {
                    checkTraditional(traditional, history, read)
                } else {
                    restoreHistory(history, read, serverOnly)
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) {
                if (accepts(expectedConversation) && read.sequence == latestHistorySequence) {
                    unconfirmedStart = adapter.pendingRows().firstOrNull()?.uiId
                    historyRetryAvailable = true
                    setNotice(historyError(failure), true)
                }
            } finally {
                if (accepts(expectedConversation) && read.sequence == latestHistorySequence) {
                    loading = false; changed()
                }
            }
        }
    }

    /** 只提交来源快照身份，迟到的结果不得覆盖其它会话。 */
    fun continueChannel() {
        val source = channelSource ?: return
        val account = service.accountId()?.takeIf { it.isNotBlank() } ?: return
        if (!checkScope() || !attached || loading || !readOnly || state.value.busy) return
        val origin = sessionId
        val expected = conversation
        val page = presentationEpoch
        val seed = "android-" + UUID.randomUUID()
        val reference = buildJsonObject {
            put("session_id", origin)
            put("display_epoch", source.displayEpoch)
            put("display_revision", source.displayRevision)
        }
        loading = true; clearNotice(); changed()
        historyJob = scope.launch {
            try {
                val detail = service.prepareVersion2History(seed, reference)
                currentCoroutineContext().ensureActive()
                if (!accepts(expected) || !isPresentationCurrent(page) || channelSource !== source) return@launch
                val target = detail.sessionId
                val meta = checkNotNull(detail.historyMetadata)
                check(target.startsWith("web-agent:$account:") && target != origin && resolveSession(target) == target &&
                    target !in parked && target !in adapter.otherPendingSessions() && meta.displayEpoch != source.displayEpoch &&
                    meta.turnReceipts.isEmpty() && !detail.isProcessing && detail.messages.isNotEmpty() &&
                    detail.metadata["client_session_id"] == JsonPrimitive(seed) && detail.metadata["user_id"] == JsonPrimitive(account) &&
                    detail.metadata["channel"] == JsonPrimitive("WebAgent") && (detail.metadata["original_chat_id"] ?: JsonNull) == JsonNull)
                historyJob = null
                resetConversation(target)
                newConversation = false
                restoreHistory(detail, adapter.beginHistoryRead())
                changed()
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                if (accepts(expected) && isPresentationCurrent(page)) {
                    historyRetryAvailable = true
                    setNotice("暂时无法接续此对话，请重新读取后重试。", true)
                }
            } finally {
                if (accepts(expected) && currentCoroutineContext().isActive) { loading = false; changed() }
            }
        }
    }

    /** 新建只切换本地会话归属，不根据历史列表推断意图或发送 display PUT。 */
    fun newSession(id: String) {
        if (!checkScope() || id.isBlank()) return
        resetConversation(resolveSession(id))
        service.rememberSession(null)
        newConversation = adapter.historyEpoch == null && adapter.pendingRows().isEmpty()
        changed()
    }

    /** 能力只对当前固定认证有效。并行首发共用成功结果，异常不缓存或猜测为旧版。 */
    private suspend fun versioned(): Boolean = negotiation.withLock {
        historyVersion2 ?: service.historyVersion2Supported().also { historyVersion2 = it }
    }

    /** 只读已有会话。缺失或冲突时不调用能创建新实例的准备接口。 */
    private suspend fun loadHistory(id: String): AgentConversationHistory {
        if (!versioned()) return service.history(id)
        currentCoroutineContext().ensureActive()
        val query = adapter.nextHistoryQuery()
        return service.version2History(id, query).also {
            check(it.historyMetadata?.turnReceipts?.map { receipt -> receipt.clientTurnId } == query)
        }
    }

    /** 只给未打开过历史的新会话准备一次，所有等待完成后重查归属，绝不重试业务 POST。 */
    private suspend fun streamRequest(request: AgentConversationLiveRequest, payload: JsonObject): Flow<NativeAgentSseFrame> {
        val enabled = versioned()
        currentCoroutineContext().ensureActive()
        if (!acceptsRequest(request)) throw CancellationException()
        if (!enabled) return service.stream(payload)
        return preparation.withLock {
            if (!acceptsRequest(request)) throw CancellationException()
            if (adapter.historyEpoch == null) {
                val seed = sessionId
                val detail = if (newConversation) service.prepareVersion2History(seed) else service.version2History(seed, emptyList())
                currentCoroutineContext().ensureActive()
                check(detail.historyMetadata?.version == 2 && detail.historyMetadata.turnReceipts.isEmpty())
                if (!acceptsRequest(request) || seed != sessionId) throw CancellationException()
                check(resolveSession(detail.sessionId) == detail.sessionId && adapter.acceptPreparation(detail))
                rememberAlias(seed, sessionId)
                updateAccess(detail)
                check(!readOnly)
                originalChatId = detail.metadata["original_chat_id"]
                newConversation = false
            }
            val retry = request.delivery?.turnId
            val id = retry ?: UUID.randomUUID().toString()
            val control = request.delivery == null && payload["text"]?.jsonPrimitive?.content in setOf("确认", "取消") &&
                listOf("images", "audio_refs", "files").all { (payload[it] as? JsonArray).isNullOrEmpty() }
            request.delivery?.let { check(it.epoch == adapter.historyEpoch && it.original.sessionId == sessionId && it.payload == payload) }
            adapter.bindVersionedTurn(request.context, id, control, request.delivery?.selectionId, retry != null)
            request.delivery?.turnId = id
            request.versioned = true
            contentRevision++
            changed()
            service.version2Stream(versionedPayload(payload, id))
        }
    }

    /** 回调与续流使用独立 UUID，且均固定为服务器已证明的规范会话与实例。 */
    private fun versionedPayload(payload: JsonObject, id: String) = JsonObject(payload + mapOf(
        "session_id" to JsonPrimitive(sessionId), "client_turn_id" to JsonPrimitive(id),
        "expected_display_epoch" to JsonPrimitive(checkNotNull(adapter.historyEpoch)),
    ))

    /** 删除及冲突保留本地分支，避免把读取失败伪装成空历史。 */
    private fun historyError(failure: Exception): String = when ((failure as? AgentConversationHttpFailure)?.status) {
        404 -> "会话已删除或不可访问。"
        else -> "会话记录加载失败，请重试。"
    }

    /** 普通发送强制当前会话与用户回显，接受后才允许页面清空草稿。 */
    fun send(payload: JsonObject, attachments: List<AgentConversationAttachment> = emptyList()): Boolean {
        if (!checkScope() || readOnly || !attached || loading || rejectDuringStop()) return false
        val clean = (payload["text"] as? JsonPrimitive)?.takeIf { it.isString }?.content?.trim()
        if (clean == null || clean.isEmpty() && attachments.isEmpty()) return false
        val userId = nextIdentity("user")
        val message: AgentConversationMessage
        val fixed: JsonObject
        try {
            validateSend(payload, attachments)
            val display = (payload["display_text"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: clean
            message = AgentConversationMessage(userId, role = "user", createdAt = System.currentTimeMillis().toDouble(),
                content = display, attachments = attachments.toMutableList())
            // 编码再解码避免把上传队列的可写对象直接放入唯一会话状态。
            val decoded = AgentConversationCodec.cloneMessage(message)
            message.attachments = decoded.attachments
            fixed = JsonObject(payload + mapOf("text" to JsonPrimitive(clean), "session_id" to JsonPrimitive(sessionId), "echo_user" to JsonPrimitive(true)))
        } catch (_: Exception) {
            setNotice("附件引用或发送内容无效，请重新选择后发送。", true); changed(); return false
        }
        adapter.messages.add(message)
        draft = ""
        historyBehind = false
        cancelProcessingCheck()
        sessionEstablished = true
        contentRevision++; clearNotice()
        launch(fixed, userId)
        return true
    }

    /** 只记录未收到业务终态的选择。已保存反馈不会因断流退回普通按钮。 */
    private fun rememberChoice(request: AgentConversationLiveRequest) {
        val delivery = request.delivery ?: return
        if (delivery.original.sessionId == sessionId && delivery.epoch == adapter.historyEpoch) {
            interrupted[sessionId to delivery.original.choiceId] = delivery
        }
    }

    /** 只有原会话原卡片能显示恢复入口。已准入或缺少幂等身份的传统命令只能查看记录。 */
    fun choiceRecovery(choiceId: String, messageUiId: String): AgentChoiceRecovery? {
        val delivery = interrupted[sessionId to choiceId] ?: return null
        if (!isCurrentScope() || delivery.epoch != adapter.historyEpoch || messages.none { row ->
                row.id == delivery.messageId && row.uiId == messageUiId && row.role == "assistant" &&
                    row.choices.any { it.id == choiceId }
            }) return null
        if (!callbacks.matches(delivery, messageUiId) || delivery.turnId?.let { !adapter.isUnbound(it) } == true ||
            (delivery.traditional && delivery.turnId == null)) return AgentChoiceRecovery.READ_ONLY
        return AgentChoiceRecovery.RECHECK
    }

    /** 由用户显式发起复查，现代按钮使用新回调身份，传统命令先核对原轮次。 */
    fun recoverChoice(choiceId: String, messageUiId: String): Boolean {
        if (!checkScope() || readOnly || !attached || loading || state.value.busy || live.isNotEmpty() || choices.isNotEmpty()) return false
        val delivery = interrupted[sessionId to choiceId] ?: return false
        when (choiceRecovery(choiceId, messageUiId)) {
            null -> return false
            AgentChoiceRecovery.READ_ONLY -> openSession(sessionId)
            AgentChoiceRecovery.RECHECK -> if (delivery.traditional) readSession(sessionId, false, delivery)
                else return submitChoice(callbacks.beginRecovery(delivery, messageUiId) ?: return false)
        }
        return true
    }

    /** 传统回调只翻译一次，核对成功且原轮次仍未知时，才按原参数和身份继续。 */
    private fun checkTraditional(delivery: AgentChoiceDelivery, history: AgentConversationHistory, read: AgentConversationHistoryContext) {
        val key = sessionId to delivery.original.choiceId
        val meta = checkNotNull(history.historyMetadata)
        val receipt = meta.turnReceipts.single()
        check(history.sessionId == sessionId && meta.displayEpoch == delivery.epoch &&
            receipt.clientTurnId == delivery.turnId && interrupted[key] === delivery)
        if (!restoreHistory(history, read)) {
            setNotice("会话记录暂时无法核对，未再次发送。", true)
            return
        }
        if (receipt !is AgentHistoryTurnReceipt.Unknown) return
        val row = messages.singleOrNull { it.id == delivery.messageId }
        if (history.isProcessing || row == null || !callbacks.matches(delivery, row.uiId) ||
            !adapter.isUnbound(receipt.clientTurnId)) {
            setNotice("暂时无法恢复，请核对会话记录。", true)
            return
        }
        clearNotice()
        interrupted.remove(key)
        launch(delivery.payload, "", delivery)
    }

    /** 只有当前展示的真实按钮可提交，只有首次成功效果会触发唯一续流。 */
    fun choose(
        choiceId: String, messageUiId: String, callbackData: String,
        originalMessageId: JsonElement? = null, originalChatId: JsonElement? = null,
    ): Boolean {
        if (!checkScope() || readOnly || !attached || loading || rejectDuringStop()) return false
        if ((sessionId to choiceId) in interrupted) return false
        val transaction = try { callbacks.begin(choiceId, messageUiId, callbackData,
            originalMessageId, originalChatId ?: this.originalChatId) } catch (_: Exception) { null } ?: return false
        return submitChoice(transaction)
    }

    /** 首次选择和复查共用完整回执校验，离页或换会话后不续发。 */
    private fun submitChoice(transaction: AgentConversationCallbackTransaction): Boolean {
        if (readOnly) return false
        val choiceId = transaction.choiceId
        val payload = callbacks.requestPayload(transaction) ?: return false
        cancelProcessingCheck()
        val expectedConversation = conversation
        val token = presentationEpoch
        choices[choiceId] = transaction to null
        clearNotice(); changed()
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                val enabled = versioned()
                val id = if (enabled) UUID.randomUUID().toString() else null
                currentCoroutineContext().ensureActive()
                if (!accepts(expectedConversation) || !isPresentationCurrent(token) || choices[choiceId]?.first !== transaction) return@launch
                if (enabled && adapter.historyEpoch == null) error("会话版本未准备，拒绝提交选择")
                val body = if (id == null) payload else versionedPayload(payload, id)
                id?.let(adapter::beginFeedback)
                val receipt = service.callback(body)
                if (!accepts(expectedConversation) || !isPresentationCurrent(token) || choices[choiceId]?.first !== transaction) return@launch
                val outcome = callbacks.applyEnvelope(receipt, transaction, id)
                if (outcome.kind != "rejected") id?.let(adapter::finishFeedback)
                when (outcome.kind) {
                    "followUp" -> {
                        contentRevision++
                        val delivery = checkNotNull(outcome.delivery)
                        interrupted.remove(sessionId to choiceId)
                        launch(delivery.payload, "", delivery)
                    }
                    "feedbackOnly" -> {
                        contentRevision++
                        interrupted.remove(sessionId to choiceId)
                        if (id != null || transaction.recovery != null) processingRecoveryNeeded = true
                        setNotice("该选择已经处理。")
                    }
                    "businessFailure" -> setNotice(outcome.message?.takeIf { it.isNotEmpty() } ?: "选择未被接受，请重试。", true)
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                if (accepts(expectedConversation) && choices[choiceId]?.first === transaction) {
                    if (historyVersion2 == true) {
                        processingRecoveryNeeded = true
                        setNotice("选择结果待确认，正在读取会话记录。", true)
                    } else setNotice("选择提交失败，请重试。", true)
                }
            } finally {
                if (choices[choiceId]?.first === transaction) {
                    choices.remove(choiceId); callbacks.cancel(transaction); changed()
                }
            }
        }
        choices[choiceId] = transaction to job
        job.start()
        return true
    }

    /** 先撤销本地接收再请求后台停止，在途登记按会话保留，不能切走返回绕过。 */
    fun stop() {
        if (!checkScope() || readOnly || pendingStops.containsKey(sessionId)) return
        historyBehind = false
        val target = sessionId
        val marker = ++identity
        cancelProcessingCheck()
        conversation++
        val expectedConversation = conversation
        pendingStops.getOrPut(target) { mutableSetOf() }.add(marker)
        val knownProcessing = adapter.isProcessing
        cancelLocal(); historyJob?.cancel(); historyJob = null; loading = false
        adapter.isProcessing = knownProcessing
        setNotice("本地接收已取消，正在请求停止后台任务。")
        changed()
        scope.launch {
            try {
                val stopped = service.stop(target)
                if (!accepts(expectedConversation) || sessionId != resolveSession(target) ||
                    pendingStops[resolveSession(target)]?.contains(marker) != true) return@launch
                cancelProcessingCheck(); contentRevision++
                if (stopped) {
                    adapter.isProcessing = false
                    processingRecoveryNeeded = adapter.hasPendingTurns
                    backgroundStatusPending = false
                    setNotice("已停止后台任务。")
                } else {
                    // false 仅表示没有活动 worker；必须重新读取最终历史后才能清除忙碌状态。
                    requireProcessingRecovery()
                    setNotice("当前没有可停止的后台任务，正在同步会话记录。")
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                if (accepts(expectedConversation) && sessionId == resolveSession(target) &&
                    pendingStops[resolveSession(target)]?.contains(marker) == true) {
                    cancelProcessingCheck(); contentRevision++
                    requireProcessingRecovery()
                    setNotice("停止请求失败，本地接收已取消，后台任务可能仍在运行。", true)
                }
            } finally {
                // 在途历史可证明新的规范身份；登记移动后仍由同一个停止效果领取清理。
                val resolvedTarget = resolveSession(target)
                val markers = pendingStops[resolvedTarget]
                if (markers?.remove(marker) == true) {
                    if (markers.isEmpty()) pendingStops.remove(resolvedTarget)
                    if (isCurrentScope() && sessionId == resolvedTarget) {
                        if (conversation != expectedConversation) {
                            // 只释放旧停止自己的 marker，新 A 代次须以全新详情确认后台结果。
                            cancelProcessingCheck(); contentRevision++
                            requireProcessingRecovery()
                        }
                        changed()
                    }
                }
            }
        }
    }

    /** 每个 HTTP 请求独立登记，ACK 尚未确认主流时不预建空助手气泡。 */
    private fun launch(payload: JsonObject, userUiId: String, delivery: AgentChoiceDelivery? = null) {
        val context = adapter.registerRequest(nextIdentity("run"), nextIdentity("assistant"), userUiId)
        val request = AgentConversationLiveRequest(context, conversation, delivery)
        live[context.runId] = request
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                streamRequest(request, payload).collect { frame -> receive(frame, request) }
                if (acceptsRequest(request)) {
                    if (adapter.isRequestOpen(context)) rememberChoice(request)
                    if (request.channel != "steering" && adapter.isRequestOpen(context)) requireProcessingRecovery()
                    showResult(adapter.finishRequest(context)); contentRevision++; changed()
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                if (acceptsRequest(request) && !request.failed) {
                    if (adapter.isRequestOpen(context)) rememberChoice(request)
                    val sent = historyVersion2 == false || request.versioned
                    if (sent && request.channel != "steering" && adapter.isRequestOpen(context)) requireProcessingRecovery()
                    if (!sent) unconfirmedStart = adapter.pendingRows().firstOrNull()?.uiId
                    val message = if (sent) "智能助手请求中断，请检查网络或服务端状态。" else "未能确认会话版本，消息未发送。"
                    adapter.failRequest(message, context)
                    setNotice(message, true)
                    contentRevision++; changed()
                }
            } finally {
                if (live[context.runId] === request) {
                    live.remove(context.runId)
                    if (request.versioned && adapter.hasPendingTurns) {
                        receiptRetries = 0
                        processingRecoveryNeeded = true
                    }
                    changed()
                }
            }
        }
        request.job = job
        changed()
        job.start()
    }

    /** 全帧预检后归约；外来身份仅提示恢复，坏结构才关闭所属请求，错误不泄露原文。 */
    private fun receive(frame: NativeAgentSseFrame, request: AgentConversationLiveRequest) {
        if (!acceptsRequest(request)) return
        try {
            if (request.versioned) check(frame.historyHeader == "2")
            val previousSession = sessionId
            val result = adapter.apply(frame.event.event, frame.event.data, frame.controlHeader, request.context)
            if (result.kind != "ignored" && result.kind != "recoveryRequired" && sessionId != previousSession) {
                rememberAlias(previousSession, sessionId)
            }
            if (result.kind == "recoveryRequired") {
                if (request.versioned) error("历史轮次归属冲突")
                setNotice("会话内容身份发生变化，请重新打开会话记录。", true)
                changed()
                return
            }
            if (frame.controlHeader?.equals("steering", ignoreCase = true) == true) request.channel = "steering"
            showResult(result)
            if (result.isError) {
                request.failed = true
                rememberChoice(request)
            }
            if (!adapter.isRequestOpen(request.context) && request.channel != "steering") adapter.isProcessing = false
            contentRevision++; changed()
        } catch (failure: Exception) {
            if (request.channel != "steering" && frame.controlHeader?.equals("steering", ignoreCase = true) != true) {
                requireProcessingRecovery()
            }
            if (!request.failed) {
                request.failed = true
                if (adapter.isRequestOpen(request.context)) rememberChoice(request)
                showResult(adapter.failRequest("智能助手响应格式无效，已停止接收本次回复。", request.context))
            }
            contentRevision++; changed()
            throw failure
        }
    }

    /** 仅解析服务端 start 或严格历史别名已证明的映射，不推断未知会话等价。 */
    private fun resolveSession(id: String): String {
        var current = id
        val visited = mutableSetOf<String>()
        while (visited.add(current)) current = sessionAliases[current] ?: return current
        return id
    }

    /** 已证明别名在本认证 Controller 内有效，停止登记必须指向同一后台会话。 */
    private fun rememberAlias(alias: String, canonical: String) {
        val target = resolveSession(canonical)
        if (alias == target) return
        sessionAliases[alias] = target
        val markers = pendingStops.remove(alias)
        if (markers != null) pendingStops.getOrPut(target) { mutableSetOf() }.addAll(markers)
        val pending = parked.remove(alias)
        if (pending != null && target != sessionId) {
            val merged = parked[target].orEmpty().toMutableList()
            val seen = merged.mapTo(mutableSetOf()) { it.uiId }
            pending.filter { seen.add(it.uiId) }.forEach(merged::add)
            parked[target] = merged
        }
    }

    /** 切会话清空旧普通状态，保留按会话记录的在途停止请求。 */
    private fun resetConversation(id: String) {
        cancelProcessingCheck()
        draft = ""
        historyBehind = false
        processingRecoveryNeeded = false; backgroundStatusPending = false
        historyRetryAvailable = false
        receiptRetries = 0
        conversation++
        sessionEstablished = false
        cancelLocal(); historyJob?.cancel(); historyJob = null
        adapter.pendingRows().takeIf { it.isNotEmpty() }?.let { parked[sessionId] = it }
        adapter.invalidate(id)
        adapter.resumePending(parked.remove(id).orEmpty())
        unconfirmedStart = adapter.messages.firstOrNull()?.uiId
        readOnly = false
        channelSource = null
        originalChatId = null; loading = false; clearNotice(); contentRevision++
        // 页面本身若仍可见则保留 owner，但旧上传与录音 epoch 必须失效。
        val wasAttached = attached
        revokePresentation()
        attached = wasAttached
        adapter.setProtectedPresentationActive(wasAttached)
    }

    /** 撤销核心归属后取消每个传输，避免取消回程重新写入会话。 */
    private fun cancelLocal(keepChoices: Boolean = true) {
        if (keepChoices) live.values.filter { adapter.isRequestOpen(it.context) }.forEach(::rememberChoice)
        adapter.cancelRequests()
        cancelChoices()
        live.values.toList().forEach { it.job?.cancel() }
        live.clear()
    }

    /** 取消未领取回调，旧事务 finally 不得清除新事务。 */
    private fun cancelChoices() {
        val old = choices.values.toList()
        choices.clear()
        old.forEach { (transaction, job) -> callbacks.cancel(transaction); job?.cancel() }
    }

    /** 撤销保护和回调展示资格，不影响普通流。 */
    private fun revokePresentation() {
        cancelProcessingCheck()
        attached = false; presentationEpoch++
        adapter.setProtectedPresentationActive(false)
        cancelChoices()
    }

    /** 在每个命令与网络提交点检查固定认证作用域，旧对象立即清私有状态。 */
    private fun checkScope(): Boolean {
        if (isCurrentScope()) return true
        dispose(); return false
    }

    /** 会话序号与认证归属共同拒绝迟到详情和回执。 */
    private fun accepts(expectedConversation: Long): Boolean = checkScope() && conversation == expectedConversation

    /** HTTP 生命周期归属独立于业务 done；结束后到达的网络失败仍有明确反馈。 */
    private fun acceptsRequest(request: AgentConversationLiveRequest): Boolean =
        accepts(request.conversation) && live[request.context.runId] === request

    /** 在途停止门禁明确反馈，页面保留尚未接受的草稿。 */
    private fun rejectDuringStop(): Boolean {
        if (!pendingStops.containsKey(sessionId)) return false
        setNotice("正在停止后台任务，请稍后再发送。"); changed(); return true
    }

    /** 只展示规范归约器的脱敏反馈，不复制原始事件 JSON。 */
    private fun showResult(result: AgentConversationApplyResult) {
        result.message?.let { setNotice(it, result.isError) }
    }

    /** 设置明确业务反馈及错误外观。 */
    private fun setNotice(value: String, isError: Boolean = false) { notice = value; noticeIsError = isError }

    /** 新操作不保留已过期的错误横幅。 */
    private fun clearNotice() { notice = ""; noticeIsError = false }

    /** 发布不可变呈现元信息，普通消息继续保持同一核心对象。 */
    private fun changed() {
        val previous = presentation.value
        if (!disposed && sessionEstablished && (!previous.sessionEstablished || previous.sessionId != sessionId)) {
            service.rememberSession(sessionId)
        }
        presentation.value = AgentConversationPresentation(++revision, sessionId,
            !readOnly && (pendingStops.containsKey(sessionId) || adapter.hasOpenRequests || adapter.isProcessing || processingRecoveryNeeded),
            loading, notice, noticeIsError, choices.keys.toSet(), presentationEpoch, attached, disposed,
            conversation, sessionEstablished, backgroundStatusPending, unconfirmedStart,
            (parked.keys + adapter.otherPendingSessions() + interrupted.keys.map { it.first }.filter { it != sessionId }).toList(),
            adapter.hasPendingTurns, historyRetryAvailable, readOnly, channelSource != null)
        scheduleProcessingRecovery()
    }

    /** 手动与静默读取共用严格身份、别名和唯一历史提交，失败不伪装成空闲。 */
    private fun restoreHistory(
        history: AgentConversationHistory, read: AgentConversationHistoryContext, serverOnly: Boolean = false,
        automatic: Boolean = false,
    ): Boolean {
        val canonical = resolveSession(history.sessionId)
        // 仅用旧前缀判断是否需要再读一次。消息确认与合并仍由适配器按唯一 ID 执行。
        val oldPrefix = history.historyMetadata == null && automatic && !history.isProcessing && history.messages.size < messages.size &&
            history.messages.indices.all { index ->
                val incoming = history.messages[index]
                val local = messages[index]
                incoming.id == local.id && incoming.role == local.role && incoming.content == local.content
            }
        val result = adapter.restoreHistory(history, read, serverOnly, canonical)
        if (result.kind == "ignored" && history.historyMetadata != null && automatic && ++receiptRetries >= 4) {
            stopReceiptChecks()
        }
        if (result.kind != "ignored") unconfirmedStart = adapter.pendingRows().firstOrNull()?.uiId
        if (result.kind == "recoveryRequired") {
            if (history.historyMetadata != null) stopReceiptChecks()
            else setNotice("会话记录加载失败，请重试。", true)
        } else if (result.kind != "ignored") {
            // 已提交的运行中快照打断连续失败。空闲但未提交的回执仍沿用原来的次数上限。
            if (history.isProcessing || !adapter.hasPendingTurns) receiptRetries = 0
            historyRetryAvailable = false
            if (notice == processingRetryNotice) clearNotice()
            val committed = history.historyMetadata?.turnReceipts.orEmpty().filterIsInstance<AgentHistoryTurnReceipt.Committed>()
            interrupted.entries.removeAll { (key, delivery) ->
                key.first == sessionId && (serverOnly || committed.any { it.clientTurnId == delivery.turnId })
            }
            (history.metadata["client_session_id"] as? JsonPrimitive)?.takeIf { it.isString && it.content.isNotBlank() }
                ?.content?.let { alias ->
                    if (alias !in parked && alias !in adapter.otherPendingSessions() && resolveSession(alias) == alias) {
                        rememberAlias(alias, sessionId)
                    }
                }
            updateAccess(history)
            originalChatId = history.metadata["original_chat_id"]
            sessionEstablished = true
            // 首次空闲但历史滞后，再等一个轮询间隔。仍未落盘则保留本地正文，下次展示再查。
            val behind = oldPrefix && unconfirmedStart != null
            val retryOnce = behind && !historyBehind
            historyBehind = behind
            processingRecoveryNeeded = history.isProcessing || retryOnce
            backgroundStatusPending = retryOnce
            if (adapter.hasPendingTurns && !history.isProcessing) {
                if (result.historyFeedback == "receipt_unknown" || ++receiptRetries >= 4) {
                    stopReceiptChecks()
                } else processingRecoveryNeeded = true
            }
            if (!history.isProcessing && !behind && !adapter.hasPendingTurns && notice == "当前没有可停止的后台任务，正在同步会话记录。") {
                setNotice("会话记录已同步，当前没有后台任务。")
            }
            contentRevision++
        }
        return result.kind == "applied"
    }

    /** 回执检查结束时保留输入，只有实际读取失败才提供重试入口。 */
    private fun stopReceiptChecks(readError: String? = null) {
        historyRetryAvailable = readError != null
        processingRecoveryNeeded = false
        backgroundStatusPending = false
        adapter.isProcessing = false
        unconfirmedStart = adapter.pendingRows().firstOrNull()?.uiId
        if (readError != null) setNotice(readError, true)
        else if (notice == processingRetryNotice) clearNotice()
    }

    /** 本地失败只代表后台未知，保留最后权威 processing 与部分正文。 */
    private fun requireProcessingRecovery() {
        processingRecoveryNeeded = true
        backgroundStatusPending = true
    }

    /** 撤销计时和旧结果资格；旧 finally 不能清理新恢复任务。 */
    private fun cancelProcessingCheck() {
        processingCheckEpoch++
        // REST 取消协程不等于 socket 已结束；在途 GET 保留唯一 flight 到真实返回，仅撤销提交资格。
        if (!processingQueryInFlight) processingJob?.cancel()
    }

    /** 活动流、选择、读取与停止都优先，静默历史只能在唯一状态稳定时恢复。 */
    private fun canCheckProcessing(): Boolean = isCurrentScope() && !readOnly && attached && processingRecoveryNeeded &&
        !loading && choices.isEmpty() && live.isEmpty() && !adapter.hasOpenRequests && !pendingStops.containsKey(sessionId)

    /** 单任务首次立即确认，true 或失败后再等待；所有提交核对完整读取与内容归属。 */
    private fun scheduleProcessingRecovery() {
        if (processingJob != null || !canCheckProcessing()) return
        val epoch = processingCheckEpoch
        val flight = ++processingFlight
        val expectedConversation = conversation
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                while (epoch == processingCheckEpoch && accepts(expectedConversation) && canCheckProcessing()) {
                    val expectedSession = sessionId
                    val expectedContent = contentRevision
                    val read = adapter.beginHistoryRead()
                    latestHistorySequence = read.sequence
                    try {
                        val history = try {
                            processingQueryInFlight = true
                            loadHistory(expectedSession)
                        } finally { processingQueryInFlight = false }
                        if (epoch != processingCheckEpoch || !accepts(expectedConversation) ||
                            expectedSession != sessionId || read.sequence != latestHistorySequence ||
                            expectedContent != contentRevision || !canCheckProcessing()) return@launch
                        restoreHistory(history, read, automatic = true)
                    } catch (cancelled: CancellationException) { throw cancelled }
                    catch (failure: Exception) {
                        if (epoch != processingCheckEpoch || !accepts(expectedConversation) ||
                            expectedSession != sessionId || read.sequence != latestHistorySequence ||
                            expectedContent != contentRevision || !canCheckProcessing()) return@launch
                        val status = (failure as? AgentConversationHttpFailure)?.status
                        val permanent = status != null && status in 400..499 && status != 408 && status != 429
                        if (permanent || ++receiptRetries >= 4) {
                            stopReceiptChecks(if (adapter.hasPendingTurns) null else historyError(failure))
                        } else {
                            backgroundStatusPending = true
                            if (!adapter.hasPendingTurns && notice.isEmpty()) setNotice(processingRetryNotice, true)
                        }
                    }
                    if (epoch != processingCheckEpoch || !accepts(expectedConversation)) return@launch
                    changed()
                    if (!canCheckProcessing()) return@launch
                    awaitNextProcessingCheck()
                }
            } finally {
                if (flight == processingFlight) {
                    processingJob = null
                    // 先让撤销查询的同步发送/切换命令完成，再决定是否有新的静默恢复资格。
                    scope.launch { yield(); scheduleProcessingRecovery() }
                }
            }
        }
        processingJob = job
        job.start()
    }

    /** 单调序号保证同一毫秒内消息、请求与运行拥有不同身份。 */
    private fun nextIdentity(kind: String): String = "android-agent-$kind-${System.currentTimeMillis()}-${identity++}"

    /** 校验普通发送最小字段和引用分组，不能借 payload 绕过上传或 origin 类型合同。 */
    private fun validateSend(payload: JsonObject, attachments: List<AgentConversationAttachment>) {
        require(payload.keys.all { it in setOf("text", "display_text", "session_id", "images", "audio_refs", "files", "echo_user", "original_message_id", "original_chat_id", "choice_selection") })
        payload["display_text"]?.let { require(it is JsonNull || it is JsonPrimitive && it.isString) }
        listOf("images", "audio_refs").forEach { key -> payload[key]?.let { value ->
            require(value is JsonNull || value is JsonArray && value.all { it is JsonPrimitive && it.isString && it.content.isNotEmpty() })
        } }
        payload["files"]?.let { value ->
            require(value is JsonNull || value is JsonArray)
            if (value is JsonArray) value.forEach { file ->
                require(file is JsonObject && file.keys.all { it in setOf("ref", "name", "mime_type", "size", "local_path", "status") })
                val row = file as JsonObject
                require(row["ref"] is JsonPrimitive && row.getValue("ref").jsonPrimitive.isString && row.getValue("ref").jsonPrimitive.content.isNotEmpty())
                listOf("name", "mime_type", "local_path", "status").forEach { key -> row[key]?.let { require(it is JsonNull || it is JsonPrimitive && it.isString) } }
                row["size"]?.takeUnless { it is JsonNull }?.let { size ->
                    require(size is JsonPrimitive && !size.isString)
                    val integer = BigDecimal((size as JsonPrimitive).content).longValueExact()
                    require(integer in 0..33_554_432L)
                }
            }
        }
        attachments.forEach { item ->
            require(item.kind in setOf("image", "audio", "file") && !item.ref.isNullOrEmpty())
            require(item.size != null && item.size!! in 1..33_554_432L)
            require(item.sha256?.matches(Regex("[a-fA-F0-9]{64}")) == true)
            require(item.status == "ready")
        }
        // 原始来源保留 JSON 类型；完整回调续流由 callbacks 自己构造，不走此普通发送入口。
        listOf("original_message_id", "original_chat_id").forEach { key -> payload[key]?.let { value ->
            require(value is JsonNull || value is JsonPrimitive)
            if (value !is JsonNull && !value.isString) BigDecimal(value.content).toBigIntegerExact()
        } }
        payload["choice_selection"]?.takeUnless { it is JsonNull }?.let { AgentConversationCodec.selection(it) }
    }
}
