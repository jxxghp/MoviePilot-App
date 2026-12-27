package com.moviepilot.media

import com.moviepilot.rustbridge.PlaybackChapterDto
import org.junit.Assert.*
import org.junit.Test

/** 手机触控、电视导航与预览采样范围回归。 */
class VideoSeekTrackTest {
    private val track = VideoSeekTrack(1212f, 6f, false)

    /** 快速抬手时使用终点坐标，不能停在上一帧的移动位置。 */
    @Test fun releaseUsesAbsolutePositionInEitherDirection() {
        assertEquals(80_000L, (track.fraction(806f) * 120_000L).toLong())
        assertEquals(86_000L, (track.fraction(866f) * 120_000L).toLong())
        assertEquals(12_000L, (track.fraction(126f) * 120_000L).toLong())
        assertEquals(0f, track.fraction(-100f), 0f)
        assertEquals(1f, track.fraction(1400f), 0f)
        assertEquals(track.fraction(866f), VideoSeekTrack(1212f, 6f, true).fraction(346f), 0f)
    }

    /** 章节重叠时选择最近标记，分段与反向布局均按实际时间轴处理。 */
    @Test fun chapterHitAccountsForPartOffsetAndTouchRadius() {
        val chapters = listOf(PlaybackChapterDto(10_000L, "开始"), PlaybackChapterDto(11_000L, "正片"))
        assertEquals(chapters.last(), track.hitChapter(615f, 120_000, 50_000, chapters))
        assertEquals(chapters.first(), VideoSeekTrack(1212f, 6f, true).hitChapter(606f, 120_000, 50_000, chapters))
        assertNull(track.hitChapter(630f, 120_000, 50_000, chapters))
        assertNull(track.hitChapter(615f, 0, 50_000, chapters))
    }

    /** 长片采样点可供预览，不能抢占进度条或阻止切换下一集。 */
    @Test fun previewSamplesStayOutOfNavigation() {
        val samples = List(101) { PlaybackChapterDto(it * 60_500L, "预览 ${it * 60_500L / 60_000} 分钟", "preview") }
        val local = MediaPlaybackRequest("", "正片", serverType = "local", chapters = samples)
        assertTrue(local.navigationChapters.isEmpty())
        assertEquals(samples, local.chapters)
        assertTrue(local.copy(server = "MoviePilot Local", serverType = "").navigationChapters.isEmpty())
        assertEquals(samples, local.copy(server = "MoviePilot Local", serverType = "emby").navigationChapters)
        val real = samples[0].copy(previewOnly = false)
        val sample = samples[1].copy(previewOnly = true, title = "缩略图")
        assertEquals(listOf(real), local.copy(chapters = listOf(real, sample)).navigationChapters)
        val named = PlaybackChapterDto(1000, "预览 2 分钟")
        val story = PlaybackChapterDto(90_000, "正片")
        assertEquals(listOf(named, story), local.copy(chapters = listOf(named, samples[1], story)).navigationChapters)
    }
}
