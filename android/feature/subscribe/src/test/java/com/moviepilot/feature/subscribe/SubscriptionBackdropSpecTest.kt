package com.moviepilot.feature.subscribe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 固定网页 v3 CSS 的原始色标，防止渐变方向、画窗基准及淡入时序回退为近似实现。 */
class SubscriptionBackdropSpecTest {
    /** 手机顶部与底部色标属于同一个完整画布，CSS 0deg 需要翻转坐标。 */
    @Test fun phoneUsesWebFullCanvasTopAndBottomStops() {
        assertEquals(16f / 9f, SubscriptionBackdropSpec.phoneAspectRatio, 0f)
        assertEquals(
            listOf(0f to 0.38f, 0.22f to 0.12f, 0.42f to 0f),
            SubscriptionBackdropSpec.mobileTop.map { it.position to it.alpha },
        )
        assertEquals(
            listOf(0.22f to 0f, 0.34f to 0.04f, 0.52f to 0.22f, 0.76f to 0.58f, 1f to 0.84f),
            SubscriptionBackdropSpec.mobileBottom.map { it.position to it.alpha },
        )
    }

    /** 左侧 18% 是不含剧照的底板；蒙版必须在右侧画窗局部而不是整卡上计算。 */
    @Test fun desktopHasSeparateImageMaskAndTonalShade() {
        assertEquals(0.18f, SubscriptionBackdropSpec.windowStart, 0f)
        assertEquals(
            listOf(0f to 0f, 0.05f to 0.10f, 0.10f to 0.32f, 0.15f to 0.60f, 0.20f to 0.84f, 0.25f to 0.96f, 0.30f to 1f),
            SubscriptionBackdropSpec.windowMask.map { it.position to it.alpha },
        )
        assertEquals(
            listOf(0f to 1f, 0.08f to 0.97f, 0.16f to 0.90f, 0.24f to 0.78f, 0.32f to 0.62f, 0.40f to 0.45f, 0.48f to 0.28f, 0.56f to 0.14f, 0.64f to 0.05f, 0.72f to 0f),
            SubscriptionBackdropSpec.windowShade.map { it.position to it.alpha },
        )
        assertTrue(SubscriptionBackdropSpec.windowMask.zipWithNext().all { (a, b) -> a.alpha <= b.alpha })
        assertTrue(SubscriptionBackdropSpec.windowShade.zipWithNext().all { (a, b) -> a.alpha >= b.alpha })
    }

    /** 桌面底部 0deg 60%/35%/透明渐变及右上 70×56 椭圆暗角不能反向或放大成整图圆晕。 */
    @Test fun desktopProtectsFooterAndTopRightWithoutDimmingWholePicture() {
        assertEquals(
            listOf(0.30f to 0f, 0.60f to 0.35f, 1f to 0.60f),
            SubscriptionBackdropSpec.windowBottom.map { it.position to it.alpha },
        )
        assertEquals(70f, SubscriptionBackdropSpec.cornerRadiusX, 0f)
        assertEquals(56f, SubscriptionBackdropSpec.cornerRadiusY, 0f)
        assertEquals(0.16f, SubscriptionBackdropSpec.toneLightness, 0f)
        assertEquals(280, SubscriptionBackdropSpec.fadeMillis)
    }

    /** 原生行卡增强暗影需单调递减且最右端保留可读性压暗，底部与右上角暗角范围应覆盖移动控件区。 */
    @Test fun nativeRowSpecRetainsRightEdgeReadabilityAndExpandedCornerScrim() {
        assertTrue(SubscriptionBackdropSpec.rowWindowShade.zipWithNext().all { (a, b) -> a.alpha >= b.alpha })
        assertTrue(SubscriptionBackdropSpec.rowWindowShade.last().position == 1f)
        assertTrue(SubscriptionBackdropSpec.rowWindowShade.last().alpha >= 0.20f)
        assertTrue(SubscriptionBackdropSpec.rowWindowBottom.last().alpha > SubscriptionBackdropSpec.windowBottom.last().alpha)
        assertTrue(SubscriptionBackdropSpec.rowCornerRadiusX > SubscriptionBackdropSpec.cornerRadiusX)
        assertTrue(SubscriptionBackdropSpec.rowCornerRadiusY > SubscriptionBackdropSpec.cornerRadiusY)
        assertTrue(SubscriptionBackdropSpec.rowFallbackBlurDp >= 12f)
    }
}
