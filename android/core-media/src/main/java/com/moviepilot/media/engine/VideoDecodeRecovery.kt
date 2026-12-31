package com.moviepilot.media.engine

/** 手机与电视共用。每块画布单独确认出画，整条播放线路共享播放进度和一次软解机会。 */
internal class VideoDecodeRecovery(private val allowSoftwareRetry: Boolean) {
    /** 本线路曾经出画，重新解码时应从实时进度恢复。 */
    var rendered = false
        private set
    var surfaceReady = false
        private set
    var retried = false
        private set
    private var previousMs = -1L
    private var elapsedMs = 0L

    /** 换线路后重新尝试用户选择的解码模式。 */
    fun changeRoute() {
        retried = false
        rendered = false
        awaitSurfaceOutput()
    }

    /** 切换画布或在原线路重新载入时，旧画面不能说明新输出已经就绪。 */
    fun awaitSurfaceOutput() {
        surfaceReady = false
        resetClock()
    }

    /** 暂停、拖动、等待 Surface 时不累计时钟。 */
    fun resetClock() {
        previousMs = -1
        elapsedMs = 0
    }

    /** 只计算连续前进的时间，忽略断点、跳转以及停顿。 */
    fun timedOut(positionMs: Long, outputReady: Boolean): Boolean {
        if (outputReady) {
            surfaceReady = true
            rendered = true
        }
        if (surfaceReady) return false
        val delta = positionMs - previousMs
        elapsedMs = if (previousMs >= 0 && delta in 0..1000L) elapsedMs + delta else 0L
        previousMs = positionMs
        return elapsedMs >= 2000
    }

    /** 音频、强制软解和同一线路的第二次失败直接交还上层。 */
    fun claimRetry(): Boolean {
        if (!allowSoftwareRetry || retried) return false
        retried = true
        return true
    }
}

/** 仅在精确定位结束后短时监测视频输出，排除解码器为定位主动跳过的帧。 */
internal class SeekFrameMonitor {
    private var awaitingRestart = false
    private var startedMs = -1L
    private var sampleMs = 0L
    private var dropped = 0L
    private var slowWindows = 0

    /** 新一轮拖动取消上一轮采样，直到引擎确认恢复播放。 */
    fun seek() {
        cancel()
        awaitingRestart = true
    }

    /** 用实际恢复播放时的累计丢帧数作为起点，避免把跳转前的丢帧计入新位置。 */
    fun restart(nowMs: Long, droppedFrames: Long) {
        if (!awaitingRestart) return
        awaitingRestart = false
        startedMs = nowMs
        sampleMs = nowMs
        dropped = droppedFrames
    }

    /** 首次回填缓存可能发生在跳转尚未结束时，继续等待恢复事件后再建立基线。 */
    fun buffering() {
        if (!awaitingRestart) cancel()
    }

    /** 换源、暂停或画面表面销毁时退出监测。 */
    fun cancel() {
        awaitingRestart = false
        startedMs = -1L
        slowWindows = 0
    }

    /** 六秒内连续两次检测到每秒至少丢八帧才降级，单次尖峰和长时间停顿均不触发。 */
    fun needsSimplerRendering(nowMs: Long, droppedFrames: Long): Boolean {
        if (startedMs < 0) return false
        val elapsed = nowMs - sampleMs
        if (nowMs - startedMs > 6000L || elapsed > 1800L) {
            cancel()
            return false
        }
        if (elapsed < 750L) return false
        val delta = droppedFrames - dropped
        slowWindows = if (delta * 1000 >= 8 * elapsed) slowWindows + 1 else 0
        sampleMs = nowMs
        dropped = droppedFrames
        if (slowWindows < 2) return false
        cancel()
        return true
    }
}
