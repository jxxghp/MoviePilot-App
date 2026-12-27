package com.moviepilot.media.engine

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证 Android 手机和电视共用的解码恢复状态。 */
class VideoDecodeRecoveryTest {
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
