package com.moviepilot.feature.discover

import com.moviepilot.rustbridge.ExploreSessionSnapshot
import com.moviepilot.rustbridge.MediaCardItem
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

/** 真实分页状态机回归，控制乱序完成、服务端分页重叠与重试。 */
class FavoritePagerTest {
    /** 同号跨服不合并，同服重叠项只显示一次，失败不跨页。 */
    @Test fun pagingPreservesServerIdentityAndRetries() = runBlocking {
        val pager = FavoritePager()
        val calls = mutableListOf<Int>()
        val home = MediaCardItem(serverName = "home", serverItemId = "7")
        val family = home.copy(serverName = "family")
        pager.load(true) { calls.add(it); ExploreSessionSnapshot(items = listOf(home)) }
        pager.load(false) { calls.add(it); null }
        assertTrue(pager.failed)
        assertEquals(listOf(home), pager.cards)
        pager.load(false) { calls.add(it); ExploreSessionSnapshot(items = listOf(home, family)) }
        assertEquals(listOf(home, family), pager.cards)
        pager.load(false) { calls.add(it); ExploreSessionSnapshot(items = listOf(family)) }
        assertFalse(pager.hasMore)
        assertEquals(listOf(1, 2, 2, 3), calls)
    }

    /** 取消收藏触发刷新时，旧翻页响应不再重新插入已取消的影片。 */
    @Test fun refreshSupersedesPreviousPage() = runBlocking {
        val pager = FavoritePager()
        val old = CompletableDeferred<ExploreSessionSnapshot>()
        val job = launch(start = CoroutineStart.UNDISPATCHED) { pager.load(false) { old.await() } }
        pager.load(true) { ExploreSessionSnapshot(hasMore = false) }
        old.complete(ExploreSessionSnapshot(items = listOf(MediaCardItem(serverItemId = "stale"))))
        job.join()
        assertTrue(pager.cards.isEmpty())
        assertFalse(pager.loading || pager.hasMore)
    }
}
