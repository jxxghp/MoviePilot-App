package com.moviepilot.media.playinfo

import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.PowerManager
import android.os.Process
import android.util.Log
import android.view.Display
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.engine.MpvPlaybackEngine
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** 原生内核的实时指标：丢帧累计与解码器名，由播放器回调直接写入。 */
class NativePlaybackMetrics {
    var droppedFrames by mutableIntStateOf(0)
    var decoderName by mutableStateOf("")

    val listener: AnalyticsListener = object : AnalyticsListener {
        /** 累计当前片源各采样周期的丢帧。 */
        override fun onDroppedVideoFrames(
            eventTime: AnalyticsListener.EventTime,
            droppedFrames: Int,
            elapsedMs: Long,
        ) {
            this@NativePlaybackMetrics.droppedFrames += droppedFrames
        }

        /** 只记录本次内核实际使用的解码器。 */
        override fun onVideoDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) {
            this@NativePlaybackMetrics.decoderName = decoderName
        }
    }
}

/**
 * 面板可见时每 500ms 采样一次；关闭即停，不常驻后台。
 *
 * 原生内核顺带挂上 [AnalyticsListener] 统计丢帧与解码器名，与面板显隐无关（非常轻）。
 */
@Composable
fun rememberPlaybackInfoSnapshot(
    request: MediaPlaybackRequest,
    exoPlayer: ExoPlayer?,
    mpvEngine: MpvPlaybackEngine?,
    isMpvActive: Boolean,
    visible: Boolean,
    refreshKey: Int = 0,
    sourceGeneration: Int = 0,
): PlaybackInfoSnapshot {
    val context = LocalContext.current
    val metrics = remember(exoPlayer, request, sourceGeneration) { NativePlaybackMetrics() }

    DisposableEffect(exoPlayer, metrics) {
        val listener = metrics.listener
        exoPlayer?.addAnalyticsListener(listener)
        onDispose { runCatching { exoPlayer?.removeAnalyticsListener(listener) } }
    }

    var snapshot by remember(metrics, mpvEngine, visible, refreshKey) { mutableStateOf(PlaybackInfoSnapshot()) }
    var embyInfo by remember(request, sourceGeneration) { mutableStateOf<EmbyStreamInfo?>(null) }
    var lastLoggedBitDepth by remember(request.url) { mutableStateOf<String?>(null) }
    // 探测是异步完成的：轮询每帧读取最新值，避免长驻协程捕获首次的 null。
    val latestEmbyInfo = rememberUpdatedState(embyInfo)
    LaunchedEffect(visible, request, sourceGeneration) {
        if (!visible || request.activeRouteKind == "emby_hls" || embyInfo != null) return@LaunchedEffect
        embyInfo = runCatching { fetchEmbyStreamInfo(request) }.getOrNull()
    }
    // refreshKey 用于切轨/切内核后立即刷新，不必等下一次 500ms 轮询。
    // embyInfo 进键：探测返回后重启采样，DV / HDR10+ / 容器 / 位深立即补进快照。
    LaunchedEffect(visible, isMpvActive, exoPlayer, mpvEngine, metrics, refreshKey, embyInfo) {
        if (!visible) return@LaunchedEffect
        var sampledMpvFormat: String? = null
        while (true) {
            // 任何一次采集失败（播放器刚释放、mpv 尚未初始化）都不能终止轮询，否则数值会永久停在 “—”。
            val latest = runCatching {
                val mpvValues = if (isMpvActive && mpvEngine != null) {
                    withContext(Dispatchers.IO) { mpvEngine.readInfoProperties(MPV_KEYS) }
                } else {
                    emptyMap()
                }
                sampledMpvFormat = mpvValues["audio-params/format"]
                samplePlaybackInfoTick(embyInfoProvider = { latestEmbyInfo.value }) { info ->
                    collectPlaybackInfo(
                        context = context,
                        request = request,
                        exoPlayer = exoPlayer,
                        mpvValues = mpvValues,
                        isMpvActive = isMpvActive,
                        metrics = metrics,
                        mpvEngine = mpvEngine,
                        embyInfo = info,
                    )
                }
            }.getOrNull()
            if (latest != null) {
                snapshot = latest
                // 只在位深变化时记一行，便于现场定位“为什么显示 —”。
                val bitDepth = latest.audioRows.firstOrNull { it.label == "位深" }?.value
                if (bitDepth != lastLoggedBitDepth) {
                    lastLoggedBitDepth = bitDepth
                    Log.i(
                        "PlaybackInfo",
                        "audio bitDepth=$bitDepth mpv=$isMpvActive mpvFormat=$sampledMpvFormat " +
                            "emby=${latestEmbyInfo.value?.audioBitDepth} " +
                            "streams=${latestEmbyInfo.value?.audioStreams?.size}",
                    )
                }
            }
            delay(500L)
        }
    }
    return snapshot
}

