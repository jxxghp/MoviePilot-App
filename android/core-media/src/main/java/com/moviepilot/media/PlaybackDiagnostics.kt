package com.moviepilot.media

import com.moviepilot.rustbridge.PlaybackChapterDto

/** 复制用报告只处理列举的枚举与数字，不接收原始标题、地址、设备标识、轨道文案或请求头。 */
internal object PlaybackDiagnostics {
    private val numeric = listOf(
        "video-params/w", "video-params/h", "container-fps", "estimated-vf-fps", "mp-fps",
        "video-bitrate", "audio-bitrate", "audio-params/channel-count", "audio-params/samplerate",
        "frame-drop-count", "decoder-frame-drop-count", "avsync", "demuxer-cache-duration", "cache-speed",
        "video-params/dolby-vision-profile", "audio-delay", "sub-delay",
    )
    private val codecs = setOf("hevc", "h264", "mpeg2video", "vp9", "av1", "avc", "h265", "aac",
        "ac3", "eac3", "dts", "dts-hd", "truehd", "flac", "opus", "mp3", "vorbis", "alac")
    private val labels = mapOf(
        "current-tracks/video/codec" to codecs,
        "current-tracks/audio/codec" to codecs,
        "audio-out-params/format" to setOf("s16", "s32", "float", "floatp", "spdif-ac3", "spdif-eac3",
            "spdif-dts", "spdif-dts-hd", "spdif-truehd"),
        "video-params/gamma" to setOf("pq", "hlg", "bt.1886", "srgb", "linear", "gamma2.2", "gamma2.4"),
        "hwdec-current" to setOf("no", "mediacodec-copy", "mediacodec"),
        "mp-render" to setOf("auto", "software", "software-retry", "seek-safe"),
        "current-ao" to setOf("audiotrack", "opensles"),
    )
    val keys = numeric + labels.keys + "mp-spdif"

    /** 从会话中的原始属性构建诊断，未知值直接丢弃。 */
    fun report(sdk: Int, route: String, failed: Boolean, metrics: Map<String, String?>): String = buildString {
        appendLine("MoviePilot Android API $sdk")
        appendLine(if (failed) "状态=播放失败" else "状态=播放会话")
        if (route in setOf("emby_hls", "server_lan", "server_wan", "strm_direct", "mp_proxy")) {
            appendLine("route=$route")
        }
        numeric.forEach { key ->
            val value = metrics[key]?.toDoubleOrNull()?.takeIf { it.isFinite() } ?: return@forEach
            appendLine("$key=$value")
        }
        labels.forEach { (key, supported) ->
            val value = metrics[key]?.lowercase()
            if (value in supported) appendLine("$key=$value")
        }
        val spdif = metrics["mp-spdif"]?.lowercase().orEmpty()
        if (spdif == "pcm" || spdif == "pcm (fallback)" || spdif.split(',').all { it in codecs }) {
            appendLine("spdif-allowed=$spdif")
        }
    }
}

private val INTRO_CHAPTER_TITLES = setOf(
    "opening", "opening credits", "op", "intro", "片头", "片头曲", "片頭", "片頭曲",
)

private val OUTRO_CHAPTER_TITLES = setOf(
    "ending", "ending credits", "end credits", "closing credits", "credits",
    "ed", "outro", "片尾", "片尾曲", "片尾字幕",
)

private val RECAP_CHAPTER_TITLES = setOf(
    "recap", "previously", "前情提要", "上集回顾",
)

/** 判断单个章节是否属于片头或片尾标记（用于剧集进度条精简展示）。 */
internal fun isIntroOrOutroChapter(chapter: PlaybackChapterDto): Boolean {
    val normalized = chapter.title.trim().lowercase()
    return normalized in INTRO_CHAPTER_TITLES || normalized in OUTRO_CHAPTER_TITLES
}

/**
 * 进度条上显示的章节标记过滤规则：
 * - 电影不显示任何章节圆点（完整章节仍保留在章节菜单中供手动跳转）；
 * - 剧集/动漫仅保留片头与片尾标记，过滤 Emby 定时切片与密集分镜点。
 */
internal fun seekBarChapters(
    request: MediaPlaybackRequest,
    durationMs: Long,
    offsetMs: Long,
): List<PlaybackChapterDto> {
    if (durationMs <= offsetMs) return emptyList()
    val isEpisode = request.seasonNumber != null ||
        request.episodeNumber != null ||
        !request.seriesName.isNullOrBlank()
    if (!isEpisode) return emptyList()
    return request.navigationChapters.filter { chapter ->
        chapter.startMs in 0 until (durationMs - offsetMs) && isIntroOrOutroChapter(chapter)
    }
}

