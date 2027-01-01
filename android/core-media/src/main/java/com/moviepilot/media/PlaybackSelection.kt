package com.moviepilot.media

import android.content.Context
import android.hardware.display.DisplayManager
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.view.Display
import com.moviepilot.rustbridge.MediaServerSourceDto
import com.moviepilot.rustbridge.MediaServerStreamTrackDto
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** 分集之间只传递画质特征，不携带上集的来源、轨道索引或临时链接。 */
data class PlaybackVideoSpec(
    val codec: String,
    val height: Int,
    val range: String,
    val hardware: Boolean?,
    val displayCompatible: Boolean?,
    val conversion: String? = null,
) {
    /** 在版本选择器内明确标识已知限制。 */
    fun summary(): String = listOfNotNull(
        height.takeIf { it > 0 }?.let { "${it}p" },
        codec.takeIf { it.isNotBlank() }?.uppercase(),
        range.takeIf { it.isNotBlank() },
        when {
            displayCompatible == false -> "显示器不支持此动态范围"
            hardware == false -> "需软解"
            else -> null
        },
    ).joinToString(" · ")

    /** 优先当前设备能原生显示且可硬解的同规格来源，同分保持媒体服务器原顺序。 */
    internal fun compatibility(previous: PlaybackVideoSpec?): Int {
        if (conversion == "burn") return Int.MIN_VALUE
        if (conversion != null) return if (conversion == previous?.conversion) 8 else -32
        var points = if (displayCompatible == false) -16 else 0
        if (hardware == false) points -= 8
        if (previous != null) {
            if (height > 0 && previous.height == height) points += 4
            if (range.isNotBlank() && previous.range == range) points += 2
            if (codec.isNotBlank() && previous.codec == codec) points += 1
        }
        return points
    }
}

/** 可选版本与当前设备能力。 */
data class PlaybackVariant(val source: MediaServerSourceDto, val video: PlaybackVideoSpec?)

/** 使用当前显示设备和当前文件参数探测。缺少可靠信息时不强制软解。 */
private fun MediaServerStreamTrackDto.hardwareSupport(): Boolean? {
    val mime = when (codec?.lowercase()) {
        "h264", "avc", "avc1" -> MediaFormat.MIMETYPE_VIDEO_AVC
        "h265", "hevc", "hev1", "hvc1" -> MediaFormat.MIMETYPE_VIDEO_HEVC
        "vp9", "vp09" -> MediaFormat.MIMETYPE_VIDEO_VP9
        "av1", "av01" -> MediaFormat.MIMETYPE_VIDEO_AV1
        else -> return null
    }
    if (width == null || height == null || width!! <= 0 || height!! <= 0) return null
    return runCatching {
        val format = MediaFormat.createVideoFormat(mime, width!!, height!!)
        frameRate?.toFloatOrNull()?.takeIf { it in 1f..240f }?.let { format.setFloat(MediaFormat.KEY_FRAME_RATE, it) }
        if ((bitDepth ?: 0) >= 10 || profile.orEmpty().contains("10")) {
            val required = when (mime) {
                MediaFormat.MIMETYPE_VIDEO_AVC -> MediaCodecInfo.CodecProfileLevel.AVCProfileHigh10
                MediaFormat.MIMETYPE_VIDEO_HEVC -> MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10
                MediaFormat.MIMETYPE_VIDEO_VP9 -> MediaCodecInfo.CodecProfileLevel.VP9Profile2
                else -> MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10
            }
            format.setInteger(MediaFormat.KEY_PROFILE, required)
        }
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { decoder ->
            decoder.isHardwareAccelerated && !decoder.isEncoder &&
                decoder.supportedTypes.any { it.equals(mime, true) } &&
                runCatching { decoder.getCapabilitiesForType(mime).isFormatSupported(format) }.getOrDefault(false)
        }
    }.getOrNull()
}

/** 片源动态范围与显示器 HDR 类型分别判断，避免把不支持的杜比视界默认为 SDR。 */
private fun MediaServerStreamTrackDto.playbackSpec(hdrTypes: IntArray?): PlaybackVideoSpec {
    val range = videoRange.orEmpty().uppercase()
    val required = when {
        "DOVI" in range || "DOLBY" in range || range.startsWith("DV") -> Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION
        "HLG" in range -> Display.HdrCapabilities.HDR_TYPE_HLG
        "HDR" in range || "PQ" in range -> Display.HdrCapabilities.HDR_TYPE_HDR10
        else -> null
    }
    return PlaybackVideoSpec(
        codec.orEmpty().lowercase(), height ?: 0, range, hardwareSupport(),
        required?.let { hdrTypes?.contains(it) },
    )
}

