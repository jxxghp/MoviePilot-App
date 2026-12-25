package com.moviepilot.media.playinfo

import com.moviepilot.media.MediaPlaybackRequest
import org.junit.Assert.assertEquals
import org.junit.Test

/** Emby 静态信息补全回归：DV / HDR10+ / 容器 / 音轨位深必须进入面板快照。 */
class PlaybackInfoEmbyMergeTest {

    private val request = MediaPlaybackRequest(url = "http://127.0.0.1/a.mkv", title = "Movie")

    /** 用服务器信息补充动态范围。 */
    @Test
    fun embyDolbyVisionAndHdr10PlusUpgradeHdrType() {
        val dolbyVision = EmbyStreamInfo(videoRangeType = "DOLBYVISION", dvProfile = 7)
        assertEquals(
            PlaybackHdrType.DOLBY_VISION,
            resolveHdrType(mpv = emptyMap(), embyInfo = dolbyVision),
        )

        val hdr10Plus = EmbyStreamInfo(videoRangeType = "HDR10PLUS")
        assertEquals(
            PlaybackHdrType.HDR10_PLUS,
            resolveHdrType(mpv = emptyMap(), embyInfo = hdr10Plus),
        )
    }

    /** 未读到流格式时补充容器。 */
    @Test
    fun embyContainerAppearsInVideoRows() {
        val rows = buildVideoRows(
            request = request,
            mpv = emptyMap(),
            embyInfo = EmbyStreamInfo(container = "matroska"),
            displayMode = null,
        )
        assertEquals("MATROSKA", rows.first { it.label == "容器" }.value)
    }

    /** 使用源音轨的位深。 */
    @Test
    fun embyAudioBitDepthAppearsInAudioRows() {
        val rows = buildAudioRows(
            mpv = emptyMap(),
            embyInfo = EmbyStreamInfo(
                audioBitDepth = 24,
                audioStreams = listOf(EmbyAudioStream(language = "chi", bitDepth = 24)),
            ),
        )
        assertEquals("24 bit", rows.first { it.label == "位深" }.value)
    }

    /** 按当前语言选择位深。 */
    @Test
    fun multiTrackBitDepthFollowsSelectedLanguage() {
        val info = EmbyStreamInfo(
            audioStreams = listOf(
                EmbyAudioStream(language = "eng", bitDepth = 16),
                EmbyAudioStream(language = "chi", bitDepth = 24),
            ),
        )
        val rows = buildAudioRows(
            mpv = mapOf("current-tracks/audio/lang" to "chi"),
            embyInfo = info,
        )
        assertEquals("24 bit", rows.first { it.label == "位深" }.value)
    }

    /** 采样时使用最新的异步返回结果。 */
    @Test
    fun samplingReadsLatestEmbyInfoOnEveryTick() {
        var current: EmbyStreamInfo? = null
        var collectedTicks = 0
        val collect: (EmbyStreamInfo?) -> PlaybackInfoSnapshot = { info ->
            collectedTicks++
            PlaybackInfoSnapshot(
                hdrType = if (info?.dvProfile != null) PlaybackHdrType.DOLBY_VISION else PlaybackHdrType.SDR,
            )
        }

        // 第一拍探测未返回，第二拍返回后必须立刻带上 DV，而不是沿用首次的 null。
        assertEquals(PlaybackHdrType.SDR, samplePlaybackInfoTick({ current }, collect).hdrType)
        current = EmbyStreamInfo(dvProfile = 7)
        assertEquals(PlaybackHdrType.DOLBY_VISION, samplePlaybackInfoTick({ current }, collect).hdrType)
        assertEquals(2, collectedTicks)
    }
}
