package com.moviepilot.feature.dashboard

import com.moviepilot.rustbridge.DashboardResourceUsageResult
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

/** 单个指标保留最后成功读数；失败和暂停只改变新鲜度，不补零。 */
internal data class DashboardResourceReading(
    val value: Double? = null,
    val updatedAtMs: Long? = null,
    val stale: Boolean = true,
    val failed: Boolean = false,
)

/** CPU 与内存分别记录成功/失败，不因另一指标读取失败而丢弃有效结果。 */
internal data class DashboardResourceMonitorState(
    val cpu: DashboardResourceReading = DashboardResourceReading(),
    val memory: DashboardResourceReading = DashboardResourceReading(),
)

/**
 * 页面拥有的轻量采样器；update/close 由主线程生命周期回调串行调用。
 * 不持有 Activity，不取消外部 scope，不访问整页或持久缓存。
 */
internal class DashboardResourceMonitor<S>(
    private val scope: CoroutineScope,
    private val fetch: suspend (S, Boolean, Boolean) -> DashboardResourceUsageResult,
    private val isSessionCurrent: (S) -> Boolean,
    private val nowMs: () -> Long,
    private val intervalMs: Long = 3_000L,
    private val requestTimeoutMs: Long = 7_000L,
) {
    private data class Target<S>(
        val session: S?, val visible: Boolean, val foreground: Boolean,
        val includeCpu: Boolean, val includeMemory: Boolean, val refreshRevision: Int,
    ) {
        val active: Boolean get() = session != null && visible && foreground && (includeCpu || includeMemory)
    }

    private val mutableReadings = MutableStateFlow(DashboardResourceMonitorState())
    /** 页面只读的最后成功采样及新鲜度。 */
    val readings: StateFlow<DashboardResourceMonitorState> = mutableReadings.asStateFlow()
    private val requestMutex = Mutex()
    private var target: Target<S>? = null
    private var epoch = 0L
    private var job: Job? = null
    private var closed = false

    init {
        require(intervalMs > 0L && requestTimeoutMs > 0L)
    }

    /** 相同目标不重启；离页/后台同步取消，恢复、切换模块或下拉刷新立即补采样。 */
    fun update(
        session: S?, visible: Boolean, foreground: Boolean,
        includeCpu: Boolean, includeMemory: Boolean, refreshRevision: Int = 0,
    ) {
        if (closed) return
        val next = Target(session, visible, foreground, includeCpu, includeMemory, refreshRevision)
        if (target == next) return
        val changedSession = target?.session != session
        target = next
        val ticket = ++epoch
        job?.cancel()
        job = null
        mutableReadings.value = if (changedSession) DashboardResourceMonitorState() else {
            mutableReadings.value.let { it.copy(cpu = it.cpu.copy(stale = true), memory = it.memory.copy(stale = true)) }
        }
        val expected = session ?: return
        if (!next.active || !isSessionCurrent(expected)) return
        job = scope.launch {
            while (accepts(ticket, expected)) {
                // 跨目标取消后仍串行等旧轮释放，避免不合作的迟到请求与新轮重叠。
                val result = requestMutex.withLock {
                    currentCoroutineContext().ensureActive()
                    if (!accepts(ticket, expected)) return@launch
                    try {
                        withTimeoutOrNull(requestTimeoutMs) {
                            fetch(expected, next.includeCpu, next.includeMemory)
                        } ?: DashboardResourceUsageResult()
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (_: Exception) {
                        DashboardResourceUsageResult()
                    }
                }
                currentCoroutineContext().ensureActive()
                if (!accepts(ticket, expected)) return@launch
                val at = nowMs()
                val previous = mutableReadings.value
                mutableReadings.value = previous.copy(
                    cpu = if (next.includeCpu) previous.cpu.complete(result.cpuPercent, at) else previous.cpu,
                    memory = if (next.includeMemory) previous.memory.complete(result.memoryPercent, at) else previous.memory,
                )
                delay(intervalMs)
            }
        }
    }

    private fun accepts(ticket: Long, expected: S): Boolean =
        !closed && epoch == ticket && target?.active == true && isSessionCurrent(expected)

    private fun DashboardResourceReading.complete(value: Double?, at: Long): DashboardResourceReading =
        if (value != null && value.isFinite() && value in 0.0..100.0) {
            DashboardResourceReading(value = value, updatedAtMs = at, stale = false, failed = false)
        } else copy(stale = true, failed = true)

    /** 永久关闭本实例；后到的生命周期解绑事件也不能重新启动轮询。 */
    fun close() {
        if (closed) return
        closed = true
        ++epoch
        job?.cancel()
        job = null
        mutableReadings.value = mutableReadings.value.let {
            it.copy(cpu = it.cpu.copy(stale = true), memory = it.memory.copy(stale = true))
        }
    }
}
