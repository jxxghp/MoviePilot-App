package com.moviepilot.feature.media

import com.moviepilot.rustbridge.MediaServerSourceDto
import com.moviepilot.rustbridge.MediaServerStreamTrackDto
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证媒体服务器播前多版本缓存、切版本重算音轨字幕、多集隔离与弹窗判定策略。 */
class MediaServerPrePlayStateTest {
    private val ep1Source = MediaServerSourceDto(
        id = "src-ep1",
        name = "防风少年 S01E01 1080p",
        container = "mkv",
        size = 310_000_000L,
        streams = listOf(
            MediaServerStreamTrackDto(index = 0, type = "video", codec = "av1", width = 1920, height = 1080),
            MediaServerStreamTrackDto(index = 1, type = "audio", codec = "opus", language = "jpn", displayTitle = "日语", isDefault = true),
        ),
    )

    private val ep13Main = MediaServerSourceDto(
        id = "src-ep13-main",
        name = "防风少年 S01E13 1080p.BDRIP.AV1.OPUS",
        container = "mkv",
        size = 344_680_628L,
        streams = listOf(
            MediaServerStreamTrackDto(index = 0, type = "video", codec = "av1", width = 1920, height = 1080),
            MediaServerStreamTrackDto(index = 1, type = "audio", codec = "opus", language = "jpn", displayTitle = "日语主线", isDefault = true),
            MediaServerStreamTrackDto(index = 2, type = "subtitle", codec = "ass", language = "chi", displayTitle = "简中主线", isExternal = false),
        ),
    )

    private val ep13Nc = MediaServerSourceDto(
        id = "src-ep13-nc",
        name = "NC.ver",
        container = "mkv",
        size = 339_294_420L,
        streams = listOf(
            MediaServerStreamTrackDto(index = 0, type = "video", codec = "av1", width = 1920, height = 1080),
            MediaServerStreamTrackDto(index = 1, type = "audio", codec = "flac", language = "eng", displayTitle = "英语", isDefault = false),
            MediaServerStreamTrackDto(index = 2, type = "audio", codec = "opus", language = "jpn", displayTitle = "日语 NC", isDefault = true),
            MediaServerStreamTrackDto(index = 3, type = "subtitle", codec = "srt", language = "eng", displayTitle = "English", isDefault = true),
            MediaServerStreamTrackDto(
                index = 4,
                type = "subtitle",
                codec = "srt",
                language = "chi",
                displayTitle = "简体中文 NC",
                isExternal = true,
                subtitleId = "sub-nc-zh",
            ),
        ),
    )

    @Test
    fun seriesEpisodeCacheIsolatesMediaSourceIdAcrossEpisodes() {
        var state = MediaServerPrePlayState().withDetail(
            itemId = "series-1",
            mediaSources = emptyList(),
            preferChineseSub = true,
        )
        state = state.withEpisodeSources(
            episodeId = "ep-1",
            sources = listOf(ep1Source),
            activate = true,
            preferChineseSub = true,
        )
        assertEquals("ep-1", state.activeOwnerItemId)
        assertEquals("src-ep1", state.resolvePlayback("ep-1", preferChineseSub = true)?.mediaSourceId)
        // 未加载的 ep-13 绝不会借用 ep-1 的 mediaSourceId 或轨道
        assertNull(state.resolvePlayback("ep-13", preferChineseSub = true))
    }

    @Test
    fun switchingVersionRecalculatesAudioAndSubtitleAndSurvivesRefresh() {
        var state = MediaServerPrePlayState()
            .withDetail("series-1", emptyList(), preferChineseSub = true)
            .withEpisodeSources("ep-13", listOf(ep13Main, ep13Nc), activate = true, preferChineseSub = true)

        assertTrue(state.shouldPromptVersionPicker("ep-13", wasAlreadyActivePreview = false))
        assertFalse(state.shouldPromptVersionPicker("ep-13", wasAlreadyActivePreview = true))

        state = state.selectingSource("src-ep13-nc", targetItemId = "ep-13", preferChineseSub = true)
        assertFalse(state.shouldPromptVersionPicker("ep-13", wasAlreadyActivePreview = false))

        val resolved = state.resolvePlayback("ep-13", preferChineseSub = true)
        assertNotNull(resolved)
        assertEquals("src-ep13-nc", resolved!!.mediaSourceId)
        assertEquals(1, resolved.preferredAudioIndex)
        assertEquals("jpn", resolved.preferredAudioLang)
        assertEquals("sub-nc-zh", resolved.preferredSubtitleId)
        assertFalse(resolved.disableSubtitles)

        // 停播刷新重新写入同集媒体源列表时，不能重置用户已选的 NC.ver
        state = state.withEpisodeSources("ep-13", listOf(ep13Main, ep13Nc), activate = true, preferChineseSub = true)
        assertEquals("src-ep13-nc", state.activeSource?.id)
        assertEquals("src-ep13-nc", state.resolvePlayback("ep-13", preferChineseSub = true)?.mediaSourceId)

        // 服务端移除 NC.ver 后应安全回落到现存首个版本
        state = state.withEpisodeSources("ep-13", listOf(ep13Main), activate = true, preferChineseSub = true)
        assertEquals("src-ep13-main", state.activeSource?.id)
        assertEquals("src-ep13-main", state.resolvePlayback("ep-13", preferChineseSub = true)?.mediaSourceId)
    }

    @Test
    fun episodeDetailPreservesOwnSourcesWhenCachingSiblingEpisode() {
        var state = MediaServerPrePlayState()
            .withDetail("ep-1", listOf(ep1Source), preferChineseSub = true)
            .withEpisodeSources("ep-13", listOf(ep13Main, ep13Nc), activate = false, preferChineseSub = true)
            .selectingSource("src-ep13-nc", targetItemId = "ep-13", preferChineseSub = true)

        assertEquals("ep-1", state.activeOwnerItemId)
        assertEquals("src-ep1", state.activeSource?.id)
        assertEquals("src-ep13-nc", state.resolvePlayback("ep-13", preferChineseSub = true)?.mediaSourceId)
    }

    /** 媒体服务器首项即使是烧录字幕也不自动选中。手选仅对本集有效。 */
    @Test fun burnRequiresExplicitSelectionInEachEpisode() {
        val burn = MediaServerSourceDto(id = "d".repeat(32) + "_burn012345678abc", name = "简体", container = "hls")
        val initial = MediaServerPrePlayState().withEpisodeSources("ep1", listOf(burn, ep1Source), true, false)
        assertEquals(ep1Source.id, initial.resolvePlayback("ep1", false)?.mediaSourceId)
        val user = initial.selectingSource(burn.id, "ep1", false)
        assertEquals(burn.id, user.resolvePlayback("ep1", false)?.mediaSourceId)
        val next = user.withEpisodeSources("ep2", listOf(burn.copy(id = "e".repeat(32) + "_burn456789abcdef")), true, false)
        assertNull(next.resolvePlayback("ep2", false))
    }
}