/** 采样一次面板快照；Emby 静态信息由 provider 每次实时读取，供轮询与回归测试复用。 */
internal fun samplePlaybackInfoTick(
    embyInfoProvider: () -> EmbyStreamInfo?,
    collect: (EmbyStreamInfo?) -> PlaybackInfoSnapshot,
): PlaybackInfoSnapshot = collect(embyInfoProvider())

/** 汇总一次快照；所有字段缺失时保留该行并渲染占位符。 */
fun collectPlaybackInfo(
    context: Context,
    request: MediaPlaybackRequest,
    exoPlayer: ExoPlayer?,
    mpvValues: Map<String, String?>,
    isMpvActive: Boolean,
    metrics: NativePlaybackMetrics,
    mpvEngine: MpvPlaybackEngine? = null,
    embyInfo: EmbyStreamInfo? = null,
): PlaybackInfoSnapshot {
    val videoFormat = if (isMpvActive) null else selectedFormat(exoPlayer, C.TRACK_TYPE_VIDEO)
    val audioFormat = if (isMpvActive) null else selectedFormat(exoPlayer, C.TRACK_TYPE_AUDIO)
    val mpv = mpvValues

    val hdrType = resolveHdrType(isMpvActive, mpv, videoFormat, embyInfo)
    val imax = request.title.contains("IMAX", ignoreCase = true) ||
        request.fileName.orEmpty().contains("IMAX", ignoreCase = true)

    val videoRows = buildVideoRows(request, videoFormat, mpv, isMpvActive, embyInfo, deviceDisplayModeLabel(context))
    val audio = selectedEmbyAudio(audioFormat, mpv, isMpvActive, embyInfo)
    val audioRows = buildAudioRows(audioFormat, mpv, isMpvActive, embyInfo, audio)
    val realtimeRows = buildRealtimeRows(exoPlayer, mpv, isMpvActive, metrics)
    val blurayRows = buildBlurayRows(request)
    val systemRows = buildSystemRows(context)

    val codecName = if (isMpvActive) {
        mpv["current-tracks/audio/codec"] ?: audioFormat?.let { codecLabel(it.sampleMimeType) }
    } else {
        audioFormat?.let { codecLabel(it.sampleMimeType) }
    }
    val channelCount = (if (isMpvActive) mpv["audio-params/channel-count"]?.toIntOrNull() else audioFormat?.channelCount)
        ?.takeIf { it > 0 } ?: audio?.channels
    val channelLayout = (if (isMpvActive) mpv["audio-params/channel-layout"] else null) ?: audio?.channelLayout
    val audioTitle = if (isMpvActive) mpv["current-tracks/audio/title"] else audioFormat?.label
    val spatial = spatialAudioLabel(codecName, audioTitle, channelLayout)
        ?: audio?.spatialFormat?.let(::spatialFromEmby)
    val atmos = spatial?.contains("Atmos", ignoreCase = true) == true
    val dtsx = spatial?.contains("DTS:X", ignoreCase = true) == true
    val auro3d = spatial?.contains("Auro", ignoreCase = true) == true
    val audioBadges = listOfNotNull(audioBadgeRes(codecName, atmos, dtsx, auro3d, imax))
    val hasRange = hdrType != PlaybackHdrType.SDR || videoFormat?.colorInfo != null ||
        !mpv["video-params/gamma"].isNullOrBlank() || embyInfo?.videoRangeType.equals("SDR", true)
    val hdrBadges = if (hasRange) listOfNotNull(hdrBadgeRes(hdrType, imax)) else emptyList()

    return PlaybackInfoSnapshot(
        headerSubtitle = buildHeaderSubtitle(context, request, isMpvActive),
        fileName = request.fileName?.takeIf { it.isNotBlank() }
            ?: request.url.takeIf { it.startsWith("file", ignoreCase = true) }?.substringAfterLast('/'),
        hdrType = hdrType,
        videoRows = videoRows,
        hdrBadges = hdrBadges,
        audioRows = audioRows,
        audioBadges = audioBadges,
        channelCount = channelCount,
        channelLayout = channelLayout,
        realtimeRows = realtimeRows,
        blurayRows = blurayRows,
        systemRows = systemRows,
    )
}

private val MPV_KEYS = listOf(
    "video-params/w",
    "video-params/h",
    "video-params/pixelformat",
    "video-params/primaries",
    "video-params/gamma",
    "video-params/hdr10",
    "video-params/hdr10-plus",
    "video-params/dolby-vision",
    "video-params/dolby-vision-profile",
    "video-params/dolby-vision-level",
    "video-params/max-luma",
    "video-params/min-luma",
    "video-params/max-cll",
    "video-params/max-fall",
    "container-fps",
    "file-format",
    "estimated-vf-fps",
    "video-bitrate",
    "audio-bitrate",
    "audio-params/channel-count",
    "audio-params/channel-layout",
    "audio-params/samplerate",
    "audio-params/format",
    "current-tracks/video/codec",
    "current-tracks/audio/codec",
    "current-tracks/audio/lang",
    "current-tracks/audio/title",
    "frame-drop-count",
    "avsync",
    "demuxer-cache-duration",
    "cache-speed",
    "hwdec-current",
    "target-trc",
    "target-prim",
)

