package com.moviepilot.designsystem

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证底部导航滚动折叠状态机的慢折叠、快展开、惯性放行、顶底边界展开与手动展开冷却保护。 */
class BottomNavCollapseStateTest {
    @Test
    fun collapsesSlowlyOnUserDragAndExpandsQuicklyOnReverseScroll() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 12f)

        // 低于慢折叠阈值时保持展开
        assertFalse(state.onVerticalScroll(consumedY = -30f, availableY = 0f, currentlyCollapsed = false, isUserInput = true))
        // 累计超过阈值后折叠
        assertTrue(state.onVerticalScroll(consumedY = -30f, availableY = 0f, currentlyCollapsed = false, isUserInput = true))

        // 小幅回滚不立即展开，越过快展开阈值立刻展开
        assertTrue(state.onVerticalScroll(consumedY = 6f, availableY = 0f, currentlyCollapsed = true, isUserInput = true))
        assertFalse(state.onVerticalScroll(consumedY = 6f, availableY = 0f, currentlyCollapsed = true, isUserInput = true))
    }

    @Test
    fun flingNeverCollapsesButExpandsQuickly() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 12f)

        // 向下惯性滑动（isUserInput = false）绝不触发折叠
        assertFalse(state.onVerticalScroll(consumedY = -120f, availableY = 0f, currentlyCollapsed = false, isUserInput = false))

        // 折叠态下向上惯性滑动快速展开
        assertFalse(state.onVerticalScroll(consumedY = 14f, availableY = 0f, currentlyCollapsed = true, isUserInput = false))
    }

    @Test
    fun preScrollExpandsBeforePullToRefreshConsumesDelta() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 12f)

        assertTrue(state.onPreVerticalScroll(availableY = 5f, currentlyCollapsed = true))
        assertFalse(state.onPreVerticalScroll(availableY = 8f, currentlyCollapsed = true))
    }

    @Test
    fun ignoresNonScrollableShortPageAndExpandsAtTopAndBottomEdges() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 12f)

        // 短页无法上滑（consumedY == 0）不应折叠
        assertFalse(state.onVerticalScroll(consumedY = 0f, availableY = -120f, currentlyCollapsed = false))
        // 已折叠状态下拉触顶应立即恢复展开
        assertFalse(state.onVerticalScroll(consumedY = 0f, availableY = 12f, currentlyCollapsed = true))
        // 已折叠状态滑到底部边界应立即恢复展开
        assertFalse(state.onVerticalScroll(consumedY = 0f, availableY = -12f, currentlyCollapsed = true))
        // 向下滚动同时触底时也不应触发折叠
        assertFalse(state.onVerticalScroll(consumedY = -80f, availableY = -5f, currentlyCollapsed = false, isUserInput = true))
    }

    @Test
    fun manualExpandCooldownPreventsImmediateRecollapse() {
        var nowMs = 1_000L
        val state = BottomNavCollapseState(
            collapseThresholdPx = 56f,
            expandThresholdPx = 12f,
            manualExpandCooldownMs = 350L,
            clockMs = { nowMs },
        )

        state.reset(applyCooldown = true)
        assertFalse(state.onVerticalScroll(consumedY = -80f, availableY = 0f, currentlyCollapsed = false, isUserInput = true))

        nowMs += 400L
        assertTrue(state.onVerticalScroll(consumedY = -80f, availableY = 0f, currentlyCollapsed = false, isUserInput = true))
    }

    @Test
    fun directionFlipResetsAccumulatedDelta() {
        val state = BottomNavCollapseState(collapseThresholdPx = 56f, expandThresholdPx = 12f)

        assertFalse(state.onVerticalScroll(consumedY = -40f, availableY = 0f, currentlyCollapsed = false))
        // 反向滑动清空之前的负向累积
        assertFalse(state.onVerticalScroll(consumedY = 10f, availableY = 0f, currentlyCollapsed = false))
        assertFalse(state.onVerticalScroll(consumedY = -40f, availableY = 0f, currentlyCollapsed = false))
        assertTrue(state.onVerticalScroll(consumedY = -20f, availableY = 0f, currentlyCollapsed = false))
    }
}
