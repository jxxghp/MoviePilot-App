package com.moviepilot.feature.settings

import org.junit.Assert.assertEquals
import org.junit.Test

/** 已安装插件拖动、刷新及更新顺序回归测试。 */
class InstalledPluginOrderTest {
    @Test fun updateReturningLastKeepsDraggedPosition() {
        val initial = listOf("a", "b", "c")
        val moved = moveInstalledPlugin(initial, initial, "c", "a")
        val duringUpdate = mergeInstalledPluginOrder(moved, listOf("a", "b"))
        val refreshed = mergeInstalledPluginOrder(duringUpdate, listOf("a", "b", "new", "c"))
        assertEquals(listOf("c", "a", "b", "new"), refreshed)
    }

    @Test fun filteredDragLeavesHiddenSlotsInPlace() {
        val order = listOf("a", "hidden", "b", "c")
        val moved = moveInstalledPlugin(order, listOf("a", "b", "c"), "a", "c")
        assertEquals(listOf("b", "hidden", "c", "a"), moved)
    }

    @Test fun dragUsesDisplayedSortAndIgnoresStaleTargets() {
        val order = listOf("c", "a", "b")
        val displayed = listOf("a", "b", "c")
        assertEquals(listOf("b", "a", "c"), moveInstalledPlugin(order, displayed, "b", "a"))
        assertEquals(order, moveInstalledPlugin(order, displayed, "b", "removed"))
    }
}