/** 取 Media3 当前选中的轨道格式；播放器未就绪或未选轨时返回 null。 */
internal fun selectedFormat(player: ExoPlayer?, trackType: Int): Format? {
    val tracks = runCatching { player?.currentTracks }.getOrNull() ?: return null
    tracks.groups.forEach { group ->
        if (group.type != trackType) return@forEach
        for (index in 0 until group.length) {
            if (group.isTrackSelected(index)) return group.getTrackFormat(index)
        }
    }
    return null
}

/** 判定片源 HDR 类型：优先内核实时参数，再用 Emby 静态信息向上修正 DV / HDR10+。 */
internal fun resolveHdrType(
    isMpvActive: Boolean,
    mpv: Map<String, String?>,
    videoFormat: Format?,
    embyInfo: EmbyStreamInfo?,
): PlaybackHdrType {
    val base = if (isMpvActive) {
        when {
            mpv.truthy("video-params/dolby-vision") ||
                !mpv["video-params/dolby-vision-profile"].isNullOrBlank() -> PlaybackHdrType.DOLBY_VISION
            mpv.truthy("video-params/hdr10-plus") -> PlaybackHdrType.HDR10_PLUS
            mpv["video-params/gamma"].orEmpty().lowercase().contains("hlg") -> PlaybackHdrType.HLG
            mpv.truthy("video-params/hdr10") ||
                mpv["video-params/gamma"].orEmpty().lowercase().let {
                    it.contains("pq") || it.contains("st2084")
                } -> PlaybackHdrType.HDR10
            else -> PlaybackHdrType.SDR
        }
    } else {
        when (videoFormat?.colorInfo?.colorTransfer) {
            C.COLOR_TRANSFER_ST2084 -> PlaybackHdrType.HDR10
            C.COLOR_TRANSFER_HLG -> PlaybackHdrType.HLG
            else -> PlaybackHdrType.SDR
        }
    }
    // Emby 静态信息只向上修正：MKV 里的 DV 声明、HDR10+ 标记常是 mpv / Media3 漏检的那部分。
    val rangeType = embyInfo?.videoRangeType.orEmpty().uppercase(Locale.US)
    return when {
        base == PlaybackHdrType.DOLBY_VISION -> base
        rangeType.contains("DOVI") || embyInfo?.dvProfile != null -> PlaybackHdrType.DOLBY_VISION
        base == PlaybackHdrType.HDR10_PLUS -> base
        rangeType.contains("HDR10PLUS") || embyInfo?.hdr10Plus == true -> PlaybackHdrType.HDR10_PLUS
        else -> base
    }
}

/** 组装视频分组行：分辨率、编码、像素格式/位深、帧率、码率、色彩，DV 时追加 Profile / Level。 */
internal fun buildVideoRows(
    request: MediaPlaybackRequest,
    format: Format?,
    mpv: Map<String, String?>,
    isMpvActive: Boolean,
    embyInfo: EmbyStreamInfo?,
    displayMode: String?,
): List<InfoRow> {
    val mpvWidth = mpv["video-params/w"]?.toIntOrNull()?.takeIf { it > 0 }
    val mpvHeight = mpv["video-params/h"]?.toIntOrNull()?.takeIf { it > 0 }
    val width = mpvWidth ?: format?.width?.takeIf { it > 0 }
    val height = mpvHeight ?: format?.height?.takeIf { it > 0 }
    val pixelFormat = if (isMpvActive) mpv["video-params/pixelformat"] else null
    val bitDepth = when {
        pixelFormat != null -> bitDepthFromPixelFormat(pixelFormat)
        else -> embyInfo?.videoBitDepth
    }
    val fps = if (isMpvActive) {
        mpv["container-fps"]?.toDoubleOrNull() ?: mpv["estimated-vf-fps"]?.toDoubleOrNull()
    } else {
        format?.frameRate?.takeIf { it > 0f }?.toDouble() ?: embyInfo?.frameRate
    }
    val bitrate = if (isMpvActive) {
        mpv["video-bitrate"]?.toDoubleOrNull()?.toLong()
    } else {
        format?.bitrate?.takeIf { it > 0 }?.toLong() ?: embyInfo?.videoBitRate
    }
    val eotf = when {
        isMpvActive -> mpv["video-params/gamma"]?.let(::transferLabel)
        else -> format?.colorInfo?.colorTransfer?.let(::transferLabel) ?: embyInfo?.colorTransfer?.let(::transferLabel)
    }
    val primaries = when {
        isMpvActive -> mpv["video-params/primaries"]?.let(::primariesLabel)
        else -> format?.colorInfo?.colorSpace?.let(::primariesLabel) ?: embyInfo?.colorPrimaries?.let(::primariesLabel)
    }
    val codec = if (isMpvActive) {
        videoCodecLabel(mpv["current-tracks/video/codec"])
    } else {
        codecLabel(format?.sampleMimeType) ?: format?.codecs
    }

    val rows = mutableListOf(
        InfoRow("显示模式", displayMode),
        InfoRow("容器", containerLabel(request, format, mpv, isMpvActive, embyInfo)),
        InfoRow("分辨率", if (width != null && height != null) "$width×$height" else null),
        InfoRow("编码", codec),
        InfoRow(
            "像素格式",
            listOfNotNull(pixelFormat, bitDepth?.let { "$it bit" })
                .joinToString(" · ")
                .takeIf { it.isNotBlank() },
        ),
        InfoRow("帧率", fps?.let { formatFps(it) }),
        InfoRow("码率", formatBitrate(bitrate)),
        InfoRow("色彩", listOfNotNull(primaries, eotf).joinToString(" / ").takeIf { it.isNotBlank() }),
    )
    // DV 的 Profile / Level 只有 Emby 静态信息能给，非 DV 片源不占行位。
    embyInfo?.dvProfile?.let { rows += InfoRow("DV Profile", "Profile $it") }
    embyInfo?.dvLevel?.let { rows += InfoRow("DV Level", it.toString()) }
    return rows
}

