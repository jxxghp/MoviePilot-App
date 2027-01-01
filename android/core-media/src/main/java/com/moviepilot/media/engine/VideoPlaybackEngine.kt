package com.moviepilot.media.engine

import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import com.moviepilot.media.MediaPlaybackRequest
import java.util.concurrent.atomic.AtomicReference

/**
 * 视频播放内核统一契约：由全能增强内核（[MpvPlaybackEngine]）与硬件直出内核（[ExoPlaybackEngine]）共同实现。
 * 播放器界面与信息面板仅依赖该接口，支持设置页切换、播放中即时切换及解码异常自动回退。
 */
interface VideoPlaybackEngine {
    /** 内核标识（`"exo"` 或 `"mpv"`）。 */
    val engineName: String

    /** 供系统 `MediaSession` 绑定的 Media3 `Player` 实例。 */
    val sessionPlayer: Player

    /** 当前是否正在播放。 */
    val isPlaying: Boolean

    /** 当前播放位置（毫秒）。 */
    val positionMs: Long

    /** 当前媒体总时长（毫秒）。 */
    val durationMs: Long

    /** 当前音频同步偏移量（毫秒）。 */
    val audioDelayMs: Int

    /** 当前启用的副字幕轨道 ID（未启用或当前内核不支持时为 `null`）。 */
    val secondarySubtitle: String?

    /** 当前内核是否支持动态调整音频延迟。 */
    val supportsAudioDelay: Boolean
        get() = true

    /** 当前内核是否支持动态调整字幕时间差。 */
    val supportsSubtitleDelay: Boolean
        get() = true

    /** 当前内核是否支持同时叠加第二字幕轨道。 */
    val supportsSecondarySubtitle: Boolean
        get() = true

    /** 开始或继续播放。 */
    fun play()

    /** 暂停播放。 */
    fun pause()

    /** 跳转至指定毫秒位置。 */
    fun seekTo(targetMs: Long)

    /** 调节本实例音量（`0f..1f`）。 */
    fun setVolume(volume: Float)

    /** 设置播放倍速。 */
    fun setSpeed(speed: Float)

    /** 是否循环播放当前媒体（用于蓝光菜单背景）。 */
    fun setLoopFile(loop: Boolean)

    /** 实时调整文本/ASS 字幕缩放比例。 */
    fun setSubtitleScale(scale: Float)

    /** 实时调整字幕时间差（秒，正值延后）。 */
    fun setSubtitleDelay(delaySeconds: Float)

    /** 按毫秒调整音频同步偏移量。 */
    fun setAudioOffset(ms: Int)

    /** 选择或关闭第二字幕轨道（`null` 表示关闭）。 */
    fun selectSecondarySubtitle(id: String?)

    /** 设置视频画面比例模式（`0` = 自适应，`1` = 铺满裁剪，`2` = 拉伸填充）。 */
    fun setResizeMode(modeIndex: Int)

    /** 切换音轨。 */
    fun selectAudioTrack(trackId: String)

    /** 切换字幕轨道。 */
    fun selectSubtitleTrack(trackId: String)

    /** 关闭所有字幕显示。 */
    fun disableSubtitles()

    /** 动态挂载已预取落盘的外挂字幕文件。 */
    fun addExternalSubtitleFile(
        localFilePath: String,
        title: String,
        language: String,
        select: Boolean,
    )

    /** 根据本地字幕路径查询其已分配的轨道 ID。 */
    fun findTrackIdForExternalFile(localFilePath: String): String?

    /** 外挂字幕加载失败时重新触发内嵌中文字幕自动选择。 */
    fun reapplyAutoSubtitleFallback()

    /** 切换线路并重新加载流。 */
    fun reloadWithRoute(url: String, headers: Map<String, String>, positionMs: Long = this.positionMs)

    /** 刷新帧率匹配与音频输出配置。 */
    fun refreshOutput()

    /** 批量读取播放信息面板所需的实时属性。 */
    fun readInfoProperties(keys: List<String>): Map<String, String?>

    /** 更新系统媒体会话元数据。 */
    fun updateMetadata(item: MediaItem)

    /** 释放当前内核占用的全部解码与网络资源。 */
    fun release()
}

/** ISO-639 语言代码转中文；未知代码保留原值。 */
internal fun trackLanguageLabel(code: String?): String? {
    if (code.isNullOrBlank()) return null
    return when (code.trim().lowercase()) {
        "jpn", "ja" -> "日语"
        "zho", "chi", "zh", "cmn", "chs", "cht" -> "中文"
        "eng", "en" -> "英语"
        "kor", "ko" -> "韩语"
        "yue" -> "粤语"
        "fra", "fre", "fr" -> "法语"
        "deu", "ger", "de" -> "德语"
        "spa", "es" -> "西班牙语"
        "ita", "it" -> "意大利语"
        "rus", "ru" -> "俄语"
        "por", "pt" -> "葡萄牙语"
        "tha", "th" -> "泰语"
        "und" -> null
        else -> code.trim().uppercase()
    }
}

