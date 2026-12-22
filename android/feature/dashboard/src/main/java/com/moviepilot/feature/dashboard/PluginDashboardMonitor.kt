package com.moviepilot.feature.dashboard

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull

/**
 * 页面拥有的纯协程插件仪表盘控制器，不访问整页统计、元数据、持久缓存或认证资料。
 * S 由调用方传入仓库的 DashboardResourceSessionSnapshot；会话有效性也由仓库判断。
 * 公共方法须与 scope 在同一串行调度器调用（通常是主线程）；fetch 可自行切换网络调度器。
 * fetch 返回非空白正文才算成功，null/空白或异常表示失败；文档业务成功校验由 fetch 负责。
 * 每卡独立串行，整个实例（包括已取消但不合作的旧请求）最多四个在途请求。
 */
internal class PluginDashboardMonitor<S : Any>(
    private val scope: CoroutineScope,
    private val fetch: suspend (S, String) -> String?,
    private val isSessionCurrent: (S) -> Boolean,
    private val nowMs: () -> Long,
    private val requestTimeoutMs: Long = 15_000L,
    maxConcurrentRequests: Int = 4,
) {
    /** 页面目标只保存不透明会话和卡片标识；visible 必须代表实际选中页面。 */
    private data class Target<S>(
        val session: S?,
        val visible: Boolean,
        val foreground: Boolean,
        val enabledCardIds: Set<String>,
        val refreshRevision: Int,
    ) {
        val active: Boolean get() = session != null && visible && foreground
    }

    /** 锁跨刷新、删除重建和会话切换存活，阻止不合作旧请求与同标识新请求重叠。 */
    private class Slot {
        val mutex = Mutex()
        var sequence = 0L
        var job: Job? = null
    }

    private val mutableState = MutableStateFlow(PluginDashboardMonitorState<S>())
    /** 最后成功正文及逐卡新鲜度；只读快照同时带有用于缓存隔离的会话归属。 */
    val state: StateFlow<PluginDashboardMonitorState<S>> = mutableState.asStateFlow()
    private val slots = linkedMapOf<String, Slot>()
    private val permits: Semaphore
    private var target: Target<S>? = null
    private var metadataCardIds: Set<String>? = null
    private var epoch = 0L
    private var closed = false

    init {
        require(requestTimeoutMs > 0L)
        require(maxConcurrentRequests in 1..4)
        permits = Semaphore(maxConcurrentRequests)
    }

    /**
     * 相同目标不重启；仅 visible 且 foreground（Lifecycle RESUMED）时请求。
     * 初次启用、恢复可见/前台、切换会话和 refreshRevision 变化均立即刷新启用卡。
     * 关闭单卡只暂停并保留正文；只有 replaceMetadata 的完整成功快照才能删除卡片。
     * 传 null 会话会同步清空正文；同一用户重新登录也必须传入新的会话代次。
     */
    fun update(
        session: S?,
        visible: Boolean,
        foreground: Boolean,
        enabledCardIds: Set<String>,
        refreshRevision: Int = 0,
    ) {
        if (closed) return
        val next = Target(session, visible, foreground, enabledCardIds.toSet(), refreshRevision)
        val previous = target
        val changedSession = previous?.session != session
        target = next
        if (changedSession) {
            ++epoch
            stopAll()
            metadataCardIds = null
            mutableState.value = PluginDashboardMonitorState(session = session)
        }
        if (session == null || !isSessionCurrent(session)) {
            invalidateSession()
            return
        }
        if (previous == next && mutableState.value.session == session) return
        val enabled = enabledIds(next)
        mutableState.value = mutableState.value.copy(
            session = session,
            cards = mutableState.value.cards + enabled.filterNot(mutableState.value.cards::containsKey)
                .associateWith { PluginDashboardCardState() },
        )
        if (changedSession) {
            if (next.active) enabled.forEach { start(it, session) }
        } else if (previous?.active != next.active || previous?.refreshRevision != next.refreshRevision) {
            restartAll()
        } else {
            val previouslyEnabled = previous?.let(::enabledIds).orEmpty()
            (previouslyEnabled - enabled).forEach { stop(it) }
            if (next.active) (enabled - previouslyEnabled).forEach { start(it, session) }
        }
    }

    /**
     * 仅接收经过调用方确认成功的全量 meta；网络失败不要调用，成功空集合才表示全部删除。
     * 必须携带发起元数据请求时捕获的 refreshRevision，拒绝旧全页刷新删除新卡片。
     * enabledCardIds 可继续包含已删除标识，本方法会阻止其请求，直至后续完整 meta 重新加入。
     */
    fun replaceMetadata(session: S, cardIds: Set<String>, refreshRevision: Int = 0) {
        val current = target ?: return
        if (closed || current.session != session || current.refreshRevision != refreshRevision || !isSessionCurrent(session)) return
        val ids = cardIds.toSet()
        if (metadataCardIds == ids) return
        val previouslyEnabled = enabledIds(current)
        metadataCardIds = ids
        (mutableState.value.cards.keys - ids).forEach { stop(it) }
        mutableState.value = mutableState.value.copy(
            cards = ids.associateWith { mutableState.value.cards[it] ?: PluginDashboardCardState() },
        )
        if (current.active) (enabledIds(current) - previouslyEnabled).forEach { start(it, session) }
    }

    /**
     * 同会话初始缓存水合，不覆盖已经成功读取的正文，不复用缓存 loading/error/调度状态。
     * 可在首次 inactive update 后、激活前调用；未知成功时间保留 null，水合内容一律标为陈旧。
     * 缓存同步由外部收集 state 完成，写入时必须核验该快照的 session 仍为当前会话。
     */
    fun restore(session: S, cachedCards: Map<String, PluginDashboardCardState>) {
        if (closed || target?.session != session || mutableState.value.session != session || !isSessionCurrent(session)) return
        val cards = mutableState.value.cards.toMutableMap()
        cachedCards.forEach { (id, cached) ->
            val body = cached.body?.takeIf { it.isNotBlank() } ?: return@forEach
            if (metadataCardIds?.contains(id) == false || cards[id]?.body != null) return@forEach
            val previous = cards[id] ?: PluginDashboardCardState()
            cards[id] = previous.copy(
                body = body,
                updatedAtMs = cached.updatedAtMs,
                refreshIntervalMs = pluginDashboardRefreshIntervalMs(body),
                stale = true,
            )
        }
        mutableState.value = mutableState.value.copy(cards = cards)
    }

    /** 立即刷新所有启用卡并作废旧请求；隐藏/后台只标记陈旧，绝不越过生命周期门控。 */
    fun refreshAll() {
        if (closed) return
        restartAll()
    }

    /** 只重试指定启用卡，跳过其等待/退避并作废旧结果，不打断其他卡的请求或周期。 */
    fun retry(cardId: String) {
        val current = target ?: return
        val session = current.session ?: return
        if (closed || !current.active || cardId !in enabledIds(current)) return
        if (!isSessionCurrent(session)) {
            invalidateSession()
            return
        }
        start(cardId, session)
    }

    private fun enabledIds(value: Target<S>): Set<String> =
        metadataCardIds?.let(value.enabledCardIds::intersect) ?: value.enabledCardIds

    private fun restartAll() {
        ++epoch
        stopAll()
        val current = target ?: return
        val session = current.session ?: return
        if (!isSessionCurrent(session)) {
            invalidateSession()
            return
        }
        if (current.active) enabledIds(current).forEach { start(it, session) }
    }

    private fun stop(cardId: String) {
        slots[cardId]?.let {
            ++it.sequence
            it.job?.cancel()
            it.job = null
        }
        mutableState.value.cards[cardId]?.let { previous ->
            put(cardId, previous.copy(loading = false, stale = true))
        }
    }

    private fun stopAll() {
        slots.values.forEach {
            ++it.sequence
            it.job?.cancel()
            it.job = null
        }
        mutableState.value = mutableState.value.let { previous ->
            previous.copy(cards = previous.cards.mapValues { (_, card) -> card.copy(loading = false, stale = true) })
        }
    }

    private fun invalidateSession() {
        ++epoch
        stopAll()
        target = null
        metadataCardIds = null
        mutableState.value = PluginDashboardMonitorState()
    }

    private fun start(cardId: String, session: S) {
        stop(cardId)
        val slot = slots.getOrPut(cardId) { Slot() }
        val sequence = slot.sequence
        val ticket = epoch
        val previous = mutableState.value.cards[cardId] ?: PluginDashboardCardState()
        put(cardId, previous.copy(loading = true, stale = true))
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                while (accepts(ticket, session, cardId, slot, sequence)) {
                    val card = mutableState.value.cards[cardId] ?: return@launch
                    put(cardId, card.copy(loading = true, stale = true))
                    // 先取逐卡锁，再排队全局许可；旧的不合作请求始终占用原来的锁及许可。
                    val body = slot.mutex.withLock {
                        currentCoroutineContext().ensureActive()
                        if (!accepts(ticket, session, cardId, slot, sequence)) return@launch
                        permits.withPermit {
                            currentCoroutineContext().ensureActive()
                            if (!accepts(ticket, session, cardId, slot, sequence)) return@launch
                            try {
                                withTimeoutOrNull(requestTimeoutMs) { fetch(session, cardId) }
                            } catch (cancelled: CancellationException) {
                                throw cancelled
                            } catch (_: Exception) {
                                null
                            }
                        }
                    }
                    currentCoroutineContext().ensureActive()
                    if (!accepts(ticket, session, cardId, slot, sequence)) return@launch
                    val old = mutableState.value.cards[cardId] ?: return@launch
                    val completed = if (!body.isNullOrBlank()) {
                        PluginDashboardCardState(
                            body = body,
                            updatedAtMs = nowMs(),
                            stale = false,
                            refreshIntervalMs = pluginDashboardRefreshIntervalMs(body),
                        )
                    } else {
                        old.copy(
                            loading = false,
                            error = true,
                            stale = true,
                            consecutiveFailures = (old.consecutiveFailures + 1).coerceAtMost(32),
                        )
                    }
                    put(cardId, completed)
                    // 成功但未声明周期时不轮询；失败以至少 5 秒起指数退避，成功后恢复声明周期。
                    val waitMs = if (completed.error) {
                        failureDelay(completed.refreshIntervalMs, completed.consecutiveFailures)
                    } else completed.refreshIntervalMs ?: return@launch
                    delay(waitMs)
                }
            } finally {
                // 旧请求结束不能清掉新请求的 loading，也不能重新创建已被删除的卡。
                if (epoch == ticket && slot.sequence == sequence && mutableState.value.session == session) {
                    slot.job = null
                    mutableState.value.cards[cardId]?.takeIf { it.loading }?.let {
                        put(cardId, it.copy(loading = false, stale = true))
                    }
                }
            }
        }
        slot.job = job
        job.start()
    }

    private fun accepts(ticket: Long, session: S, cardId: String, slot: Slot, sequence: Long): Boolean {
        val current = target ?: return false
        if (closed || epoch != ticket || slot.sequence != sequence || current.session != session || !current.active ||
            cardId !in current.enabledCardIds || metadataCardIds?.contains(cardId) == false
        ) return false
        if (isSessionCurrent(session)) return true
        invalidateSession()
        return false
    }

    private fun put(cardId: String, value: PluginDashboardCardState) {
        mutableState.value = mutableState.value.let { it.copy(cards = it.cards + (cardId to value)) }
    }

    private fun failureDelay(intervalMs: Long?, failures: Int): Long {
        var waitMs = (intervalMs ?: 5_000L).coerceIn(5_000L, 86_400_000L)
        repeat((failures - 1).coerceIn(0, 15)) { waitMs = (waitMs * 2).coerceAtMost(86_400_000L) }
        return waitMs
    }

    /** 永久关闭本实例并取消等待/在途请求；保留最后成功内容，但之后的回调都不能重新启动。 */
    fun close() {
        if (closed) return
        closed = true
        ++epoch
        stopAll()
    }
}