/** 计算当前播放进度文案；时长未知时只显示已播时间。 */
private fun playbackClock(
    exoPlayer: ExoPlayer?,
    mpvEngine: MpvPlaybackEngine?,
    isMpvActive: Boolean,
): String? {
    val position = if (isMpvActive) mpvEngine?.positionMs else exoPlayer?.currentPosition
    val duration = if (isMpvActive) {
        mpvEngine?.durationMs?.takeIf { it > 0 }
    } else {
        exoPlayer?.duration?.takeIf { it > 0 }
    }
    if (position == null || position < 0L) return null
    return if (duration != null) "${formatClock(position)} / ${formatClock(duration)}" else formatClock(position)
}

/** 毫秒转 mm:ss，超过一小时转 h:mm:ss。 */
private fun formatClock(ms: Long): String {
    val totalSeconds = ms / 1000
    val hours = totalSeconds / 3600
    val minutes = (totalSeconds % 3600) / 60
    val seconds = totalSeconds % 60
    return if (hours > 0) {
        "%d:%02d:%02d".format(Locale.US, hours, minutes, seconds)
    } else {
        "%02d:%02d".format(Locale.US, minutes, seconds)
    }
}

/** 组装音频分组行：编码、声道、采样率、位深、码率、语言、标题。 */
internal fun buildAudioRows(
    format: Format?,
    mpv: Map<String, String?>,
    isMpvActive: Boolean,
    embyInfo: EmbyStreamInfo?,
    audio: EmbyAudioStream? = selectedEmbyAudio(format, mpv, isMpvActive, embyInfo),
): List<InfoRow> {
    val codec = if (isMpvActive) {
        audioCodecLabel(mpv["current-tracks/audio/codec"] ?: mpv["audio-params/format"])
    } else {
        codecLabel(format?.sampleMimeType) ?: format?.codecs
    }
    val layout = (if (isMpvActive) mpv["audio-params/channel-layout"] else null) ?: audio?.channelLayout
    val channels = if (isMpvActive) {
        mpv["audio-params/channel-count"]?.toIntOrNull()
    } else {
        format?.channelCount
    }?.takeIf { it > 0 } ?: audio?.channels ?: channelCountFromLayout(layout)
    val sampleRate = if (isMpvActive) {
        mpv["audio-params/samplerate"]?.toIntOrNull()
    } else {
        format?.sampleRate
    }
    val bitrate = if (isMpvActive) {
        mpv["audio-bitrate"]?.toDoubleOrNull()?.toLong()
    } else {
        format?.bitrate?.takeIf { it > 0 }?.toLong()
    }
    val langRaw = if (isMpvActive) {
        mpv["current-tracks/audio/lang"]
    } else {
        format?.language
    }
    val titleRaw = if (isMpvActive) mpv["current-tracks/audio/title"] else format?.label
    val language = langRaw?.let(::languageLabel)
    val title = titleRaw
    // 优先 Emby 的源位深；mpv 的采样格式是解码后位深，标注「解码」避免误导。
    val bitDepth = audio?.bitDepth?.let { "$it bit" }
        ?: if (isMpvActive) {
            mpv["audio-params/format"]?.let(::audioSampleFormatLabel)?.let { "$it (解码)" }
        } else {
            media3PcmBitDepth(format)
        }

    return listOf(
        InfoRow("编码", codec),
        InfoRow("声道", channels?.let { count -> listOfNotNull(layout ?: channelLayoutLabel(count), "($count ch)").joinToString(" ") }),
        InfoRow("采样率", sampleRate?.takeIf { it > 0 }?.let { "${(it / 1000.0).toString().removeSuffix(".0")} kHz" }),
        InfoRow("位深", bitDepth),
        InfoRow("码率", formatBitrate(bitrate)),
        InfoRow("语言", language),
        InfoRow("标题", title),
    )
}

