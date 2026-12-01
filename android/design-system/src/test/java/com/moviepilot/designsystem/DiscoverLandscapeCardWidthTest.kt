package com.moviepilot.designsystem

import org.junit.Assert.assertEquals
import org.junit.Test

/** 验证发现页横向 16:9 封面在窄屏、平板与宽屏断点下共享同一尺寸映射。 */
class DiscoverLandscapeCardWidthTest {
    @Test
    fun compactAndPhoneWidthsUse238Dp() {
        assertEquals(238, AdaptiveDeviceLayout.discoverLandscapeCardWidthDp(360))
        assertEquals(238, AdaptiveDeviceLayout.discoverLandscapeCardWidthDp(412))
        assertEquals(238, AdaptiveDeviceLayout.discoverLandscapeCardWidthDp(679))
    }

    @Test
    fun mediumAndWideWidthsScaleConsistently() {
        assertEquals(288, AdaptiveDeviceLayout.discoverLandscapeCardWidthDp(680))
        assertEquals(288, AdaptiveDeviceLayout.discoverLandscapeCardWidthDp(959))
        assertEquals(316, AdaptiveDeviceLayout.discoverLandscapeCardWidthDp(960))
        assertEquals(316, AdaptiveDeviceLayout.discoverLandscapeCardWidthDp(1280))
    }
}
