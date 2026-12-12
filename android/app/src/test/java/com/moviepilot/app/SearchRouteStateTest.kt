package com.moviepilot.app

import com.moviepilot.rustbridge.MediaCardItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 校验生产导航条目的搜索归属，覆盖相同条件的并行搜索与详情返回。 */
class SearchRouteStateTest {
    /** 推入详情和返回使用原条目；相同入口再次入栈拥有独立状态。 */
    @Test
    fun searchStateBelongsToEntryAndSurvivesDetailRoundTrip() {
        val first = BackStackEntry("first", AppRoute.GlobalSearch())
        val state = requireNotNull(first.searchState)
        state.query.value = "galaxy"
        state.results.value = listOf(MediaCardItem(title = "银河"))
        val detail = BackStackEntry("detail", AppRoute.MediaDetail(state.results.value.first()))
        val stack = listOf(first, detail)
        assertNull(detail.searchState)
        val returning = stack.dropLast(1).last()
        assertSame(state, returning.searchState)
        assertEquals("galaxy", returning.searchState?.query?.value)
        assertEquals("银河", returning.searchState?.results?.value?.single()?.title)
        val second = BackStackEntry("second", AppRoute.GlobalSearch())
        assertNotSame(state, second.searchState)
        assertEquals("", second.searchState?.query?.value)
        assertTrue(requireNotNull(second.searchState).results.value.isEmpty())
    }

    /** 深链的初值只初始化自己的条目，退出后新入口不复用旧数据。 */
    @Test
    fun deepLinkedEntryStartsWithItsOwnInputs() {
        val entry = BackStackEntry("search", AppRoute.GlobalSearch("galaxy", "library"))
        val state = requireNotNull(entry.searchState)
        assertEquals("galaxy", state.query.value)
        assertEquals("library", state.kind.value)
        state.close()
        val reopened = BackStackEntry("new", AppRoute.GlobalSearch())
        assertEquals("", reopened.searchState?.query?.value)
        assertTrue(requireNotNull(reopened.searchState).results.value.isEmpty())
    }
}