/** Emby 的对象音频标记转成面板文案。 */
private fun spatialFromEmby(raw: String): String? = when {
    raw.contains("atmos", true) -> "Atmos"
    raw.contains("dtsx", true) || raw.contains("dts:x", true) -> "DTS:X"
    raw.contains("auro", true) -> "Auro-3D"
    else -> null
}

/** 声道布局字符串反推声道数，Emby 只给布局不给数量时兜底。 */
private fun channelCountFromLayout(layout: String?): Int? {
    val parts = layout.orEmpty().split('.').mapNotNull { it.toIntOrNull() }
    if (parts.isEmpty()) return null
    // 7.1.2 = 7 + 1 + 2；2.0 = 2。
    return parts.sum()
}

/** 位深、布局和空间音频须来自同一轨道。多轨匹配不唯一时仅展示内核实测值。 */
internal fun selectedEmbyAudio(
    format: Format?,
    mpv: Map<String, String?>,
    isMpvActive: Boolean,
    info: EmbyStreamInfo?,
): EmbyAudioStream? {
    if (info == null) return null
    if (info.audioStreams.isEmpty()) {
        return EmbyAudioStream(channelLayout = info.channelLayout, bitDepth = info.audioBitDepth, spatialFormat = info.audioSpatialFormat)
    }
    val lang = (if (isMpvActive) mpv["current-tracks/audio/lang"] else format?.language)?.trim()?.let(::languageLabel)
    val title = (if (isMpvActive) mpv["current-tracks/audio/title"] else format?.label)?.trim()?.takeIf { it.isNotEmpty() }
    val channels = (if (isMpvActive) mpv["audio-params/channel-count"]?.toIntOrNull() else format?.channelCount)?.takeIf { it > 0 }
    val candidates = info.audioStreams.filter { track ->
        val language = track.language?.let(::languageLabel)
        (lang == null || language == null || lang == language) &&
            (channels == null || track.channels == null || track.channels == channels)
    }
    if (title != null) {
        val exact = candidates.filter { it.title.equals(title, ignoreCase = true) }
        if (exact.isNotEmpty()) return exact.singleOrNull()
        return candidates.singleOrNull { it.title?.contains(title, ignoreCase = true) == true }
            ?: candidates.singleOrNull()?.takeIf { it.title.isNullOrBlank() }
    }
    return candidates.singleOrNull()
}

/** Media3 播放 PCM 时的真实位深；压缩格式拿不到，由 Emby 静态信息补。 */
private fun media3PcmBitDepth(format: Format?): String? {
    if (format == null || format.sampleMimeType != "audio/raw") return null
    return when (format.pcmEncoding) {
        C.ENCODING_PCM_8BIT -> "8 bit"
        C.ENCODING_PCM_16BIT -> "16 bit"
        C.ENCODING_PCM_24BIT -> "24 bit"
        C.ENCODING_PCM_32BIT -> "32 bit"
        C.ENCODING_PCM_FLOAT -> "32 bit (float)"
        else -> null
    }
}

/** 组装实时分组行：mpv 取丢帧/缓冲/实时码率/硬解，Media3 取丢帧/缓冲/解码器名。 */
private fun buildRealtimeRows(
    exoPlayer: ExoPlayer?,
    mpv: Map<String, String?>,
    isMpvActive: Boolean,
    metrics: NativePlaybackMetrics,
): List<InfoRow> {
    if (isMpvActive) {
        val cache = mpv["demuxer-cache-duration"]?.toDoubleOrNull()?.let { "%.1f s".format(Locale.US, it) }
        return listOf(
            InfoRow("丢帧", mpv["frame-drop-count"]),
            InfoRow("缓冲", cache),
            InfoRow("实时码率", formatBitrate(mpv["video-bitrate"]?.toDoubleOrNull()?.toLong())),
            InfoRow("硬解", mpv["hwdec-current"]),
        )
    }
    val buffered = runCatching {
        exoPlayer?.let {
            ((it.bufferedPosition - it.currentPosition).coerceAtLeast(0L) / 1000.0)
        }?.let { "%.1f s".format(Locale.US, it) }
    }.getOrNull()
    return listOf(
        InfoRow("丢帧", metrics.droppedFrames.toString()),
        InfoRow("缓冲", buffered),
        InfoRow("硬解", metrics.decoderName.takeIf { it.isNotBlank() }),
    )
}

