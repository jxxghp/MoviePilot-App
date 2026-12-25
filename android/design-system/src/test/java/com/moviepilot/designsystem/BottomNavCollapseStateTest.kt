package com.moviepilot.designsystem

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证底部导航滚动折叠状态机的迟滞阈值、不可滚动保护与回滚/顶边展开行为。 */
class BottomNavCollapseStateTest {
    @Test
    fun collapsesAfterThresholdAndExpandsOnReverseScroll() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 36f)

        // 低于阈值时保持展开
        assertFalse(state.onVerticalScroll(consumedY = -30f, availableY = 0f, currentlyCollapsed = false))
        // 超过阈值后折叠
        assertTrue(state.onVerticalScroll(consumedY = -30f, availableY = 0f, currentlyCollapsed = false))

        // 小幅回滚不立即展开
        assertTrue(state.onVerticalScroll(consumedY = 20f, availableY = 0f, currentlyCollapsed = true))
        // 累积超过展开阈值后恢复
        assertFalse(state.onVerticalScroll(consumedY = 20f, availableY = 0f, currentlyCollapsed = true))
    }

    @Test
    fun ignoresNonScrollableShortPageAndExpandsAtTopEdge() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 36f)

        // 短页无法上滑（consumedY == 0）不应折叠
        assertFalse(state.onVerticalScroll(consumedY = 0f, availableY = -120f, currentlyCollapsed = false))
        // 已折叠状态下拉触顶（availableY > 0 且 consumedY == 0）应立即恢复展开
        assertFalse(state.onVerticalScroll(consumedY = 0f, availableY = 12f, currentlyCollapsed = true))
    }

    @Test
    fun directionFlipResetsAccumulatedDelta() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 36f)

        assertFalse(state.onVerticalScroll(consumedY = -40f, availableY = 0f, currentlyCollapsed = false))
        // 反向滑动清空之前的负向累积
        assertFalse(state.onVerticalScroll(consumedY = 10f, availableY = 0f, currentlyCollapsed = false))
        assertFalse(state.onVerticalScroll(consumedY = -40f, availableY = 0f, currentlyCollapsed = false))
        assertTrue(state.onVerticalScroll(consumedY = -20f, availableY = 0f, currentlyCollapsed = false))
    }
}
