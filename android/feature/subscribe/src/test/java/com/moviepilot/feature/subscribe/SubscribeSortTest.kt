package com.moviepilot.feature.subscribe

import com.moviepilot.rustbridge.SubscribeItemDto
import com.moviepilot.rustbridge.SubscribeOrderMerger
import com.moviepilot.rustbridge.SubscribeSort
import com.moviepilot.rustbridge.SubscribeSortMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 校验订阅时间解析与多条件排序规则与 Web 端一致。 */
class SubscribeSortTest {
    @Test
    fun parsesSupportedFormatsAndRejectsInvalidDates() {
        val base = SubscribeSort.parseTimestamp("2026-12-30 15:30:00")
        assertTrue(base > 0L)
        assertEquals(base, SubscribeSort.parseTimestamp("2026-12-30T15:30:00"))
        assertEquals(base, SubscribeSort.parseTimestamp("2026-12-30T15:30:00Z"))
        assertEquals(base, SubscribeSort.parseTimestamp("2026-12-30T23:30:00+08:00"))
        assertEquals(base, SubscribeSort.parseTimestamp("2026/12/30 15:30:00"))
        assertEquals(base + 250L, SubscribeSort.parseTimestamp("2026-12-30 15:30:00.250"))
        assertTrue(SubscribeSort.parseTimestamp("2026-12-30") < base)
        assertEquals(0L, SubscribeSort.parseTimestamp(""))
        assertEquals(0L, SubscribeSort.parseTimestamp(null))
        assertEquals(0L, SubscribeSort.parseTimestamp("invalid"))
        assertEquals(0L, SubscribeSort.parseTimestamp("2026-02-30 00:00:00"))
    }

    @Test
    fun sortsByDateDescWithIdFallback() {
        val items = listOf(
            SubscribeItemDto(id = 1, name = "旧片", date = "2026-01-01 10:00:00"),
            SubscribeItemDto(id = 2, name = "缺时间旧", date = ""),
            SubscribeItemDto(id = 3, name = "新片", date = "2026-12-20 12:00:00"),
            SubscribeItemDto(id = 4, name = "缺时间新", date = "invalid"),
            SubscribeItemDto(id = 5, name = "同时间更大ID", date = "2026-12-20 12:00:00"),
        )
        assertEquals(listOf(5, 3, 1, 4, 2), SubscribeSort.sort(items, SubscribeSortMode.DATE_DESC).map { it.id })
    }

    @Test
    fun sortsByLastUpdateLackEpisodeProgressAndTitle() {
        val items = listOf(
            SubscribeItemDto(
                id = 10, name = "Beta", type = "电视剧", date = "2026-01-01 00:00:00",
                lastUpdate = "2026-12-28 08:00:00", totalEpisode = 10, lackEpisode = 2,
            ),
            SubscribeItemDto(
                id = 11, name = "Alpha", type = "电视剧", date = "2026-05-01 00:00:00",
                lastUpdate = "2026-12-10 08:00:00", totalEpisode = 10, lackEpisode = 8,
            ),
            SubscribeItemDto(
                id = 12, name = "Gamma", type = "电视剧", date = "2026-06-01 00:00:00",
                lastUpdate = "2026-12-10 08:00:00", totalEpisode = 10, lackEpisode = 5,
            ),
        )
        assertEquals(listOf(10, 12, 11), SubscribeSort.sort(items, SubscribeSortMode.LAST_UPDATE_DESC).map { it.id })
        assertEquals(listOf(11, 12, 10), SubscribeSort.sort(items, SubscribeSortMode.LACK_EPISODE_DESC).map { it.id })
        assertEquals(listOf(10, 12, 11), SubscribeSort.sort(items, SubscribeSortMode.PROGRESS_DESC).map { it.id })
        assertEquals(listOf(11, 10, 12), SubscribeSort.sort(items, SubscribeSortMode.TITLE_ASC).map { it.id })
    }

    @Test
    fun normalizesLackEpisodeOnlyForTvOrAll() {
        assertTrue(SubscribeSort.availableOptions(true).contains(SubscribeSortMode.LACK_EPISODE_DESC))
        assertFalse(SubscribeSort.availableOptions(false).contains(SubscribeSortMode.LACK_EPISODE_DESC))
        assertEquals(SubscribeSortMode.DATE_DESC, SubscribeSort.normalizeMode(SubscribeSortMode.LACK_EPISODE_DESC, false))
        assertEquals(SubscribeSortMode.LAST_UPDATE_DESC, SubscribeSort.normalizeMode(SubscribeSortMode.LAST_UPDATE_DESC, false))
        assertEquals("custom", SubscribeSortMode.CUSTOM.serverSortBy)
        assertEquals("name", SubscribeSortMode.TITLE_ASC.serverSortBy)
        assertEquals("asc", SubscribeSortMode.TITLE_ASC.serverSortOrder)
    }

    @Test
    fun mergesCustomOrderPreservingUnloadedTrailingIds() {
        val merged = SubscribeOrderMerger.merge(
            loadedIds = listOf(3, 1, 2),
            existingOrderIds = listOf(1, 2, 3, 4, 5, 6),
        )
        assertEquals(listOf(3, 1, 2, 4, 5, 6), merged)
        assertEquals("SubscribeMovieOrder", SubscribeOrderMerger.configKey("电影"))
        assertEquals("SubscribeTvOrder", SubscribeOrderMerger.configKey("电视剧"))
        assertEquals("SubscribeMusicOrder", SubscribeOrderMerger.configKey("音乐"))
        assertEquals(null, SubscribeOrderMerger.configKey(null))
    }
}
