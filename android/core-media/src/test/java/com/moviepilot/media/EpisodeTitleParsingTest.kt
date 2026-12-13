package com.moviepilot.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * 标题解析回归：原始字符串里的正则必须是 `\s` / `\d`，写成 `\\s` / `\\d`
 * 会退化成匹配字面反斜杠，导致常见的 `Series S01E02 - Title` 解析失败。
 */
class EpisodeTitleParsingTest {

    private fun request(
        title: String,
        seriesName: String? = null,
        season: Int? = null,
        episode: Int? = null,
    ) = MediaPlaybackRequest(
        url = "",
        title = title,
        seriesName = seriesName,
        seasonNumber = season,
        episodeNumber = episode,
    )

    @Test
    fun parsesSeriesSeasonEpisodeAndName() {
        val meta = episodeRowMeta(request("Series S01E02 - Title"))
        assertEquals("S01E02", meta.label)
        assertEquals("Title", meta.name)
        assertEquals("Series · S01E02 · Title", playerHeaderTitle(request("Series S01E02 - Title")))
    }

    @Test
    fun parsesLowercaseSeasonEpisodeWithoutSeparator() {
        val meta = episodeRowMeta(request("The Show s1e2 Pilot"))
        assertEquals("S1E2", meta.label)
        assertEquals("Pilot", meta.name)
    }

    @Test
    fun parsesChineseSeparatorAndSeriesName() {
        val title = "剧名 S01E02 · 集名"
        val meta = episodeRowMeta(request(title))
        assertEquals("S01E02", meta.label)
        assertEquals("集名", meta.name)
        assertEquals("剧名 · S01E02 · 集名", playerHeaderTitle(request(title)))
    }

    @Test
    fun parsesEpisodeOnlyTitleWithSeriesName() {
        val meta = episodeRowMeta(request("E05 - Pilot", seriesName = "Series"))
        assertEquals("E05", meta.label)
        assertEquals("Pilot", meta.name)
        assertEquals("Series · E05 · Pilot", playerHeaderTitle(request("E05 - Pilot", seriesName = "Series")))
    }

    @Test
    fun seasonAndEpisodeFieldsWinOverTitle() {
        val meta = episodeRowMeta(
            request("随便的标题", seriesName = "剧名", season = 1, episode = 2),
        )
        assertEquals("S01E02", meta.label)
        assertEquals("随便的标题", meta.name)
        // 标题里没有剧集标记时，集名与原始标题相同，标题行不再重复拼接。
        assertEquals("剧名 · S01E02", playerHeaderTitle(
            request("随便的标题", seriesName = "剧名", season = 1, episode = 2),
        ))
    }

    @Test
    fun titleWithoutEpisodeMarkKeepsFullText() {
        val meta = episodeRowMeta(request("Solo Movie"))
        assertNull(meta.label)
        assertEquals("Solo Movie", meta.name)
    }
}