/** 蓝光原盘专属行：播放列表、章节、音轨与字幕数量；普通视频返回空。 */
private fun buildBlurayRows(request: MediaPlaybackRequest): List<InfoRow> {
    if (!request.isBlurayDisc) return emptyList()
    val playlist = request.fileName?.takeIf { it.isNotBlank() }
    return listOf(
        InfoRow("主标题", request.title.takeIf { it.isNotBlank() }),
        InfoRow("播放列表", playlist),
        InfoRow("章节", request.chapters.size.takeIf { it > 0 }?.let { "$it 个" }),
        InfoRow("音轨", request.audioTrackLabels.size.takeIf { it > 0 }?.let { "$it 条" }),
        InfoRow("字幕", request.subtitleTrackLabels.size.takeIf { it > 0 }?.let { "$it 条" }),
    )
}

/** 设备能力行；目前只有屏幕支持的 HDR 类型。 */
private fun buildSystemRows(context: Context): List<InfoRow> {
    return listOf(
        InfoRow("设备 HDR", deviceHdrLabel(context)),
    )
}

/** 面板标题副文案：来源（服务器 / 蓝光 / 本地）+ 内核 + 应用版本。 */
private fun buildHeaderSubtitle(
    context: Context,
    request: MediaPlaybackRequest,
    isMpvActive: Boolean,
): String {
    val source = when {
        request.isBlurayDisc -> "蓝光原盘"
        request.server.isNotBlank() -> listOfNotNull(
            request.server.takeIf { it.isNotBlank() },
            request.serverType.takeIf { it.isNotBlank() }?.uppercase(Locale.US),
        ).joinToString(" · ")
        else -> "本地文件"
    }
    val engine = if (isMpvActive) "MPV 内核" else "Media3 内核"
    val appVersion = runCatching {
        context.packageManager.getPackageInfo(context.packageName, 0).versionName
    }.getOrNull()
    return listOfNotNull(source, engine, appVersion?.let { "v$it" }).joinToString(" · ")
}

// ---------- 展示格式 ----------

private fun Map<String, String?>.truthy(key: String): Boolean {
    val value = this[key]?.lowercase() ?: return false
    return value == "yes" || value == "true" || value == "1"
}

/** 码率格式化：≥1 Mbps 保留两位小数，否则按 kbps 取整。 */
private fun formatBitrate(bps: Long?): String? {
    if (bps == null || bps <= 0L) return null
    return if (bps >= 1_000_000L) {
        "%.2f Mbps".format(Locale.US, bps / 1_000_000.0)
    } else if (bps >= 10_000L) {
        "%.0f kbps".format(Locale.US, bps / 1000.0)
    } else if (bps >= 1000L) {
        "%.2f kbps".format(Locale.US, bps / 1000.0)
    } else {
        "$bps bps"
    }
}

/** 帧率保留三位小数，整数帧率去掉多余的 .000。 */
private fun formatFps(fps: Double): String = "%.3f fps".format(Locale.US, fps).replace(".000 ", " ")

/** 视频编码名统一成常见写法（hevc -> HEVC、h264 -> H.264）。 */
private fun videoCodecLabel(raw: String?): String? {
    val key = raw?.lowercase(Locale.US)?.filter { it.isLetterOrDigit() } ?: return null
    if (key.isBlank()) return null
    return when {
        key.contains("hevc") || key.contains("h265") -> "HEVC"
        key.contains("h264") || key.contains("avc") -> "H.264"
        key.contains("av1") -> "AV1"
        key.contains("vp9") -> "VP9"
        key.contains("mpeg2") -> "MPEG-2"
        key.contains("vc1") -> "VC-1"
        else -> raw?.uppercase(Locale.US)
    }
}

/** 音频编码名统一成常见写法（dts -> DTS、truehd -> TrueHD）。 */
private fun audioCodecLabel(raw: String?): String? {
    val key = raw?.lowercase(Locale.US)?.filter { it.isLetterOrDigit() } ?: return null
    if (key.isBlank()) return null
    return when {
        key.contains("truehd") -> "TrueHD"
        key.contains("eac3") || key.contains("ddp") -> "Dolby Digital Plus"
        key.startsWith("ac3") || key.contains("dolbydigital") -> "Dolby Digital"
        key.contains("dts") || key.contains("dca") -> "DTS"
        key.contains("aac") -> "AAC"
        key.contains("flac") -> "FLAC"
        key.contains("opus") -> "Opus"
        key.contains("vorbis") -> "Vorbis"
        key.contains("pcm") || key.contains("lpcm") -> "PCM"
        else -> raw?.uppercase(Locale.US)
    }
}

