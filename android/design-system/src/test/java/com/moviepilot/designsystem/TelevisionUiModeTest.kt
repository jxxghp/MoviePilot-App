package com.moviepilot.designsystem

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** TV 类型掩码不能把夜间标志、横屏手机或平板当作电视。 */
class TelevisionUiModeTest {
    /** TV 与日/夜模式组合仍识别正确。 */
    @Test fun televisionIgnoresNightModeBits() {
        assertTrue(isTelevisionUiMode(0x04))
        assertTrue(isTelevisionUiMode(0x14))
        assertTrue(isTelevisionUiMode(0x24))
    }

    /** 普通、桌面、车载和手表模式均不启用 TV 行为。 */
    @Test fun otherDevicesStayOnTheirOriginalInputPolicy() {
        for (mode in listOf(0x00, 0x01, 0x02, 0x03, 0x06, 0x21, 0x22, 0x23, 0x26)) {
            assertFalse(isTelevisionUiMode(mode))
        }
    }
}