/** 新增档位只能来自服务端生成的版本 ID，跨集仅携带档位，丢弃字幕指纹。 */
private val adaptiveSource = Regex("[0-9a-f]{32}_auto")
private val burnedSource = Regex("[0-9a-f]{32}_burn[0-9a-f]{12}")

/** 本地库转换档位只取受支持的后缀，跨集匹配时不携带来源 ID。 */
internal fun MediaServerSourceDto.conversionProfile(): String? = when {
    !container.equals("hls", true) -> null
    adaptiveSource.matches(id) -> "auto"
    burnedSource.matches(id) -> "burn"
    else -> id.substringAfterLast('_', "").takeIf { it in setOf("720", "aac", "remux") } ?: "hls"
}

/** 识别 Emby 等媒体服务器中的蓝光文件夹源（通常无法直接 HTTP 流播）。 */
val MediaServerSourceDto.isBlurayFolder: Boolean
    get() = container.equals("bluray", ignoreCase = true) ||
        (name.endsWith("/Bluray", ignoreCase = true) && (size ?: 0L) <= 0L)

/** 识别服务端硬压烧录字幕转换档位（仅适合手动确认）。 */
val MediaServerSourceDto.isBurnedSubtitleVariant: Boolean
    get() = conversionProfile() == "burn"

/** 烧录字幕与蓝光目录源不能推荐给其它集或作为首次起播默认版本。 */
val MediaServerSourceDto.manualPlaybackOnly: Boolean
    get() = isBurnedSubtitleVariant || isBlurayFolder

/** 同时保留后端提供的字幕语言、名称和原版信息，旧服务器未提供描述时显示明确档位。 */
fun MediaServerSourceDto.playbackVersionName(): String = when (conversionProfile()) {
    "auto" -> if (name.contains("自适应")) name else listOf("自适应 · 480p / 720p", name)
        .filter { it.isNotBlank() }.joinToString(" · ")
    "burn" -> if (name.contains("烧录")) name else listOf("烧录字幕", name, "720p")
        .filter { it.isNotBlank() }.joinToString(" · ")
    else -> name
}

/** 跨集和自动起播仅选择无需手动确认的版本。 */
internal fun List<PlaybackVariant>.automaticVariant(): PlaybackVariant? =
    firstOrNull { it.source.id.isNotBlank() && !it.source.manualPlaybackOnly }

/** 在工作线程进行编解码能力探测，手选版本始终由调用方优先确认。 */
suspend fun playbackVariants(
    context: Context,
    sources: List<MediaServerSourceDto>,
    previous: PlaybackVideoSpec? = null,
): List<PlaybackVariant> = withContext(Dispatchers.Default) {
    val hdrTypes = runCatching {
        context.getSystemService(DisplayManager::class.java)?.getDisplay(Display.DEFAULT_DISPLAY)
            ?.hdrCapabilities?.supportedHdrTypes
    }.getOrNull()
    sources.map { source ->
        val profile = source.conversionProfile()
        val spec = if (profile != null) {
            PlaybackVideoSpec("", 0, "", null, null, profile)
        } else source.streams.firstOrNull { it.type.equals("video", true) }?.playbackSpec(hdrTypes)
        PlaybackVariant(source, spec)
    }.sortedByDescending { variant ->
        if (variant.source.isBlurayFolder) Int.MIN_VALUE + 1
        else variant.video?.compatibility(previous) ?: 0
    }
}

/** 单个清单或队列中惰性条目的选版绑定，绝不带入其它分集的 ID。 */
fun MediaPlaybackRequest.withVariant(variant: PlaybackVariant): MediaPlaybackRequest {
    val id = variant.source.id.ifBlank { return this }
    val spec = lazySpec as? QueueTrackSpec.MediaServerItem ?: return this
    if (spec.itemId != itemId || spec.server != server) return this
    return copy(videoSpec = variant.video, mediaSourceId = id, lazySpec = spec.copy(mediaSourceId = id))
}

