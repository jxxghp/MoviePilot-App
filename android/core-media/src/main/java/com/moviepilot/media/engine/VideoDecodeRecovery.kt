package com.moviepilot.media.engine

/** 主线程上跟踪每条播放线路的首次视频输出及一次软解机会。 */
internal class VideoDecodeRecovery(private val allowSoftwareRetry: Boolean) {
    var rendered = false
        private set
    private var retried = false
    private var previousMs = -1L
    private var elapsedMs = 0L

    /** 换线路后重新尝试用户选择的解码模式。 */
    fun changeRoute() {
        retried = false
        rendered = false
        resetClock()
    }

    /** 暂停、拖动、等待 Surface 时不累计时钟。 */
    fun resetClock() {
        previousMs = -1
        elapsedMs = 0
    }

    /** 只计算连续前进的时间，忽略断点、跳转以及停顿。 */
    fun timedOut(positionMs: Long, outputReady: Boolean): Boolean {
        rendered = rendered || outputReady
        if (rendered) return false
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
