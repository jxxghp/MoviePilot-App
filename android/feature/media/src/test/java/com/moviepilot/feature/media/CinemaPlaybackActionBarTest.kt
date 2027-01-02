package com.moviepilot.feature.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 验证影院播放胶囊时间码、进度钳位及 Hero 元数据格式化工具的边界行为。 */
class CinemaPlaybackActionBarTest {
    @Test
    fun formatCinemaTimecodePadsHoursMinutesSeconds() {
        assertEquals("00:00:00", formatCinemaTimecode(0L))
        assertEquals("00:00:00", formatCinemaTimecode(-5000L))
        assertEquals("00:15:15", formatCinemaTimecode(15 * 60_000L + 15_000L))
        assertEquals("02:29:05", formatCinemaTimecode((2 * 3600L + 29 * 60L + 5L) * 1000L))
    }

    @Test
    fun computeCinemaProgressFractionClampsActiveResumeAndHidesWhenPlayed() {
        // 已观看或无续播点时不渲染内嵌进度条
        assertEquals(0f, computeCinemaProgressFraction(900_000L, 5_400_000L, 16.0, isPlayed = true), 0.0001f)
        assertEquals(0f, computeCinemaProgressFraction(0L, 5_400_000L, 16.0, isPlayed = false), 0.0001f)

        // 起步阶段（1%）钳位至 8% 保证视觉可见
        assertEquals(0.08f, computeCinemaProgressFraction(60_000L, 6_000_000L, 1.0, isPlayed = false), 0.0001f)

        // 正常进度精确映射
        assertEquals(0.50f, computeCinemaProgressFraction(3_000_000L, 6_000_000L, 50.0, isPlayed = false), 0.0001f)

        // 临近片尾（99%）钳位至 95%
        assertEquals(0.95f, computeCinemaProgressFraction(5_940_000L, 6_000_000L, 99.0, isPlayed = false), 0.0001f)

        // 缺失总时长时回退 playedPercentage
        assertEquals(0.32f, computeCinemaProgressFraction(600_000L, null, 32.0, isPlayed = false), 0.0001f)
    }

    @Test
    fun formatHeroSpecHelpersProduceCleanStrings() {
        assertEquals("2026年12月16日", formatCinemaPremiereDate("2026-12-16T00:00:00.000Z", "2026"))
        assertEquals("2026年5月3日", formatCinemaPremiereDate("2026-05-03", "2026"))
        assertEquals("2026", formatCinemaPremiereDate("", "2026"))
        assertNull(formatCinemaPremiereDate("", ""))

        assertEquals("2 小时 29 分钟", formatCinemaDuration((2 * 60 + 29) * 60_000L))
        assertEquals("2 小时", formatCinemaDuration(120 * 60_000L))
        assertEquals("45 分钟", formatCinemaDuration(45 * 60_000L))
        assertNull(formatCinemaDuration(0L))

        assertEquals("24FPS", formatCinemaFrameRate("23.976"))
        assertEquals("24FPS", formatCinemaFrameRate("24.0"))
        assertEquals("60FPS", formatCinemaFrameRate("59.94 fps"))
        assertNull(formatCinemaFrameRate(""))

        assertEquals("30.26G", formatCinemaCompactFileSize((30.26 * 1024 * 1024 * 1024).toLong()))
        assertEquals("512M", formatCinemaCompactFileSize(512L * 1024 * 1024))
        assertNull(formatCinemaCompactFileSize(0L))
    }
}
