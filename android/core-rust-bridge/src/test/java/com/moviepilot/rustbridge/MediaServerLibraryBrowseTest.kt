package com.moviepilot.rustbridge

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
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

    /** 模拟 300 项媒体库，按 20 条/页连续推进且不重复请求首屏。 */
    @Test fun loadsAllThreeHundredItems() = runBlocking {
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager { start -> offsets += start; page(start) }
        pager.reload()
        while (pager.state.value.hasMore) pager.loadMore()
        assertEquals((0 until 300 step 20).toList(), offsets)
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
            if (start == 20) { entered.complete(Unit); release.await() }
            page(start)
        }
        pager.reload()
        val loading = async(start = CoroutineStart.UNDISPATCHED) { pager.loadMore() }
        entered.await()
        assertTrue(pager.state.value.isLoadingMore)
        pager.loadMore()
        assertEquals(listOf(0, 20), offsets)
        release.complete(Unit)
        loading.await()
        assertEquals(40, pager.state.value.items.size)
        assertFalse(pager.state.value.isLoadingMore)
    }

    /** 页面离开导致取消时不能锁死加载标记；再次请求从原偏移继续。 */
    @Test fun cancelledPageCanRetryWithoutLosingItsOffset() = runBlocking {
        var attempts = 0
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager { start ->
            offsets += start
            if (start == 20 && attempts++ == 0) awaitCancellation()
            page(start)
        }
        pager.reload()
        val loading = async(start = CoroutineStart.UNDISPATCHED) { pager.loadMore() }
        assertTrue(pager.state.value.isLoadingMore)
        loading.cancelAndJoin()
        assertFalse(pager.state.value.isLoadingMore)
        assertEquals(20, pager.state.value.nextStartIndex)
        assertEquals(20, pager.state.value.items.size)
        pager.loadMore()
        assertEquals(listOf(0, 20, 20), offsets)
        assertEquals(40, pager.state.value.items.size)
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
        assertEquals(20, pager.state.value.items.size)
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
        assertEquals(listOf(0, 240, 220, 260), offsets)
        assertEquals((220 until 280).map(Int::toString), pager.state.value.items.map { it.itemId })
        assertFalse(pager.jumpTo(MediaServerBrowseIndexEntry("Z", 295, "stale")))
        assertEquals("220", pager.state.value.items.first().itemId)
    }

    /** 大型本地库同样连续自动追加分页，不再切回手动翻页按钮，且支持深页字母跳转。 */
    @Test fun largeLocalLibraryContinuouslyAppendsWithoutManualPaging() = runBlocking {
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager(boundLocalLibrary = true) { start ->
            offsets += start
            page(start, total = 100_000)
        }
        pager.reload()
        repeat(8) { pager.loadMore() }
        assertFalse(pager.state.value.paged)
        assertEquals((0..160 step 20).toList(), offsets)
        assertEquals((0 until 180).map(Int::toString), pager.state.value.items.map { it.itemId })
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("Z", 90005, "90005")))
        assertEquals("90005", pager.state.value.items.first().itemId)
        repeat(2) { pager.loadMore() }
        assertEquals(listOf(90005, 90025, 90045), offsets.takeLast(3))
        assertEquals((90005 until 90065).map(Int::toString), pager.state.value.items.map { it.itemId })
        assertFalse(pager.state.value.paged)
        assertEquals(100_000, pager.state.value.totalCount)
    }

    /** 位于页尾的字母也从第一列开始，缓存命中不必重取，向下自动补页时不重复卡片。 */
    @Test fun localIndexUsesExactOffsetsAndReusesLoadedTail() = runBlocking {
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager(boundLocalLibrary = true) { start ->
            offsets += start
            page(start)
        }
        pager.reload()
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("B", 19, "19")))
        assertEquals(listOf("19"), pager.state.value.items.map { it.itemId })
        assertEquals(19, pager.state.value.firstStartIndex)
        pager.loadMore()
        assertEquals(listOf(0, 20), offsets)
        assertEquals((19 until 40).map(Int::toString), pager.state.value.items.map { it.itemId })
        assertFalse(pager.jumpTo(MediaServerBrowseIndexEntry("M", 238, "239")))
        assertEquals("19", pager.state.value.items.first().itemId)
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("M", 239, "239")))
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("X", 249, "249")))
        assertEquals("249", pager.state.value.items.first().itemId)
        pager.loadMore()
        assertEquals(listOf(238, 239, 259), offsets.takeLast(3))
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("Z", 299, "299")))
        assertEquals(listOf("299"), pager.state.value.items.map { it.itemId })
        assertFalse(pager.state.value.hasMore)
        assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("#", 0, "0")))
        assertEquals(0, pager.state.value.firstStartIndex)
    }

    /** 旧续页卡住时字母跳转必须立即接管，触底监听协程仍能加载新窗口的下一页。 */
    @Test fun localJumpPreemptsPendingAppendWithoutCancellingObserver() = runBlocking {
        val loading = CompletableDeferred<Unit>()
        val offsets = mutableListOf<Int>()
        val pager = MediaServerBrowsePager(boundLocalLibrary = true) { start ->
            offsets += start
            if (start == 20) { loading.complete(Unit); awaitCancellation() }
            page(start)
        }
        pager.reload()
        val observer = async { pager.loadMore() }
        loading.await()
        withTimeout(2000) {
            assertTrue(pager.jumpTo(MediaServerBrowseIndexEntry("M", 239, "239")))
            assertNull(observer.await())
        }
        assertFalse(pager.state.value.isLoadingMore)
        pager.loadMore()
        assertEquals(listOf(0, 20, 239, 259), offsets)
        assertEquals((239 until 279).map(Int::toString), pager.state.value.items.map { it.itemId })
    }

    /** 验证音乐曲目过滤排序、时长格式化及 Navidrome 接口分流，与 Web/Apple 契约一致。 */
    @Test fun albumTrackSortingFormattingAndRoutingMatchWebContract() {
        assertTrue(MoviePilotRepository.prefersSeasonEpisodesForAlbumTracks("navidrome"))
        assertTrue(MoviePilotRepository.prefersSeasonEpisodesForAlbumTracks(" Navidrome "))
        assertFalse(MoviePilotRepository.prefersSeasonEpisodesForAlbumTracks("local"))
        assertFalse(MoviePilotRepository.prefersSeasonEpisodesForAlbumTracks("emby"))

        assertEquals("3:45", MoviePilotRepository.formatTrackDurationMs(225_000L))
        assertEquals("1:02:05", MoviePilotRepository.formatTrackDurationMs(3_725_000L))
        assertNull(MoviePilotRepository.formatTrackDurationMs(0L))
        assertNull(MoviePilotRepository.formatTrackDurationMs(null))

        val raw = listOf(
            MediaServerBrowseItemDto(itemId = "folder", type = "Folder", title = "Bonus"),
            MediaServerBrowseItemDto(itemId = "t3", type = "Audio", title = "Track 3", discNumber = 1, trackNumber = 3),
            MediaServerBrowseItemDto(itemId = "t1", type = "Audio", title = "Track 1", discNumber = 1, trackNumber = 1),
            MediaServerBrowseItemDto(itemId = "t1", type = "Audio", title = "Track 1 dup", discNumber = 1, trackNumber = 1),
            MediaServerBrowseItemDto(itemId = "t2", type = "Audio", title = "Track 2", seasonNumber = 1, episodeNumber = 2, resumePositionMs = 45_000L),
            MediaServerBrowseItemDto(itemId = "d2t1", type = "Audio", title = "Disc 2 Track 1", discNumber = 2, trackNumber = 1),
        )
        val sorted = MoviePilotRepository.filterAndSortAlbumTracks(raw)
        assertEquals(listOf("t1", "t2", "t3", "d2t1"), sorted.map { it.itemId })
        assertEquals(1, MoviePilotRepository.smartNextPlayableTrackIndex(sorted))

        val unordered = listOf(
            MediaServerBrowseItemDto(itemId = "b", type = "Audio", title = "Beta"),
            MediaServerBrowseItemDto(itemId = "a", type = "Audio", title = "Alpha"),
        )
        assertEquals(listOf("b", "a"), MoviePilotRepository.filterAndSortAlbumTracks(unordered).map { it.itemId })
        assertEquals(0, MoviePilotRepository.smartNextPlayableTrackIndex(unordered))

        val album = MediaServerBrowseItemDto(itemId = "alb", type = "MusicAlbum", title = "床边故事", subtitle = "周杰伦")
        assertTrue(album.isMusicAlbum)
        assertTrue(album.isMusicItem)
        assertEquals("周杰伦", album.resolvedArtist)
    }

    /** 构造真实零基偏移的合成分页响应，保留最后不足一页的语义。 */
    private fun page(start: Int, total: Int = 300): MediaServerBrowsePageDto {
        val end = minOf(start + 20, total)
        return MediaServerBrowsePageDto(
            items = (start until end).map { MediaServerBrowseItemDto(itemId = it.toString()) },
            totalCount = total,
            hasMore = end < total,
            nextStartIndex = end,
        )
    }
}
