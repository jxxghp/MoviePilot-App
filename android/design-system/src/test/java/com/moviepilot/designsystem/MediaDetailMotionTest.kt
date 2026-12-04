package com.moviepilot.designsystem

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证详情页与发现页头图上滑放大曲线及顶部快速下滑退场阈值判定。 */
class MediaDetailMotionTest {
    @Test
    fun scrollUpScaleAtRestAndInvalidInputsRemainsIdentity() {
        assertEquals(1f, MediaDetailHeroMotion.scrollUpScale(0f, 520f), 0.0001f)
        assertEquals(1f, MediaDetailHeroMotion.scrollUpScale(-40f, 520f), 0.0001f)
        assertEquals(1f, MediaDetailHeroMotion.scrollUpScale(120f, 0f), 0.0001f)
        assertEquals(1f, MediaDetailHeroMotion.scrollUpScale(120f, 520f, reduceMotion = true), 0.0001f)
    }

    @Test
    fun scrollUpScaleIncreasesSmoothlyAndClampsToMaxDelta() {
        val early = MediaDetailHeroMotion.scrollUpScale(60f, 500f)
        val mid = MediaDetailHeroMotion.scrollUpScale(170f, 500f)
        val deep = MediaDetailHeroMotion.scrollUpScale(600f, 500f)

        assertTrue(early > 1.01f)
        assertTrue(mid > early)
        assertEquals(1f + MediaDetailHeroMotion.MAX_SCROLL_UP_SCALE_DELTA, deep, 0.0001f)
    }

    @Test
    fun verticalSwipeDismissRecognizesFastFlickAndDeepDrag() {
        assertFalse(MediaDetailHeroMotion.shouldDismissVerticalSwipe(18f, 300f, 900f))
        assertTrue(MediaDetailHeroMotion.shouldDismissVerticalSwipe(24f, 1150f, 900f))
        assertTrue(MediaDetailHeroMotion.shouldDismissVerticalSwipe(6f, 1750f, 900f))
        assertTrue(MediaDetailHeroMotion.shouldDismissVerticalSwipe(150f, 0f, 900f))
    }
}