private fun aspectRatio(width: Int?, height: Int?): String? {
    val w = width ?: return null
    val h = height ?: return null
    if (w <= 0 || h <= 0) return null
    var a = w
    var b = h
    while (b != 0) {
        val t = b
        b = a % b
        a = t
    }
    return "${w / a}:${h / a}"
}
/** 视频像素格式反推位深；nv12/nv21 名字里的 12 不代表位深，单独处理。 */
private fun bitDepthFromPixelFormat(pixelFormat: String): Int? {
    val key = pixelFormat.lowercase(Locale.US)
    // nv12 / nv21 是 8 bit 4:2:0，别把名字里的 12 当成位深。
    if (key.startsWith("nv12") || key.startsWith("nv21")) return 8
    return when {
        key.contains("p016") -> 16
        key.contains("p012") -> 12
        key.contains("p010") -> 10
        key.contains("16le") || key.contains("16be") -> 16
        key.contains("12le") || key.contains("12be") -> 12
        key.contains("10le") || key.contains("10be") -> 10
        else -> 8
    }
}

/** mpv 解码采样格式转位深文案；带 p 后缀的 planar 格式先归一。 */
private fun audioSampleFormatLabel(format: String): String? {
    // mpv 采样格式带 p 后缀表示 planar，如 floatp / s16p，先去掉再判断。
    val key = format.lowercase(Locale.US).removeSuffix("p")
    return when {
        key.startsWith("double") -> "64 bit"
        key.startsWith("float") || key.startsWith("flt") -> "32 bit"
        key.startsWith("s32") -> "32 bit"
        key.startsWith("s24") -> "24 bit"
        key.startsWith("s16") || key.startsWith("u16") -> "16 bit"
        key.startsWith("s8") || key.startsWith("u8") -> "8 bit"
        else -> null
    }
}

/** 传输特性短名（mpv 的字符串写法）。 */
private fun transferLabel(transfer: String): String? = when {
    transfer.contains("pq", true) || transfer.contains("2084", true) -> "PQ"
    transfer.contains("hlg", true) -> "HLG"
    transfer.contains("srgb", true) -> "sRGB"
    else -> null
}

/** 传输特性短名（Media3 的颜色常量）。 */
private fun transferLabel(transfer: Int): String? = when (transfer) {
    C.COLOR_TRANSFER_ST2084 -> "PQ"
    C.COLOR_TRANSFER_HLG -> "HLG"
    C.COLOR_TRANSFER_SDR -> "SDR"
    C.COLOR_TRANSFER_LINEAR -> "Linear"
    else -> null
}

/** 色彩原色短名（mpv 的字符串写法）。 */
private fun primariesLabel(raw: String): String? = when {
    raw.contains("2020", true) -> "BT.2020"
    raw.contains("709", true) -> "BT.709"
    raw.contains("601", true) -> "BT.601"
    raw.contains("dcip3", true) -> "DCI-P3"
    raw.contains("p3", true) -> "DCI-P3"
    else -> null
}

/** 色彩原色短名（Media3 的颜色常量）。 */
private fun primariesLabel(space: Int): String? = when (space) {
    C.COLOR_SPACE_BT2020 -> "BT.2020"
    C.COLOR_SPACE_BT709 -> "BT.709"
    C.COLOR_SPACE_BT601 -> "BT.601"
    else -> null
}

/** Media3 轨道 MIME 转常见编码短名。 */
private fun codecLabel(mimeType: String?): String? = when (mimeType) {
    null -> null
    "video/avc" -> "H.264"
    "video/hevc" -> "HEVC"
    "video/av01" -> "AV1"
    "video/x-vnd.on2.vp9" -> "VP9"
    "video/mp4v-es" -> "MPEG-4"
    "audio/mp4a-latm" -> "AAC"
    "audio/ac3" -> "Dolby Digital"
    "audio/eac3" -> "Dolby Digital Plus"
    "audio/true-hd" -> "Dolby TrueHD"
    "audio/vnd.dts" -> "DTS"
    "audio/vnd.dts.hd" -> "DTS-HD"
    "audio/flac" -> "FLAC"
    "audio/opus" -> "Opus"
    "audio/vorbis" -> "Vorbis"
    "audio/raw" -> "PCM"
    else -> mimeType.substringAfter('/').uppercase(Locale.US)
}

/** 容器名：蓝光原盘优先，其次 mpv、Emby、Media3 MIME，最后按 URL 后缀兜底。 */
private fun containerLabel(
    request: MediaPlaybackRequest,
    format: Format?,
    mpv: Map<String, String?>,
    isMpvActive: Boolean,
    embyInfo: EmbyStreamInfo?,
): String? {
    if (request.isBlurayDisc) return "蓝光原盘"
    // 优先级：mpv 的 file-format → Emby 的 Container → Media3 容器 MIME → URL 后缀。
    if (isMpvActive) normalizeContainer(mpv["file-format"])?.let { return it }
    normalizeContainer(embyInfo?.container)?.let { return it }
    val container = format?.containerMimeType
    if (!container.isNullOrBlank()) {
        return when (container) {
            "video/x-matroska" -> "MATROSKA"
            "video/mp2t" -> "MPEG-TS"
            "video/mp4" -> "MP4"
            else -> container.substringAfter('/').uppercase(Locale.US)
        }
    }
    return when {
        request.url.contains(".mkv", true) -> "MATROSKA"
        request.url.contains(".mp4", true) -> "MP4"
        request.url.contains(".ts", true) -> "MPEG-TS"
        else -> null
    }
}

