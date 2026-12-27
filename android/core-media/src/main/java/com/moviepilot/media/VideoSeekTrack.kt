package com.moviepilot.media

import com.moviepilot.rustbridge.PlaybackChapterDto
import kotlin.math.abs

/** 按滑块中心实际可用行程换算触点，预览和松手定位使用同一坐标系。 */
internal class VideoSeekTrack(private val width: Float, private val radius: Float, private val rtl: Boolean) {
    private val travel = (width - 2 * radius).coerceAtLeast(1f)

    /** 根据本次事件的绝对位置计算进度，支持反向布局及拖出边界。 */
    fun fraction(x: Float): Float =
        (((if (rtl) width - x else x) - radius) / travel).coerceIn(0f, 1f)

    /** 仅点按命中章节标记时吸附至最近的章节，分段视频需计入前面各段的总时长。 */
    fun hitChapter(x: Float, durationMs: Long, offsetMs: Long, chapters: List<PlaybackChapterDto>): PlaybackChapterDto? {
        if (durationMs <= 0 || chapters.isEmpty()) return null
        val touch = (if (rtl) width - x else x) - radius
        /** 用像素距离匹配标记，避免长片或短片改变可点击范围。 */
        fun distance(chapter: PlaybackChapterDto): Float =
            abs(touch - (chapter.startMs + offsetMs).toFloat() / durationMs * travel)
        return chapters.minByOrNull(::distance)?.takeIf { distance(it) <= 2 * radius }
    }
}
