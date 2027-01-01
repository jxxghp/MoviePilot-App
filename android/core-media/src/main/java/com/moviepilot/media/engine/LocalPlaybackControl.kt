package com.moviepilot.media.engine

import android.os.SystemClock
import com.moviepilot.rustbridge.LocalPlaybackLease
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** 视频、后台音频与电视共用的引擎级会话。所有状态迁移都在主线程执行。 */
class LocalPlaybackControl(
    private val lease: LocalPlaybackLease,
    position: () -> Long,
    terminate: (String?) -> Unit,
    private val now: () -> Long = SystemClock::elapsedRealtime,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main),
) {
    @Volatile
    private var positionProvider: () -> Long = position

    @Volatile
    private var terminateHandler: (String?) -> Unit = terminate

    private var deadline = lease.deadlineMs
    private var reason = lease.reason
    private var sequence = 0L
    private var paused = false
    private var started = false
    private var transition: Job? = null
    private var timer: Job? = null
    private var renewal: Job? = null

    /** 内核热切换时重绑进度读取器与终止回调，保留当前租约截止时间、续期任务和上报序号。 */
    fun rebind(position: () -> Long, terminate: (String?) -> Unit) {
        positionProvider = position
        terminateHandler = terminate
    }

    /** 在创建解码器之前校验，漏收通知也不能越过本机截止；已启动的会话级控制器直接复用活跃租约。 */
    fun start(): Boolean {
        if (!scope.isActive) return false
        if (deadline <= now()) {
            scope.launch { stop(reason) }
            return false
        }
        if (started) return true
        started = true
        schedule()
        scope.launch {
            while (isActive) {
                val receipt = lease.exchange(null, 0, 0)
                if (receipt?.state == "stopped") stop(receipt.reason)
                delay(250)
            }
        }
        return true
    }

    /** 计时任务不等待网络。恢复系统时也使用含休眠时间的时钟复核。 */
    private fun schedule() {
        timer?.cancel()
        timer = scope.launch {
            while (isActive && now() < deadline) delay((deadline - now()).coerceIn(1, 500))
            if (!paused) stop(reason)
        }
        renewal?.cancel()
        renewal = scope.launch {
            while (isActive && !paused) {
                delay(((deadline - now()) / 2).coerceIn(500, 5000))
                val sent = now()
                if (sent >= deadline) return@launch stop(reason)
                val serial = ++sequence
                val receipt = lease.exchange("renew", serial, positionProvider()) ?: continue
                if (!isActive || paused || serial != sequence) return@launch
                if (now() >= deadline || receipt.state != "playing" || receipt.remainingMs !in 1..15000L) {
                    return@launch stop(receipt.reason)
                }
                deadline = sent + receipt.remainingMs
                reason = receipt.reason
                if (deadline <= now()) return@launch stop(reason)
            }
        }
    }

    /** 暂停立即冻结授权，恢复前等待暂停回执。 */
    fun pause() {
        if (paused || !scope.isActive) return
        paused = true
        timer?.cancel()
        renewal?.cancel()
        val serial = ++sequence
        transition = scope.launch {
            val result = lease.exchange("pause", serial, positionProvider())
            if (result?.state != "paused") stop(result?.reason)
        }
    }

    /** 耳机、媒体中心、焦点恢复均需先获准才能解除底层播放器暂停。 */
    fun resume(play: () -> Unit) {
        if (!scope.isActive) return
        if (!paused) {
            if (deadline <= now()) stop(reason) else play()
            return
        }
        val prior = transition
        val serial = ++sequence
        transition = scope.launch {
            prior?.join()
            if (serial != sequence) return@launch
            val sent = now()
            val result = lease.exchange("resume", serial, positionProvider())
            if (!isActive || serial != sequence) return@launch
            if (result == null || result.state != "playing" || result.remainingMs !in 1..15000L ||
                sent + result.remainingMs <= now()) return@launch stop(result?.reason)
            paused = false
            deadline = sent + result.remainingMs
            reason = result.reason
            schedule()
            play()
        }
    }

    /** 不让授权终态触发加载失败后的换源重试。 */
    private fun stop(message: String?) {
        if (!scope.isActive) return
        close()
        terminateHandler(message)
    }

    /** 取消旧任务，最后一次结算不依赖播放器的协程生命周期。 */
    fun close() {
        if (!scope.isActive) return
        val finalPosition = positionProvider()
        val serial = ++sequence
        scope.cancel()
        CoroutineScope(Dispatchers.IO).launch { lease.exchange("stop", serial, finalPosition) }
    }
}
