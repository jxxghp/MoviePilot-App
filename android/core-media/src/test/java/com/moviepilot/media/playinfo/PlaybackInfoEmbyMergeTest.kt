package com.moviepilot.media.playinfo

import com.moviepilot.media.MediaPlaybackRequest
import org.junit.Assert.assertEquals
import org.junit.Test

/** Emby 静态信息补全回归：DV / HDR10+ / 容器 / 音轨位深必须进入面板快照。 */
class PlaybackInfoEmbyMergeTest {

    private val request = MediaPlaybackRequest(url = "http://127.0.0.1/a.mkv", title = "Movie")

    @Test
    fun embyDolbyVisionAndHdr10PlusUpgradeHdrType() {
        val dolbyVision = EmbyStreamInfo(videoRangeType = "DOLBYVISION", dvProfile = 7)
        assertEquals(
            PlaybackHdrType.DOLBY_VISION,
            resolveHdrType(isMpvActive = false, mpv = emptyMap(), videoFormat = null, embyInfo = dolbyVision),
        )

        val hdr10Plus = EmbyStreamInfo(videoRangeType = "HDR10PLUS")
        assertEquals(
            PlaybackHdrType.HDR10_PLUS,
            resolveHdrType(isMpvActive = false, mpv = emptyMap(), videoFormat = null, embyInfo = hdr10Plus),
        )
    }

    @Test
    fun embyContainerAppearsInVideoRows() {
        val rows = buildVideoRows(
            request = request,
            format = null,
            mpv = emptyMap(),
            isMpvActive = false,
            embyInfo = EmbyStreamInfo(container = "matroska"),
            displayMode = null,
        )
        assertEquals("MATROSKA", rows.first { it.label == "容器" }.value)
    }

    @Test
    fun embyAudioBitDepthAppearsInAudioRows() {
        val rows = buildAudioRows(
            format = null,
            mpv = emptyMap(),
            isMpvActive = false,
            embyInfo = EmbyStreamInfo(
                audioBitDepth = 24,
                audioStreams = listOf(EmbyAudioStream(language = "chi", bitDepth = 24)),
            ),
        )
        assertEquals("24 bit", rows.first { it.label == "位深" }.value)
    }

    @Test
    fun multiTrackBitDepthFollowsSelectedLanguage() {
        val info = EmbyStreamInfo(
            audioStreams = listOf(
                EmbyAudioStream(language = "eng", bitDepth = 16),
                EmbyAudioStream(language = "chi", bitDepth = 24),
            ),
        )
        val rows = buildAudioRows(
            format = null,
            mpv = mapOf("current-tracks/audio/lang" to "chi"),
            isMpvActive = true,
            embyInfo = info,
        )
        assertEquals("24 bit", rows.first { it.label == "位深" }.value)
    }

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
