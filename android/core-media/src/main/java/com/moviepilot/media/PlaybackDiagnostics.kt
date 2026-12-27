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

/** 经边界确认、可以由用户手动跳过的一段影片。 */
internal data class PlaybackSkip(val label: String, val endMs: Long)

/** 有明确片段名和有效下一章才提供跳过，不推测时长或直接结束影片。 */
internal fun skipAt(chapters: List<PlaybackChapterDto>, positionMs: Long, durationMs: Long): PlaybackSkip? {
    val index = chapters.indexOfLast { it.startMs in 0L..positionMs }
    if (index < 0) return null
    val chapter = chapters[index]
    val end = chapters.getOrNull(index + 1)?.startMs ?: return null
    if (end <= positionMs + 1000 || end >= durationMs || end - chapter.startMs !in 5_000L..600_000L) return null
    val label = when (chapter.title.trim().lowercase()) {
        "opening", "opening credits", "op", "intro", "片头", "片头曲" -> "跳过片头"
        "ending", "end credits", "closing credits", "ed", "片尾", "片尾曲", "片尾字幕" -> "跳过片尾"
        "recap", "previously", "前情提要", "上集回顾" -> "跳过回顾"
        else -> return null
    }
    return PlaybackSkip(label, end)
}
