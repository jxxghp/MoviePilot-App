package com.moviepilot.media.playinfo

import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Build
import android.util.Log
import android.view.Display
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.engine.VideoPlaybackEngine
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext


/**
 * 面板可见时每 500ms 采样一次；关闭即停，不常驻后台。
 */
@Composable
fun rememberPlaybackInfoSnapshot(
    request: MediaPlaybackRequest,
    mpvEngine: VideoPlaybackEngine?,
    visible: Boolean,
    refreshKey: Int = 0,
    sourceGeneration: Int = 0,
): PlaybackInfoSnapshot {
    val context = LocalContext.current
    var snapshot by remember(mpvEngine, visible, refreshKey) { mutableStateOf(PlaybackInfoSnapshot()) }
    var embyInfo by remember(request, sourceGeneration) { mutableStateOf<EmbyStreamInfo?>(null) }
    var lastLoggedBitDepth by remember(request.url) { mutableStateOf<String?>(null) }
    // 探测是异步完成的：轮询每帧读取最新值，避免长驻协程捕获首次的 null。
    val latestEmbyInfo = rememberUpdatedState(embyInfo)
    LaunchedEffect(visible, request, sourceGeneration) {
        if (!visible || request.activeRouteKind == "emby_hls" || embyInfo != null) return@LaunchedEffect
        embyInfo = runCatching { fetchEmbyStreamInfo(request) }.getOrNull()
    }
    // refreshKey 用于切轨或切换画质后立即刷新，不必等下一次 500ms 轮询。
    // embyInfo 进键：探测返回后重启采样，DV / HDR10+ / 容器 / 位深立即补进快照。
    LaunchedEffect(visible, mpvEngine, refreshKey, embyInfo) {
        if (!visible) return@LaunchedEffect
        var sampledMpvFormat: String? = null
        while (true) {
            // 任何一次采集失败（播放器刚释放、mpv 尚未初始化）都不能终止轮询，否则数值会永久停在 “—”。
            val latest = runCatching {
                val mpvValues = if (mpvEngine != null) {
                    withContext(Dispatchers.IO) { mpvEngine.readInfoProperties(MPV_KEYS) }
                } else {
                    emptyMap()
                }
                sampledMpvFormat = mpvValues["audio-params/format"]
                samplePlaybackInfoTick(embyInfoProvider = { latestEmbyInfo.value }) { info ->
                    collectPlaybackInfo(
                        context = context,
                        request = request,
                        mpvValues = mpvValues,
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
                        "audio bitDepth=$bitDepth mpvFormat=$sampledMpvFormat " +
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
    mpvValues: Map<String, String?>,
    embyInfo: EmbyStreamInfo? = null,
): PlaybackInfoSnapshot {
    val mpv = mpvValues

    val hdrType = resolveHdrType(mpv, embyInfo)
    val imax = request.title.contains("IMAX", ignoreCase = true) ||
        request.fileName.orEmpty().contains("IMAX", ignoreCase = true)

    val videoRows = buildVideoRows(request, mpv, embyInfo, deviceDisplayModeLabel(context))
    val audio = selectedEmbyAudio(mpv, embyInfo)
    val audioRows = buildAudioRows(mpv, embyInfo, audio)
    val realtimeRows = buildRealtimeRows(mpv)
    val blurayRows = buildBlurayRows(request)
    val systemRows = buildSystemRows(context)

    val codecName = mpv["current-tracks/audio/codec"]
    val channelCount = mpv["audio-params/channel-count"]?.toIntOrNull()
        ?.takeIf { it > 0 } ?: audio?.channels
    val channelLayout = mpv["audio-params/channel-layout"] ?: audio?.channelLayout
    val audioTitle = mpv["current-tracks/audio/title"]
    val spatial = spatialAudioLabel(codecName, audioTitle, channelLayout)
        ?: audio?.spatialFormat?.let(::spatialFromEmby)
    val atmos = spatial?.contains("Atmos", ignoreCase = true) == true
    val dtsx = spatial?.contains("DTS:X", ignoreCase = true) == true
    val auro3d = spatial?.contains("Auro", ignoreCase = true) == true
    val audioBadges = listOfNotNull(audioBadgeRes(codecName, atmos, dtsx, auro3d, imax))
    val hasRange = hdrType != PlaybackHdrType.SDR ||
        !mpv["video-params/gamma"].isNullOrBlank() || embyInfo?.videoRangeType.equals("SDR", true)
    val hdrBadges = if (hasRange) listOfNotNull(hdrBadgeRes(hdrType, imax)) else emptyList()

    return PlaybackInfoSnapshot(
        headerSubtitle = buildHeaderSubtitle(context, request),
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
    "decoder-frame-drop-count",
    "audio-out-params/format",
    "current-ao",
    "mp-spdif",
    "mp-fps",
    "mp-render",
    "demuxer-cache-duration",
    "cache-speed",
    "hwdec-current",
    "target-trc",
    "target-prim",
)


/** 判定片源 HDR 类型：优先内核实时参数，再用 Emby 静态信息向上修正 DV / HDR10+。 */
internal fun resolveHdrType(
    mpv: Map<String, String?>,
    embyInfo: EmbyStreamInfo?,
): PlaybackHdrType {
    val base = when {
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
    // MPV 缺少动态范围标志时，使用媒体服务器检测到的 DV 和 HDR10+。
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
    mpv: Map<String, String?>,
    embyInfo: EmbyStreamInfo?,
    displayMode: String?,
): List<InfoRow> {
    val width = mpv["video-params/w"]?.toIntOrNull()?.takeIf { it > 0 }
    val height = mpv["video-params/h"]?.toIntOrNull()?.takeIf { it > 0 }
    val pixelFormat = mpv["video-params/pixelformat"]
    val bitDepth = pixelFormat?.let(::bitDepthFromPixelFormat) ?: embyInfo?.videoBitDepth
    val fps = mpv["container-fps"]?.toDoubleOrNull() ?: mpv["estimated-vf-fps"]?.toDoubleOrNull() ?: embyInfo?.frameRate
    val bitrate = mpv["video-bitrate"]?.toDoubleOrNull()?.toLong() ?: embyInfo?.videoBitRate
    val eotf = (mpv["video-params/gamma"] ?: embyInfo?.colorTransfer)?.let(::transferLabel)
    val primaries = (mpv["video-params/primaries"] ?: embyInfo?.colorPrimaries)?.let(::primariesLabel)
    val codec = videoCodecLabel(mpv["current-tracks/video/codec"])

    val rows = mutableListOf(
        InfoRow("显示模式", displayMode),
        InfoRow("容器", containerLabel(request, mpv, embyInfo)),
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
    mpv: Map<String, String?>,
    embyInfo: EmbyStreamInfo?,
    audio: EmbyAudioStream? = selectedEmbyAudio(mpv, embyInfo),
): List<InfoRow> {
    val codec = audioCodecLabel(mpv["current-tracks/audio/codec"] ?: audio?.codec ?: mpv["audio-params/format"])
    val layout = mpv["audio-params/channel-layout"] ?: audio?.channelLayout
    val channels = mpv["audio-params/channel-count"]?.toIntOrNull()?.takeIf { it > 0 }
        ?: audio?.channels ?: channelCountFromLayout(layout)
    val sampleRate = mpv["audio-params/samplerate"]?.toIntOrNull()
    val bitrate = mpv["audio-bitrate"]?.toDoubleOrNull()?.toLong()
    val language = (mpv["current-tracks/audio/lang"] ?: audio?.language)?.let(::languageLabel)
    val title = mpv["current-tracks/audio/title"] ?: audio?.title
    // 源位深与解码后的采样格式分别标注。
    val bitDepth = audio?.bitDepth?.let { "$it bit" }
        ?: mpv["audio-params/format"]?.let(::audioSampleFormatLabel)?.let { "$it (解码)" }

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
    mpv: Map<String, String?>,
    info: EmbyStreamInfo?,
): EmbyAudioStream? {
    if (info == null) return null
    if (info.audioStreams.isEmpty()) {
        return EmbyAudioStream(channelLayout = info.channelLayout, bitDepth = info.audioBitDepth, spatialFormat = info.audioSpatialFormat)
    }
    val lang = mpv["current-tracks/audio/lang"]?.trim()?.let(::languageLabel)
    val title = mpv["current-tracks/audio/title"]?.trim()?.takeIf { it.isNotEmpty() }
    val channels = mpv["audio-params/channel-count"]?.toIntOrNull()?.takeIf { it > 0 }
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

/** 仅从当前 MPV 会话采样丢帧、缓存与硬解信息。 */
private fun buildRealtimeRows(
    mpv: Map<String, String?>,
): List<InfoRow> {
    val cache = mpv["demuxer-cache-duration"]?.toDoubleOrNull()?.let { "%.1f s".format(Locale.US, it) }
    return listOf(
        InfoRow("丢帧", mpv["frame-drop-count"]),
        InfoRow("缓冲", cache),
        InfoRow("实时码率", formatBitrate(mpv["video-bitrate"]?.toDoubleOrNull()?.toLong())),
        InfoRow("硬解", mpv["hwdec-current"]),
        InfoRow("解码丢帧", mpv["decoder-frame-drop-count"]),
        InfoRow("音画差", mpv["avsync"]?.toDoubleOrNull()?.let { "%.0f ms".format(Locale.US, it * 1000) }),
        InfoRow("请求帧率", mpv["mp-fps"]),
        InfoRow("渲染策略", when (mpv["mp-render"]) {
            "software-retry" -> "硬解失败，已回退软解"
            "seek-safe" -> "跳转后简化渲染"
            "software" -> "软件解码"
            else -> null
        }),
        InfoRow("直通候选", mpv["mp-spdif"]),
        InfoRow("音频输出", listOfNotNull(mpv["current-ao"], mpv["audio-out-params/format"])
            .joinToString(" · ").ifEmpty { null }),
    )
}

/** 蓝光原盘专属行：播放列表、章节、音轨与字幕数量；普通视频返回空。 */
private fun buildBlurayRows(request: MediaPlaybackRequest): List<InfoRow> {
    if (!request.isBlurayDisc) return emptyList()
    val playlist = request.fileName?.takeIf { it.isNotBlank() }
    return listOf(
        InfoRow("主标题", request.title.takeIf { it.isNotBlank() }),
        InfoRow("播放列表", playlist),
        InfoRow("章节", request.navigationChapters.size.takeIf { it > 0 }?.let { "$it 个" }),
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
): String {
    val source = when {
        request.isBlurayDisc -> "蓝光原盘"
        request.server.isNotBlank() -> listOfNotNull(
            request.server.takeIf { it.isNotBlank() },
            request.serverType.takeIf { it.isNotBlank() }?.uppercase(Locale.US),
        ).joinToString(" · ")
        else -> "本地文件"
    }
    val engine = "MPV"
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

/** 色彩原色短名（mpv 的字符串写法）。 */
private fun primariesLabel(raw: String): String? = when {
    raw.contains("2020", true) -> "BT.2020"
    raw.contains("709", true) -> "BT.709"
    raw.contains("601", true) -> "BT.601"
    raw.contains("dcip3", true) -> "DCI-P3"
    raw.contains("p3", true) -> "DCI-P3"
    else -> null
}

/** 优先标注原盘，再从实际流格式、服务器与 URL 依次识别容器。 */
private fun containerLabel(
    request: MediaPlaybackRequest,
    mpv: Map<String, String?>,
    embyInfo: EmbyStreamInfo?,
): String? {
    if (request.isBlurayDisc) return "蓝光原盘"
    normalizeContainer(mpv["file-format"])?.let { return it }
    normalizeContainer(embyInfo?.container)?.let { return it }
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
