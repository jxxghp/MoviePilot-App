package com.moviepilot.rustbridge

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

/** 验证媒体库类型隔离、连续分页与请求取消后的恢复，不依赖网格单元的生命周期。 */
class MediaServerLibraryBrowseTest {
    /** 普通分库只接收自身类型；合集入口和混合库也必须显式限定内容。 */
    @Test fun libraryTypesExcludeCollectionsFromOrdinaryLibraries() {
        val cases = mapOf(
            "电影" to "Movie", "movies" to "Movie", " Movie " to "Movie",
            "电视剧" to "Series", "tvshows" to "Series", "series" to "Series",
            "音乐" to "MusicAlbum", "music" to "MusicAlbum",
            "合集" to "BoxSet", "boxsets" to "BoxSet", "Collection" to "BoxSet",
            "" to "Movie,Series,MusicAlbum", "mixed" to "Movie,Series,MusicAlbum",
        )
        for ((type, expected) in cases) {
            assertEquals(type, expected, MediaServerLibraryQuery("Home", libraryType = type).itemType)
        }
    }

    /** 模拟 300 项媒体库，连续十页完整推进且不重复请求首屏。 */
    @Test fun loadsAllThreeHundredItems() = runBlocking {
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager { start -> offsets += start; page(start) }
        pager.reload()
        while (pager.state.value.hasMore) pager.loadMore()
        assertEquals((0 until 300 step 30).toList(), offsets)
        assertEquals((0 until 300).map(Int::toString), pager.state.value.items.map { it.itemId })
        assertEquals(300, pager.state.value.totalCount)
        assertFalse(pager.state.value.isLoading)
        assertFalse(pager.state.value.isLoadingMore)
    }

    /** 多个触底通知同时到达时，同一偏移只允许一个在途请求。 */
    @Test fun overlappingScrollEventsShareOneRequest() = runBlocking {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager { start ->
            offsets += start
            if (start == 30) { entered.complete(Unit); release.await() }
            page(start)
        }
        pager.reload()
        val loading = async(start = CoroutineStart.UNDISPATCHED) { pager.loadMore() }
        entered.await()
        assertTrue(pager.state.value.isLoadingMore)
        pager.loadMore()
        assertEquals(listOf(0, 30), offsets)
        release.complete(Unit)
        loading.await()
        assertEquals(60, pager.state.value.items.size)
        assertFalse(pager.state.value.isLoadingMore)
    }

    /** 页面离开导致取消时不能锁死加载标记；再次请求从原偏移继续。 */
    @Test fun cancelledPageCanRetryWithoutLosingItsOffset() = runBlocking {
        var attempts = 0
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager { start ->
            offsets += start
            if (start == 30 && attempts++ == 0) awaitCancellation()
            page(start)
        }
        pager.reload()
        val loading = async(start = CoroutineStart.UNDISPATCHED) { pager.loadMore() }
        assertTrue(pager.state.value.isLoadingMore)
        loading.cancelAndJoin()
        assertFalse(pager.state.value.isLoadingMore)
        assertEquals(30, pager.state.value.nextStartIndex)
        assertEquals(30, pager.state.value.items.size)
        pager.loadMore()
        assertEquals(listOf(0, 30, 30), offsets)
        assertEquals(60, pager.state.value.items.size)
    }

    /** 重复或被丢弃的原始条目也占服务端偏移，重复页不能提前宣告加载结束。 */
    @Test fun deduplicationDoesNotTruncateRemainingPages() = runBlocking {
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager { start ->
            offsets += start
            MediaServerBrowsePageDto(
                items = listOf(MediaServerBrowseItemDto(itemId = if (start < 5) "a" else "b")),
                totalCount = 6,
                hasMore = start < 5,
                nextStartIndex = when (start) { 0 -> 3; 3 -> 5; else -> 6 },
            )
        }
        pager.reload()
        pager.loadMore()
        assertTrue(pager.state.value.hasMore)
        pager.loadMore()
        assertEquals(listOf(0, 3, 5), offsets)
        assertEquals(listOf("a", "b"), pager.state.value.items.map { it.itemId })
        assertFalse(pager.state.value.hasMore)
    }

    /** 取消首屏刷新后恢复加载标记，后续刷新仍可替换完整快照。 */
    @Test fun cancelledReloadCanBeRetried() = runBlocking {
        var attempts = 0
        val pager = MediaServerBrowsePager { start ->
            if (attempts++ == 0) awaitCancellation()
            page(start)
        }
        val loading = async(start = CoroutineStart.UNDISPATCHED) { pager.reload() }
        loading.cancelAndJoin()
        assertFalse(pager.state.value.isLoading)
        pager.reload()
        assertEquals(30, pager.state.value.items.size)
        assertTrue(pager.state.value.hasMore)
    }

    /** 全库索引直接读取深页，前后分页分别使用原始位置。 */
    @Test fun indexJumpKeepsBothPagingDirections() = runBlocking {
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager { start ->
            offsets += start
            page(start)
        }
        pager.reload()
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("C", 247, "247")))
        assertEquals(listOf(0, 240), offsets)
        assertEquals("240", pager.loadPrevious())
        pager.loadMore()
        assertEquals(listOf(0, 240, 210, 270), offsets)
        assertEquals((210 until 300).map(Int::toString), pager.state.value.items.map { it.itemId })
        assertFalse(pager.jumpTo(MediaServerBrowseIndexEntry("Z", 295, "stale")))
        assertEquals("210", pager.state.value.items.first().itemId)
    }

    /** 十万项本地库仍只保留一页，深页跳转后可以双向浏览。 */
    @Test fun largeLocalLibraryRetainsOnlyTheCurrentPage() = runBlocking {
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager(boundLocalLibrary = true) { start ->
            offsets += start
            page(start, total = 100_000)
        }
        pager.reload()
        repeat(20) { pager.loadMore() }
        assertEquals((0..600 step 30).toList(), offsets)
        assertEquals((600 until 630).map(Int::toString), pager.state.value.items.map { it.itemId })
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("Z", 90005, "90005")))
        assertEquals("89970", pager.loadPrevious())
        assertEquals("90000", pager.loadMore())
        assertEquals(listOf(90000, 89970, 90000), offsets.takeLast(3))
        assertEquals(30, pager.state.value.items.size)
        assertEquals(100_000, pager.state.value.totalCount)
    }

    /** 构造真实零基偏移的合成分页响应，保留最后不足一页的语义。 */
    private fun page(start: Int, total: Int = 300): MediaServerBrowsePageDto {
        val end = minOf(start + 30, total)
        return MediaServerBrowsePageDto(
            items = (start until end).map { MediaServerBrowseItemDto(itemId = it.toString()) },
            totalCount = total,
            hasMore = end < total,
            nextStartIndex = end,
        )
    }
}