/** 蓝光 M2TS 裸流缺少内嵌语言标签时，从 MPLS STN 展示文案前缀反推 ISO-639 语言代码。 */
internal fun inferLanguageCodeFromHint(hint: String?): String? {
    val head = hint?.substringBefore(" · ")?.trim()?.takeIf { it.isNotBlank() } ?: return null
    return when (head.lowercase()) {
        "中文", "简体", "繁体", "国语", "普通话" -> "zho"
        "粤语" -> "yue"
        "英语" -> "eng"
        "日语" -> "jpn"
        "韩语" -> "kor"
        "法语" -> "fra"
        "德语" -> "deu"
        "西班牙语" -> "spa"
        "意大利语" -> "ita"
        "俄语" -> "rus"
        "葡萄牙语" -> "por"
        "泰语" -> "tha"
        else -> head.takeIf { it.matches(Regex("[a-zA-Z]{2,3}")) }?.lowercase()
    }
}

/** 把 MPV/FFmpeg/Media3 编码名映射成简洁展示名。 */
internal fun friendlyTrackCodec(codec: String?, type: String): String? {
    val raw = codec?.trim()?.takeIf { it.isNotBlank() } ?: return null
    return when (raw.lowercase()) {
        "hdmv_pgs_subtitle", "pgs", "hdmv_pgs", "application/pgs" -> "PGS"
        "dvd_subtitle", "dvdsub", "application/vobsub" -> "DVD"
        "dvb_subtitle", "dvbsub", "application/dvbsubs" -> "DVB"
        "subrip", "srt", "application/x-subrip" -> "SRT"
        "ass", "ssa", "text/x-ssa" -> "ASS"
        "webvtt", "vtt", "text/vtt" -> "VTT"
        "ttml", "application/ttml+xml" -> "TTML"
        "mov_text", "tx3g", "application/x-quicktime-tx3g" -> "TEXT"
        "truehd", "mlp", "audio/true-hd" -> "TrueHD"
        "eac3", "audio/eac3", "audio/eac3-joc" -> "EAC3"
        "ac3", "audio/ac3" -> "AC3"
        "dts", "dca", "audio/vnd.dts" -> "DTS"
        "dts-hd", "dtshd", "dts_hd", "audio/vnd.dts.hd" -> "DTS-HD"
        "dts-hd ma", "dtshd_ma" -> "DTS-HD MA"
        "dts:x", "audio/vnd.dts.uhd;profile=p2" -> "DTS:X"
        "aac", "audio/mp4a-latm" -> "AAC"
        "flac", "audio/flac" -> "FLAC"
        "opus", "audio/opus" -> "Opus"
        "alac", "audio/alac" -> "ALAC"
        "vorbis", "audio/vorbis" -> "Vorbis"
        "mp3", "audio/mpeg" -> "MP3"
        "lpcm", "pcm_s16le", "pcm_s24le", "pcm_bluray", "audio/raw" -> "LPCM"
        "h264", "avc", "video/avc" -> "H.264"
        "hevc", "h265", "video/hevc" -> "H.265"
        "video/dolby-vision" -> "DV"
        "video/av01", "av1" -> "AV1"
        "video/x-vnd.on2.vp9", "vp9" -> "VP9"
        "vc-1", "vc1", "video/wvc1" -> "VC-1"
        "mpeg2video", "video/mpeg2" -> "MPEG-2"
        else -> raw.substringAfter('/').uppercase().take(12)
    }.takeIf { type != "sub" || it != "NONE" }
}

/** 用声道数区分同一编码的多条音轨，例如「DTS · 5.1」与「DTS · 2.0」。 */
internal fun trackChannelLabel(channels: Int?): String? = when (channels) {
    1 -> "单声道"
    2 -> "2.0"
    6 -> "5.1"
    8 -> "7.1"
    else -> null
}

/**
 * 成对恢复当前播放会话正在使用的流 URL 与请求头，避免内核手动切换或回退时丢失已切换的备用线路。
 */
internal fun resolveInitialStreamRoute(
    request: MediaPlaybackRequest,
    activeStreamRouteRef: AtomicReference<Pair<String, Map<String, String>>>,
): Pair<String, Map<String, String>> {
    val active = activeStreamRouteRef.get()
    return if (active != null && active.first.isNotBlank()) {
        active.first to active.second
    } else {
        request.url to request.streamHeaders
    }
}
