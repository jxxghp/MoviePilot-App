package com.moviepilot.media.engine

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证 Android 手机和电视共用的解码恢复状态。 */
class VideoDecodeRecoveryTest {
    /** 后台回收旧画布时保留当前断点，新画布没有出图必须仍能检测超时。 */
    @Test fun replacementSurfaceNeedsItsOwnFrame() {
        val state = VideoDecodeRecovery(true)
        assertFalse(state.timedOut(42_000, true))
        state.awaitSurfaceOutput()
        assertTrue(state.rendered)
        assertFalse(state.surfaceReady)
        assertFalse(state.timedOut(60_000, false))
        assertFalse(state.timedOut(61_000, false))
        assertTrue(state.timedOut(62_000, false))
        assertTrue(state.claimRetry())
        state.awaitSurfaceOutput()
        assertFalse(state.claimRetry())
        assertFalse(state.timedOut(62_100, true))
        assertTrue(state.surfaceReady)
        state.changeRoute()
        assertFalse(state.rendered)
        assertFalse(state.surfaceReady)
    }

    /** 断点和跳转不产生假超时，无视频输出时每条路由只允许一次软解。 */
    @Test fun retryOncePerRoute() {
        val state = VideoDecodeRecovery(true)
        for (time in listOf(100L, 65000L, 66000L)) assertFalse(state.timedOut(time, false))
        assertTrue(state.timedOut(67000, false))
        assertTrue(state.claimRetry())
        state.resetClock()
        assertFalse(state.claimRetry())
        state.changeRoute()
        assertTrue(state.claimRetry())
    }

    /** 已经出画、暂停和强制软解均不应反复触发恢复。 */
    @Test fun noFalseRecovery() {
        val state = VideoDecodeRecovery(false)
        assertFalse(state.claimRetry())
        assertFalse(state.timedOut(0, false))
        assertFalse(state.timedOut(1000, false))
        state.resetClock()
        assertFalse(state.timedOut(2000, false))
        assertFalse(state.timedOut(3000, true))
        assertFalse(state.timedOut(4000, false))
    }
}

/** 验证拖动后渲染负载判断不受原生计数器重置、缓冲或暂停干扰。 */
class SeekFrameMonitorTest {
    /** 首次起播与定位期间不计数，仅连续两个高丢帧窗口触发一次。 */
    @Test fun onlyCountsSustainedOutputDropsAfterRestart() {
        val monitor = SeekFrameMonitor()
        monitor.restart(0, 0)
        assertFalse(monitor.needsSimplerRendering(900, 20))
        assertFalse(monitor.needsSimplerRendering(1800, 40))
        monitor.seek()
        assertFalse(monitor.needsSimplerRendering(3000, 100))
        monitor.restart(4000, 100)
        assertFalse(monitor.needsSimplerRendering(4800, 110))
        assertTrue(monitor.needsSimplerRendering(5600, 120))
        assertFalse(monitor.needsSimplerRendering(6500, 136))
    }

    /** 定位阶段允许回填缓存，恢复后遇到卡网要停止判断，六秒后的负载与本次跳转无关。 */
    @Test fun handlesBufferingAndExpiry() {
        val monitor = SeekFrameMonitor()
        monitor.seek()
        monitor.buffering()
        monitor.restart(1000, 0)
        assertFalse(monitor.needsSimplerRendering(2000, 10))
        assertTrue(monitor.needsSimplerRendering(3000, 20))
        monitor.seek()
        monitor.restart(4000, 0)
        assertFalse(monitor.needsSimplerRendering(5000, 12))
        monitor.buffering()
        assertFalse(monitor.needsSimplerRendering(6000, 24))
        monitor.seek()
        monitor.restart(7000, 0)
        for (time in 8..13) assertFalse(monitor.needsSimplerRendering(time * 1000L, 0))
        assertFalse(monitor.needsSimplerRendering(14000, 12))
        assertFalse(monitor.needsSimplerRendering(15000, 24))
    }

    /** 单次丢帧尖峰、拖动重入、计数清零和长时间等待不得触发降级。 */
    @Test fun ignoresSpikesResetsAndStalls() {
        val monitor = SeekFrameMonitor()
        monitor.seek()
        monitor.restart(0, 33)
        assertFalse(monitor.needsSimplerRendering(800, 55))
        assertFalse(monitor.needsSimplerRendering(1600, 56))
        assertFalse(monitor.needsSimplerRendering(2400, 88))
        assertFalse(monitor.needsSimplerRendering(3200, 0))
        assertFalse(monitor.needsSimplerRendering(4000, 21))
        monitor.seek()
        monitor.restart(4300, 0)
        assertFalse(monitor.needsSimplerRendering(5200, 24))
        assertFalse(monitor.needsSimplerRendering(7800, 88))
        monitor.cancel()
        assertFalse(monitor.needsSimplerRendering(8600, 100))
    }
}
