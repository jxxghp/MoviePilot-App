package com.moviepilot.media.playinfo

import com.moviepilot.media.MediaPlaybackRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 真实画质、开播策略与信息分区的交叉回归。 */
class PlaybackInformationTest {
    private val original = MediaPlaybackRequest(url = "movie.mkv", title = "剧集", fileName = "电影.mkv")

    /** 服务端转码只显示当前输出轨道，切回原画后可恢复原始容器。 */
    @Test
    fun transcodedPlaybackDropsSourceMetadata() {
        val hls = original.forPlaybackInfo("emby_hls")
        assertEquals("emby_hls", hls.activeRouteKind)
        assertNull(hls.fileName)
        val rows = buildVideoRows(hls, null, emptyMap(), false, null, null)
        assertNull(rows.first { it.label == "容器" }.value)
        assertEquals("电影.mkv", original.forPlaybackInfo("server_lan").fileName)
    }

    /** 忽略空画幅和占位徽章，禁用选项、纯音频和蓝光菜单均不触发开播提示。 */
    @Test
    fun splashNeedsMediaAndVisibleFields() {
        val rows = buildVideoRows(original, null, mapOf("video-params/w" to "0", "video-params/h" to "0"), true, null, null)
        assertEquals("", splashTitle(PlaybackInfoSnapshot(videoRows = rows)))
        assertEquals("", splashSubtitle(PlaybackInfoSnapshot()))
        val sections = setOf("video")
        assertTrue(playbackSplashAllowed(original, true, "image", sections))
        assertTrue(playbackSplashAllowed(original, true, "text", setOf("audio")))
        assertFalse(playbackSplashAllowed(original, false, "text", sections))
        assertFalse(playbackSplashAllowed(original, true, "off", sections))
        assertFalse(playbackSplashAllowed(original, true, "text", setOf("hdr", "file")))
        assertFalse(playbackSplashAllowed(original.copy(isAudio = true), true, "text", sections))
        assertFalse(playbackSplashAllowed(original.copy(blurayMenuMode = true), true, "image", sections))
    }

    /** 隐藏 HDR 时同时去掉扩展元数据，隐藏音频时不再残留声道和说明。 */
    @Test
    fun hideDynamicRangeAndChannels() {
        val originalInfo = PlaybackInfoSnapshot(
            videoRows = listOf(InfoRow("分辨率", "1920×1080"), InfoRow("DV Profile", "7"), InfoRow("DV Level", "6")),
            audioRows = listOf(InfoRow("编码", "AAC")), hdrBadges = listOf(1), audioBadges = listOf(2), channelCount = 6,
        )
        val filtered = originalInfo.applyingSections(setOf("video"))
        assertEquals("1080p", splashTitle(filtered))
        assertEquals(1, filtered.videoRows.size)
        assertTrue(filtered.hdrBadges.isEmpty() && filtered.audioBadges.isEmpty())
        assertEquals("", splashSubtitle(filtered))
        assertNull(filtered.channelCount)
        assertFalse(filtered.showChannelDiagram)
    }

    /** 重名或不匹配时不允许第一条音轨的声道、位深、空间音频进入当前快照。 */
    @Test
    fun multiTrackAudioRequiresUniqueMatch() {
        val first = EmbyAudioStream(language = "chi", title = "主音轨", channels = 6, bitDepth = 24, channelLayout = "5.1", spatialFormat = "Atmos")
        val second = EmbyAudioStream(language = "zho", title = "评论", channels = 2, bitDepth = 16, channelLayout = "2.0")
        val info = EmbyStreamInfo(channelLayout = "5.1", audioBitDepth = 24, audioSpatialFormat = "Atmos", audioStreams = listOf(first, second))
        val track = mapOf("current-tracks/audio/lang" to "zh")
        assertNull(selectedEmbyAudio(null, track, true, info))
        assertNull(selectedEmbyAudio(null, track + ("current-tracks/audio/title" to "英语"), true, info))
        val rows = buildAudioRows(null, track, true, info)
        assertNull(rows.first { it.label == "位深" }.value)
        assertNull(rows.first { it.label == "声道" }.value)
        assertEquals(second, selectedEmbyAudio(null, track + ("current-tracks/audio/title" to "评论"), true, info))
        assertEquals(second, selectedEmbyAudio(null, track + ("audio-params/channel-count" to "2"), true, info))
    }

    /** 空项不占位；保留非整数采样率和低码率。 */
    @Test
    fun preservesLowBitRatesAndHidesUnavailableRows() {
        val rows = buildAudioRows(null, mapOf("audio-bitrate" to "3880", "audio-params/samplerate" to "44100"), true, null)
        val visible = PlaybackInfoSnapshot(audioRows = rows).applyingSections(setOf("audio"))
        assertEquals(listOf("44.1 kHz", "3.88 kbps"), visible.audioRows.map { it.value })
    }
}