/** 分集切换优先选择与上集相近且设备支持的版本；分卷和用户明确指定的目标保持不变。 */
suspend fun MediaPlaybackRequest.resolveEpisodeVariant(
    repository: MoviePilotRepository,
    context: Context,
): MediaPlaybackRequest {
    val spec = lazySpec as? QueueTrackSpec.MediaServerItem ?: return this
    if (isAudio || partGroupId != null || !spec.mediaSourceId.isNullOrBlank() || !isSessionBound ||
        itemId.isBlank() || server.isBlank() || videoSpec == null
    ) return this
    val candidates = kotlinx.coroutines.withTimeoutOrNull(2500) {
        repository.fetchMediaServerItemDetail(itemId, server, enrichMetadata = false)?.mediaSources
    }.orEmpty()
    val choice = playbackVariants(context, candidates, videoSpec).automaticVariant()
    return choice?.let(::withVariant) ?: copy(videoSpec = null)
}

/** 仅同剧、同服务、紧邻的正季可以接到当前队列。忽略重复和无法确认集号的条目。 */
internal fun MediaPlaybackRequest.appendEpisodes(
    episodes: List<com.moviepilot.rustbridge.MediaServerBrowseItemDto>,
    seriesId: String,
    nextSeason: Int,
): List<MediaPlaybackRequest> {
    val existing = queue.ifEmpty {
        listOf(MediaPlaybackRequest("", title, server = server, itemId = itemId, artworkUrl = artworkUrl,
            lazySpec = QueueTrackSpec.MediaServerItem(itemId, server)))
    }
    val known = existing.map { it.itemId }.toSet()
    val added = episodes.filter {
        it.itemId.isNotBlank() && it.itemId !in known && (it.server.isBlank() || it.server == server) &&
            (it.seriesId.isNullOrBlank() || it.seriesId == seriesId) &&
            (it.seasonNumber == null || it.seasonNumber == nextSeason) && (it.episodeNumber ?: 0) > 0
    }.sortedBy { it.episodeNumber }.distinctBy { it.itemId }.distinctBy { it.episodeNumber }
    if (added.firstOrNull()?.episodeNumber != 1) return queue
    return existing + added.map { ep ->
        MediaPlaybackRequest(
            url = "", title = "S%02dE%02d · %s".format(nextSeason, ep.episodeNumber, ep.title),
            subtitle = ep.seriesName, artworkUrl = ep.thumb ?: ep.poster ?: ep.backdrop, itemId = ep.itemId,
            server = server, serverType = ep.serverType, episodeNumber = ep.episodeNumber, seasonNumber = nextSeason,
            seriesName = ep.seriesName, resumePositionMs = ep.resumePositionMs,
            lazySpec = QueueTrackSpec.MediaServerItem(ep.itemId, server),
        )
    }
}

/** 在本季最后一集起播后异步补下一季，旧响应不会写入新账号或新的播放会话。 */
internal suspend fun MediaPlaybackRequest.loadNextSeason(repository: MoviePilotRepository): List<MediaPlaybackRequest> {
    if (isAudio || !isSessionBound || isBlurayDisc || partGroupId != null || server.isBlank() ||
        itemId.isBlank() || (episodeNumber ?: 0) < 1 || (seasonNumber ?: 0) < 1 ||
        (queue.isNotEmpty() && queueIndex != queue.lastIndex)
    ) return queue
    val owner = repository.session.value as? com.moviepilot.rustbridge.SessionState.Authenticated ?: return queue
    val source = repository.fetchMediaServerItemDetail(itemId, server, enrichMetadata = false) ?: return queue
    val series = source.seriesId?.takeIf { it.isNotBlank() } ?: return queue
    if (source.seasonNumber != seasonNumber || repository.session.value !== owner) return queue
    // 单集入口没有队列时，先确认当前集确实是本季末集。
    if (queue.size <= 1) {
        val same = repository.fetchMediaServerSeasonEpisodes(series, server, source.seasonId, seasonNumber)
        if (same.maxByOrNull { it.episodeNumber ?: 0 }?.itemId != itemId || repository.session.value !== owner) return queue
    }
    val next = seasonNumber!! + 1
    val season = repository.fetchMediaServerSeasons(series, server).firstOrNull { it.seasonNumber == next } ?: return queue
    if (repository.session.value !== owner) return queue
    val items = repository.fetchMediaServerSeasonEpisodes(series, server, season.itemId, next)
    return if (repository.session.value === owner) appendEpisodes(items, series, next) else queue
}


/** 已选的转换版本通过清单文件名或来源容器确认，不能从任意签名参数猜测格式。 */
internal val MediaPlaybackRequest.isHlsVariant: Boolean
    get() = videoSpec?.conversion != null || fileName?.endsWith(".m3u8", true) == true