/** 容器名归一：mpv/Emby 的写法差异很大，统一成常见大写短名。 */
private fun normalizeContainer(raw: String?): String? {
    val key = raw?.lowercase(Locale.US)?.trim() ?: return null
    if (key.isBlank()) return null
    return when {
        key.contains("webm") -> "WEBM"
        key.contains("matroska") || key == "mkv" -> "MATROSKA"
        key.contains("mp4") || key.contains("mov") -> "MP4"
        key.contains("mpegts") || key.contains("mpeg-ts") || key == "ts" -> "MPEG-TS"
        key.contains("avi") -> "AVI"
        key.contains("flv") -> "FLV"
        key.contains("mpeg") -> "MPEG"
        else -> raw.uppercase(Locale.US)
    }
}

/** 声道数转常见布局名；无法映射时返回 null 由调用方退回声道数。 */
private fun channelLayoutLabel(channels: Int): String? = when (channels) {
    1 -> "1.0"
    2 -> "2.0"
    3 -> "2.1"
    4 -> "4.0"
    6 -> "5.1"
    7 -> "6.1"
    8 -> "7.1"
    10 -> "7.1.2"
    12 -> "7.1.2"
    else -> null
}

/** 语言代码转中文名；未知代码原样大写。 */
private fun languageLabel(code: String): String? {
    val normalized = code.lowercase(Locale.US)
    if (normalized.isBlank() || normalized == "und") return null
    return when (normalized) {
        "zh", "chi", "zho", "cmn" -> "中文"
        "en", "eng" -> "英语"
        "ja", "jpn" -> "日语"
        "ko", "kor" -> "韩语"
        "fr", "fra", "fre" -> "法语"
        "de", "deu", "ger" -> "德语"
        "es", "spa" -> "西班牙语"
        "ru", "rus" -> "俄语"
        else -> code.uppercase(Locale.US)
    }
}

/** 从编码、标题、声道布局里识别对象音频（Atmos / DTS:X / Auro-3D）。 */
private fun spatialAudioLabel(
    codec: String?,
    title: String?,
    layout: String?,
): String? {
    val haystack = listOfNotNull(codec, title, layout).joinToString(" ").lowercase(Locale.US)
    return when {
        haystack.contains("atmos") -> "Atmos"
        haystack.contains("dts:x") || haystack.contains("dtsx") -> "DTS:X"
        haystack.contains("auro") -> "Auro-3D"
        else -> null
    }
}

/** 当前设备显示模式：分辨率 · 刷新率 · 推测的当前输出类型（SDR / HDR10 / HLG / BT.2020）。 */
private fun deviceDisplayModeLabel(context: Context): String? {
    val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        runCatching { context.display }.getOrNull()
    } else {
        null
    } ?: context.getSystemService(DisplayManager::class.java)?.getDisplay(Display.DEFAULT_DISPLAY)
        ?: return null
    val mode = display.mode ?: return null
    val resolution = "${mode.physicalWidth}×${mode.physicalHeight}"
    val hz = "%.0f".format(Locale.US, mode.refreshRate.toDouble())
    val output = runCatching {
        val colorMode = Display::class.java.getMethod("getColorMode").invoke(display) as Int
        when (colorMode) {
            colorModeConstant("COLOR_MODE_BT2100_PQ") -> "HDR10"
            colorModeConstant("COLOR_MODE_BT2100_HLG") -> "HLG"
            colorModeConstant("COLOR_MODE_BT2020") -> "BT.2020"
            else -> "SDR"
        }
    }.getOrDefault("SDR")
    return "$resolution · ${hz}Hz · $output"
}

/** 颜色模式常量按名反射读取，避免不同 compileSdk 上常量缺失。 */
private fun colorModeConstant(name: String): Int =
    runCatching { Display::class.java.getField(name).getInt(null) }.getOrDefault(-1)

private fun deviceHdrLabel(context: Context): String? {
    val display = context.getSystemService(DisplayManager::class.java)?.getDisplay(Display.DEFAULT_DISPLAY)
    val types = display?.hdrCapabilities?.supportedHdrTypes ?: return null
    val labels = types.toList().mapNotNull { type ->
        when (type) {
            Display.HdrCapabilities.HDR_TYPE_HDR10 -> "HDR10"
            Display.HdrCapabilities.HDR_TYPE_HLG -> "HLG"
            Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS -> "HDR10+"
            Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION -> "DV"
            else -> null
        }
    }
    return labels.takeIf { it.isNotEmpty() }?.joinToString(" / ")
}