/** 可跳过片段的类型，用于区分片头、片尾与前情提要的自动跳过与单集防重复策略。 */
internal enum class PlaybackSkipKind { Intro, Outro, Recap }

/** 经边界确认、可以由用户手动或自动跳过的一段影片。 */
internal data class PlaybackSkip(
    val label: String,
    val endMs: Long,
    val kind: PlaybackSkipKind = PlaybackSkipKind.Intro,
    val advanceToNextEpisode: Boolean = false,
    val fromCustomSettings: Boolean = false,
)

/** 有明确片段名和有效下一章才提供跳过，不推测时长或直接结束影片。 */
internal fun skipAt(chapters: List<PlaybackChapterDto>, positionMs: Long, durationMs: Long): PlaybackSkip? {
    val index = chapters.indexOfLast { it.startMs in 0L..positionMs }
    if (index < 0) return null
    val chapter = chapters[index]
    val end = chapters.getOrNull(index + 1)?.startMs ?: return null
    if (end <= positionMs + 1000 || end >= durationMs || end - chapter.startMs !in 5_000L..600_000L) return null
    return when (chapter.title.trim().lowercase()) {
        in INTRO_CHAPTER_TITLES -> PlaybackSkip("跳过片头", end, PlaybackSkipKind.Intro)
        in OUTRO_CHAPTER_TITLES -> if (chapter.startMs >= durationMs / 2L) PlaybackSkip("跳过片尾", end, PlaybackSkipKind.Outro) else null
        in RECAP_CHAPTER_TITLES -> PlaybackSkip("跳过回顾", end, PlaybackSkipKind.Recap)
        else -> null
    }
}

/**
 * 综合片源章节与本剧自定义片头/片尾设置计算当前可跳过片段：
 * 1. 用户显式设定的本剧自定义片头/片尾时长优先；
 * 2. 其次使用有明确下章边界的章节标记（片头/片尾/前情提要）；
 * 3. 若最后一个章节为片尾且存在下一集，则在片尾起点提供「跳过片尾 · 下一集」。
 */
internal fun resolvePlaybackSkip(
    chapters: List<PlaybackChapterDto>,
    positionMs: Long,
    durationMs: Long,
    hasNextEpisode: Boolean,
    custom: SeriesSkipSettings = SeriesSkipSettings(),
): PlaybackSkip? {
    if (durationMs <= 10_000L || positionMs < 0L) return null

    if (custom.hasCustomIntro) {
        val introEndMs = custom.introEndSec * 1_000L
        if (introEndMs < durationMs - 10_000L && positionMs in 0L until (introEndMs - 1_000L)) {
            return PlaybackSkip(
                label = "跳过片头",
                endMs = introEndMs,
                kind = PlaybackSkipKind.Intro,
                advanceToNextEpisode = false,
                fromCustomSettings = true,
            )
        }
    }

    if (custom.hasCustomOutro && hasNextEpisode) {
        val outroStartMs = (durationMs - custom.outroRemainingSec * 1_000L).coerceAtLeast(0L)
        if (outroStartMs > durationMs / 2L && positionMs >= outroStartMs && durationMs - positionMs > 1_000L) {
            return PlaybackSkip(
                label = "跳过片尾 · 下一集",
                endMs = durationMs,
                kind = PlaybackSkipKind.Outro,
                advanceToNextEpisode = true,
                fromCustomSettings = true,
            )
        }
    }

    skipAt(chapters, positionMs, durationMs)?.let { return it }

    if (hasNextEpisode && chapters.isNotEmpty()) {
        val lastIdx = chapters.indexOfLast { it.startMs in 0L..positionMs }
        if (lastIdx >= 0 && lastIdx == chapters.lastIndex) {
            val chapter = chapters[lastIdx]
            val outroLen = durationMs - chapter.startMs
            if (chapter.title.trim().lowercase() in OUTRO_CHAPTER_TITLES &&
                chapter.startMs > durationMs / 2L &&
                outroLen in 15_000L..600_000L &&
                durationMs - positionMs > 1_000L
            ) {
                return PlaybackSkip(
                    label = "跳过片尾 · 下一集",
                    endMs = durationMs,
                    kind = PlaybackSkipKind.Outro,
                    advanceToNextEpisode = true,
                    fromCustomSettings = false,
                )
            }
        }
    }

    return null
}
