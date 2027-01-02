package com.moviepilot.feature.media

import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.compose.foundation.background
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.HourglassEmpty
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material.icons.rounded.Videocam
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.TransformOrigin
import com.moviepilot.designsystem.MediaDetailHeroMotion
import com.moviepilot.designsystem.rememberMediaZoomSourceTracker
import com.moviepilot.designsystem.rememberReduceMotionEnabled
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicCircleButton
import com.moviepilot.designsystem.CinematicGlassCapsule
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.MultiSourceRatingsMetrics
import com.moviepilot.designsystem.MultiSourceRatingsRow
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeEpisodeShelfSkeleton
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeMediaDetailSkeleton
import com.moviepilot.designsystem.NativePosterShelfSkeleton
import com.moviepilot.designsystem.NativeSectionHeader
import com.moviepilot.designsystem.NativeTopStatusBarProgressiveBlur
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.feature.subscribe.SubscribeFilesSheet
import com.moviepilot.feature.subscribe.SubscribeEditorSheet
import com.moviepilot.media.ExternalPlayerLauncher
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.manualPlaybackOnly
import com.moviepilot.media.playbackVersionName
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.media.bluray.BlurayNative
import com.moviepilot.media.bluray.BlurayProbe
import com.moviepilot.media.bluray.BlurayProbeResult
import com.moviepilot.rustbridge.DirectHttp
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaLibraryStatusDto
import com.moviepilot.rustbridge.MediaPersonDto
import com.moviepilot.rustbridge.MediaRatingBadgeDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerMultipart
import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MediaServerSourceDto
import com.moviepilot.rustbridge.MediaServerStreamTrackDto
import com.moviepilot.rustbridge.MediaPlaybackManifestDto
import com.moviepilot.rustbridge.PlaybackChapterDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import java.net.URLEncoder
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject

/** 将新增订阅草稿收拢为一个页面状态，避免大型 Compose 详情方法产生超限的 DEX 寄存器。 */
private class MediaLibrarySubscriptionState {
    var draft by mutableStateOf<SubscribeItemDto?>(null)
    var complete by mutableStateOf<Boolean?>(null)
    var preparing by mutableStateOf(false)
}

/** 外部媒体站点入口的标题和地址。 */
private data class ExternalLinkChipItem(
    val title: String,
    val url: String,
)

/** 详情页加载时预检到的蓝光信息；不依赖 MoviePilot 服务端蓝光接口。 */
private typealias BlurayPresence = BlurayProbeResult

/** 使用指定请求头读取预检所需的媒体信息，结束时释放连接。 */
private fun httpGetJson(url: String, headers: Map<String, String>): JSONObject? {
    val conn = DirectHttp.openConnection(url).apply {
        requestMethod = "GET"
        connectTimeout = 5_000
        readTimeout = 8_000
        setRequestProperty("Accept", "application/json")
        headers.forEach { (key, value) -> runCatching { setRequestProperty(key, value) } }
    }
    return try {
        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else conn.errorStream
        val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
        if (code !in 200..299) {
            Log.i("BlurayProbe", "precheck http=$code $url body=${text.take(160)}")
            null
        } else {
            JSONObject(text)
        }
    } finally {
        conn.disconnect()
    }
}

/** Emby 当前用户在该条目上选中的字幕。 */
private data class EmbySubtitleSelection(
    val off: Boolean,
    val isExternal: Boolean,
    val language: String,
    val displayTitle: String,
    val fileName: String,
)

/**
 * 直连 Emby 读取当前用户选中的字幕轨（`DefaultSubtitleStreamIndex`），
 * 用于媒体服务器详情页普通正片播放时继承 Emby 的选择。
 */
private suspend fun probeEmbySubtitleSelection(
    itemId: String,
    manifest: MediaPlaybackManifestDto,
): EmbySubtitleSelection? = withContext(Dispatchers.IO) {
    val contentUrl = manifest.contentUrl
    if (contentUrl.isBlank()) return@withContext null
    val uri = runCatching { java.net.URI(contentUrl) }.getOrNull() ?: return@withContext null
    val origin = buildString {
        append(uri.scheme ?: "http")
        append("://")
        append(uri.rawAuthority.orEmpty())
    }
    if (origin.endsWith("://")) return@withContext null
    val contentPath = uri.path.orEmpty()
    val videoMarker = contentPath.indexOf("/Videos/", ignoreCase = true)
    val prefix = if (videoMarker > 0) contentPath.substring(0, videoMarker) else ""
    val bases = listOf(origin + prefix, "$origin/emby", origin).distinct()
    val headers = manifest.headers + manifest.sameOriginHeaders + manifest.streamHeaders
    for (base in bases) {
        val me = runCatching { httpGetJson("$base/Users/Me", headers) }.getOrNull() ?: continue
        val userId = me.optString("Id").ifBlank { me.optString("UserId") }
        if (userId.isBlank()) continue
        val url = "$base/Users/${URLEncoder.encode(userId, "UTF-8")}/Items/" +
            "${URLEncoder.encode(itemId, "UTF-8")}/PlaybackInfo"
        val info = runCatching { httpGetJson(url, headers) }.getOrNull() ?: continue
        val source = info.optJSONArray("MediaSources")?.optJSONObject(0) ?: continue
        if (!source.has("DefaultSubtitleStreamIndex")) continue
        val index = source.optInt("DefaultSubtitleStreamIndex", -1)
        if (index < 0) {
            Log.i("BlurayProbe", "emby subtitle selection: off")
            return@withContext EmbySubtitleSelection(
                off = true,
                isExternal = false,
                language = "",
                displayTitle = "",
                fileName = "",
            )
        }
        val stream = source.optJSONArray("MediaStreams")?.let { streams ->
            (0 until streams.length()).mapNotNull { streams.optJSONObject(it) }
                .firstOrNull {
                    it.optInt("Index", -1) == index &&
                        it.optString("Type").equals("Subtitle", ignoreCase = true)
                }
        }
        val language = stream?.optString("Language").orEmpty()
        val displayTitle = stream?.optString("DisplayTitle")
            .orEmpty()
            .ifBlank { stream?.optString("Title").orEmpty() }
        val path = stream?.optString("Path").orEmpty()
        val delivery = stream?.optString("DeliveryUrl").orEmpty()
        val fileName = path.substringAfterLast('/').substringAfterLast('\\')
            .ifBlank { delivery.substringBefore('?').substringAfterLast('/') }
        val isExternal = stream?.optBoolean("IsExternal", false) == true ||
            path.isNotBlank() || delivery.isNotBlank()
        Log.i(
            "BlurayProbe",
            "emby subtitle selection: index=$index external=$isExternal lang=$language " +
                "title=$displayTitle file=$fileName",
        )
        return@withContext EmbySubtitleSelection(
            off = false,
            isExternal = isExternal,
            language = language,
            displayTitle = displayTitle,
            fileName = fileName,
        )
    }
    null
}

/** 把 Emby 选中的外挂字幕映射到 MoviePilot 下发的外挂字幕清单。 */
private fun matchExternalSubtitleId(
    manifest: MediaPlaybackManifestDto,
    selection: EmbySubtitleSelection,
): String? {
    val fileName = selection.fileName.lowercase()
    val stem = fileName.substringBeforeLast('.').takeIf { it.isNotBlank() }
    manifest.subtitles.firstOrNull { sub ->
        val id = sub.subtitleId.lowercase()
        val title = sub.title.lowercase()
        (fileName.isNotBlank() && (id == fileName || title == fileName || sub.url.lowercase().endsWith(fileName))) ||
            (stem != null && (id.contains(stem) || title.contains(stem)))
    }?.let { return it.subtitleId.takeIf { id -> id.isNotBlank() } ?: it.title }
    return manifest.subtitles
        .firstOrNull { it.language.equals(selection.language, ignoreCase = true) }
        ?.let { it.subtitleId.takeIf { id -> id.isNotBlank() } ?: it.title }
}

/** 将有效时长换算为详情页展示的小时和分钟。 */
private data class SeriesContextLabel(
    val seriesName: String,
    val seasonLabel: String?,
)

/** 提取单集/分季详情页的所属剧名与季名，避免 Hero 只显示「第 xx 集」缺失剧集上下文。 */
private fun resolveSeriesContext(d: MediaServerItemDetailDto?): SeriesContextLabel? {
    if (d == null) return null
    val isEpisode = d.itemType.equals("Episode", ignoreCase = true)
    val isSeason = d.itemType.equals("Season", ignoreCase = true)
    if (!isEpisode && !isSeason) return null
    val seriesName = d.seriesName.trim()
    if (seriesName.isEmpty()) return null
    val seasonLabel = if (isEpisode) {
        val named = d.seasonName.trim()
        val seasonNum = d.seasonNumber
        when {
            named.isNotEmpty() && named != seriesName -> named
            seasonNum != null -> if (seasonNum == 0) "特别篇" else "第 $seasonNum 季"
            else -> null
        }
    } else {
        null
    }
    return SeriesContextLabel(seriesName = seriesName, seasonLabel = seasonLabel)
}

private fun formatDurationMinutes(durationMs: Long?): String? {
    val ms = durationMs ?: return null
    if (ms <= 0L) return null
    val totalMin = (ms / 60_000L).coerceAtLeast(1L)
    val hours = totalMin / 60L
    val mins = totalMin % 60L
    return if (hours > 0L) {
        if (mins > 0L) "${hours}小时${mins}分钟" else "${hours}小时"
    } else {
        "${totalMin}分钟"
    }
}

/** 将续播位置格式化为与播放器一致的时间码。 */
private fun formatResumeClock(positionMs: Long): String {
    val totalSec = (positionMs / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L
    val m = (totalSec % 3600L) / 60L
    val s = totalSec % 60L
    return if (h > 0L) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
}

/** 按媒体文件大小选择 MB 或 GB，忽略未知大小。 */
private fun formatBytesSize(bytes: Long?): String? {
    val b = bytes ?: return null
    if (b <= 0L) return null
    val gb = b / (1024.0 * 1024.0 * 1024.0)
    return if (gb >= 1.0) {
        String.format(Locale.US, "%.1f GB", gb)
    } else {
        String.format(Locale.US, "%.0f MB", b / (1024.0 * 1024.0))
    }
}

/** 音轨摘要：标题 / 语言 / 编码 / 声道布局。 */
private fun formatAudioStreamSummary(tr: MediaServerStreamTrackDto, fallbackIndex: Int): String =
    listOfNotNull(
        tr.displayTitle?.takeIf { it.isNotBlank() } ?: tr.title?.takeIf { it.isNotBlank() },
        tr.language?.takeIf { it.isNotBlank() && it != "und" },
        tr.codec?.uppercase()?.takeIf { it.isNotBlank() },
        tr.channelLayout?.takeIf { it.isNotBlank() } ?: tr.channels?.takeIf { it > 0 }?.let { "${it}ch" },
    ).distinct().joinToString(" · ").ifBlank { "音轨 ${fallbackIndex + 1}" }

/** 字幕摘要：内嵌/外挂前缀 + 标题与语言。 */
private fun formatSubtitleStreamSummary(tr: MediaServerStreamTrackDto, fallbackIndex: Int): String {
    val kindPrefix = if (tr.isExternal) "外挂" else "内嵌"
    val core = listOfNotNull(
        tr.displayTitle?.takeIf { it.isNotBlank() } ?: tr.title?.takeIf { it.isNotBlank() },
        tr.language?.takeIf { it.isNotBlank() && it != "und" },
    ).distinct().joinToString(" · ").ifBlank { "字幕 ${fallbackIndex + 1}" }
    return "$kindPrefix · $core"
}

/** 版本摘要：名称 / 分辨率 / 编码 / HDR / 容器 / 体积。 */
private fun formatSourceSpecSummary(src: MediaServerSourceDto, fallbackIndex: Int): String {
    val vTrack = src.streams.firstOrNull { it.type.equals("video", ignoreCase = true) }
    val resLabel = when {
        (vTrack?.width ?: 0) >= 3800 || (vTrack?.height ?: 0) >= 2100 -> "4K"
        (vTrack?.width ?: 0) >= 1900 || (vTrack?.height ?: 0) >= 1000 -> "1080P"
        (vTrack?.width ?: 0) >= 1200 || (vTrack?.height ?: 0) >= 700 -> "720P"
        else -> vTrack?.formattedResolution
    }
    return listOfNotNull(
        src.playbackVersionName().takeIf { it.isNotBlank() },
        resLabel,
        vTrack?.codec?.uppercase()?.takeIf { it.isNotBlank() },
        vTrack?.videoRange?.takeIf { it.isNotBlank() },
        src.container.uppercase().takeIf { it.isNotBlank() },
        formatBytesSize(src.size),
    ).distinct().joinToString(" · ").ifBlank { "版本 ${fallbackIndex + 1}" }
}

/**
 * 点击多版本分集起播前暂存的播放上下文，待用户选择版本后立即带入所选 `media_source_id` 起播。
 */
private data class PendingEpisodePlayback(
    val targetItemId: String,
    val titleFallback: String,
    val subtitleFallback: String,
    val artwork: String?,
    val queue: List<MediaPlaybackRequest>,
    val queueIndex: Int,
    val sources: List<MediaServerSourceDto>,
)

/**
 * 同一服务器条目的可观察状态。由详情入口按条目创建，异步任务仍只写入自己打开的那一页。
 * 集中初始化可避免 Compose 为每个 remember 生成独立局部变量并被多层回调重复捕获。
 */
private class MediaServerDetailState(val server: String, val itemId: String) {
    var detail by mutableStateOf<MediaServerItemDetailDto?>(null)
    var detailReloadRequest by mutableIntStateOf(0)
    var partDetail by mutableStateOf<MediaServerItemDetailDto?>(null)
    var multiRatings by mutableStateOf<List<MediaRatingBadgeDto>>(emptyList())
    var seasons by mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList())
    var selectedSeasonId by mutableStateOf<String?>(null)
    var selectedSeasonNum by mutableStateOf<Int?>(null)
    var seasonLoadRequestSeq by mutableIntStateOf(0)
    var episodes by mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList())
    var selectedEpisodeId by mutableStateOf<String?>(null)
    var prePlayState by mutableStateOf(MediaServerPrePlayState())
    var pendingEpisodePlayback by mutableStateOf<PendingEpisodePlayback?>(null)
    var episodePlayRequestSeq by mutableIntStateOf(0)
    var similarItems by mutableStateOf<List<MediaCardItem>>(emptyList())
    /** 合集（BoxSet）内包含的影片列表，用于海报墙展示。 */
    var boxSetItems by mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList())
    var isLoadingBoxSetItems by mutableStateOf(false)

    var expandOverview by mutableStateOf(false)
    var isLoading by mutableStateOf(true)
    var isLoadingEpisodes by mutableStateOf(false)
    var isLoadingSimilar by mutableStateOf(false)
    var isFavorited by mutableStateOf(false)
    var isUpdatingFavorite by mutableStateOf(false)
    var feedback by mutableStateOf<String?>(null)
    var feedbackIsError by mutableStateOf(false)
    var updatingPlayedItemId by mutableStateOf<String?>(null)

    var blurayPresence by mutableStateOf<BlurayPresence?>(null)
    // 预检时顺手保存 stream-info，进蓝光菜单时把服务端续播进度与章节带过去。
    var blurayManifest by mutableStateOf<MediaPlaybackManifestDto?>(null)
    var blurayBdj by mutableStateOf<Boolean?>(null)
    // 原盘路径不可访问时无法判定盘类型：保留原有蓝光入口，同时提示用户。
    var blurayBdjUnknown by mutableStateOf(false)
    // 蓝光预检是否结束：结束前按钮统一显示检测态，避免先闪一下「立即播放」。
    var blurayPrechecked by mutableStateOf(false)
    var blurayDialogOpen by mutableStateOf(false)

    // 权威乐观订阅状态（跨异步加载保活，支持退订与查看订阅文件详情）
    var libraryStatus by mutableStateOf(MediaLibraryStatusDto(inLibrary = true, server = server, itemId = itemId))
    var subscribedMovie by mutableStateOf(false)
    var subscribedSeasons by mutableStateOf<Set<Int>>(emptySet())
    var userMovieOverride by mutableStateOf<Boolean?>(null)
    val userSeasonOverrides = mutableStateMapOf<Int, Boolean>()
    var movieSubscribeId by mutableStateOf<Int?>(null)
    val seasonSubscribeIds = mutableStateMapOf<Int, Int>()
    var showUnsubscribeDialog by mutableStateOf(false)
    var activeSubscribeFilesId by mutableStateOf<Int?>(null)
    var isMutatingSubscribe by mutableStateOf(false)
    val subscriptionState = MediaLibrarySubscriptionState()
}

/**
 * 原生媒体服务器条目详情页（对应 `GET /api/v1/mediaserver/detail`，1:1 对齐参考界面）：
 * - 全幅响应式摄影级 Hero（紧凑横屏限高）、服务器品牌徽标、直放/续播与权威订阅切换、多版本源选择；
 * - 16:9 横版剧照横向滚动剧集列表（优先采用 `ep.thumb ?: ep.backdrop ?: detail.backdrop ?: ep.poster`）；
 * - 2:3 竖版海报 + 右下角半透明评分角标的「类似作品」横栏；
 * - 带链接图标的「链接」胶囊横栏（豆瓣 / IMDb / TheMovieDb / Trakt / TVDB / 播放页）；
 * - 顶对齐边框卡片式「媒体信息」轨道规格横栏（视频 / 音频 / 字幕；剧集页自动拉取首集或选中集媒体源）。
 */
@Composable
fun MediaServerDetailScreen(
    itemId: String,
    server: String,
    fallbackTitle: String = "",
    fallbackPoster: String? = null,
    /** 单集条目自身没有 LOGO 时沿用的父剧集 LOGO。 */
    fallbackLogo: String? = null,
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
    onSearchResource: (String) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenServerDetail: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onOpenPerson: (MediaPersonDto) -> Unit,
    onOpenBlurayMenu: suspend (
        title: String,
        poster: String?,
        embyPath: String?,
        resumePositionMs: Long,
        chapters: List<PlaybackChapterDto>,
        embyPlaySessionId: String?,
        embyMediaSourceId: String?,
    ) -> Boolean = { _, _, _, _, _, _, _ -> false },
    /** 检测蓝光盘是否为 BD-J 菜单盘；返回 null 表示原盘路径不可访问、无法判定。 */
    probeBlurayBdj: suspend (embyPath: String) -> Boolean? = { false },
    /** 短超时探测原盘主机是否可达；失败则不做蓝光判定，直接按普通视频播放。 */
    probeBlurayReachable: suspend (embyPath: String) -> Boolean = { false },
    /** 打开本季全部剧集独立页；为 null 时不显示「点击查看更多」入口。 */
    onOpenSeasonEpisodes: ((SeasonEpisodesTarget) -> Unit)? = null,
) {
    val sessionOwner by repository.globalSearchSession.collectAsState()
    val state = remember(repository, sessionOwner, server, itemId) { MediaServerDetailState(server, itemId) }
    state.DetailContent(
        fallbackTitle = fallbackTitle,
        fallbackPoster = fallbackPoster,
        fallbackLogo = fallbackLogo,
        repository = repository,
        sessionOwner = sessionOwner,
        onBack = onBack,
        onPlayMedia = onPlayMedia,
        onSearchResource = onSearchResource,
        onOpenMedia = onOpenMedia,
        onOpenServerDetail = onOpenServerDetail,
        onOpenPerson = onOpenPerson,
        onOpenBlurayMenu = onOpenBlurayMenu,
        probeBlurayBdj = probeBlurayBdj,
        probeBlurayReachable = probeBlurayReachable,
        onOpenSeasonEpisodes = onOpenSeasonEpisodes,
    )
}

/** 渲染条目与弹层，事件始终使用当次组合传入的仓库和导航回调。 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun MediaServerDetailState.DetailContent(
    fallbackTitle: String,
    fallbackPoster: String?,
    fallbackLogo: String?,
    repository: MoviePilotRepository,
    sessionOwner: Any,
    onBack: () -> Unit,
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
    onSearchResource: (String) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenServerDetail: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onOpenPerson: (MediaPersonDto) -> Unit,
    onOpenBlurayMenu: suspend (
        title: String,
        poster: String?,
        embyPath: String?,
        resumePositionMs: Long,
        chapters: List<PlaybackChapterDto>,
        embyPlaySessionId: String?,
        embyMediaSourceId: String?,
    ) -> Boolean,
    probeBlurayBdj: suspend (embyPath: String) -> Boolean?,
    probeBlurayReachable: suspend (embyPath: String) -> Boolean,
    onOpenSeasonEpisodes: ((SeasonEpisodesTarget) -> Unit)?,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val config = LocalConfiguration.current
    val w = config.screenWidthDp
    val h = config.screenHeightDp
    val isLandscape = w > h
    val isCompactLandscape = isLandscape && h < 480
    val isPortraitPhone = !isLandscape && w < 680
    val heroHeight = when {
        isCompactLandscape -> (h * 0.54f).coerceIn(196f, 248f).dp
        isLandscape -> (h * 0.52f).coerceIn(320f, 420f).dp
        isPortraitPhone -> 445.dp
        else -> 415.dp
    }
    val density = LocalDensity.current
    val heroHeightPx = with(density) { heroHeight.toPx().coerceAtLeast(1f) }
    val grantSession by repository.session.collectAsState()
    val grants = (grantSession as? com.moviepilot.rustbridge.SessionState.Authenticated)?.permissions
    val resourceSearchEnabled = repository.resourceSearchEnabled.collectAsState().value &&
        grants?.search == true && grants.features["search.resource"] != false
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()

    var showVersionPickerSheet by remember { mutableStateOf(false) }
    var showPrePlayAudioSheet by remember { mutableStateOf(false) }
    var showPrePlaySubtitleSheet by remember { mutableStateOf(false) }
    val playbackPrefs = remember(context) { PlaybackPreferencesStore(context) }
    val seasonsRowState = rememberLazyListState()
    val episodesRowState = rememberLazyListState()

    var isRefreshing by remember(this) { mutableStateOf(false) }
    var showTopMoreMenu by remember { mutableStateOf(false) }

    /** 保留服务器条目标识和当前季，供评分、订阅及媒体库查询使用。 */
    fun toCardSeed(d: MediaServerItemDetailDto): MediaCardItem {
        val isTvItem = MoviePilotRepository.isTvType(d.mediaType.ifBlank { d.itemType })
        val normIdentity = MoviePilotRepository.normalizeCanonicalMediaIdentity(
            source = d.mediaSource,
            mediaId = d.mediaId,
            tmdbId = d.tmdbId?.toIntOrNull(),
            doubanId = d.doubanId,
            imdbId = d.imdbId,
            tvdbId = d.tvdbId,
        )
        return MediaCardItem(
            title = d.seriesName.ifBlank { d.title },
            year = d.year,
            type = if (isTvItem) "电视剧" else "电影",
            overview = d.overview,
            genres = d.genres,
            posterPath = d.poster ?: fallbackPoster,
            backdropPath = d.backdrop ?: d.thumb,
            voteAverage = d.rating,
            source = normIdentity?.first ?: "themoviedb",
            tmdbId = d.tmdbId?.toIntOrNull(),
            doubanId = d.doubanId,
            imdbId = d.imdbId,
            tvdbId = d.tvdbId,
            mediaId = normIdentity?.second,
            season = selectedSeasonNum ?: d.seasonNumber,
            serverItemId = d.itemId,
            serverName = d.server.ifBlank { server },
            serverType = d.serverType,
            inLibrary = true,
        )
    }

    /**
     * 拉取并缓存指定分集的完整媒体源列表；若已有缓存且非强制刷新则直接复用，避免覆盖已选版本或引发点击竞态。
     */
    suspend fun ensureEpisodeSourcesLoaded(
        epItemId: String?,
        srv: String,
        activate: Boolean,
        forceRefresh: Boolean = false,
    ): List<MediaServerSourceDto> {
        if (epItemId.isNullOrBlank()) return emptyList()
        if (!forceRefresh) {
            val cached = prePlayState.cachedSources(epItemId)
            if (!cached.isNullOrEmpty()) {
                if (activate) {
                    prePlayState = prePlayState.withPreviewedEpisodeId(epItemId)
                }
                return cached
            }
        }
        val epDetail = repository.fetchMediaServerItemDetail(epItemId, srv, enrichMetadata = false)
        val sources = com.moviepilot.media.playbackVariants(context, epDetail?.mediaSources.orEmpty()).map { it.source }
        if (sources.isNotEmpty()) {
            prePlayState = prePlayState.withEpisodeSources(
                episodeId = epItemId,
                sources = sources,
                activate = activate,
                preferChineseSub = playbackPrefs.preferChineseSub,
            )
        }
        return sources
    }

    val seasonEpisodesCache = remember(this) { mutableStateMapOf<String, List<MediaServerBrowseItemDto>>() }

    /** 请求重新加载详情。手动刷新同时清除本地订阅覆盖值与分季内存缓存。 */
    fun requestDetailReload(clearOverrides: Boolean = false) {
        if (clearOverrides) {
            userMovieOverride = null
            userSeasonOverrides.clear()
            seasonEpisodesCache.clear()
            isRefreshing = true
        }
        detailReloadRequest++
    }

    /** 先展示媒体库资料和播放入口，再补充外部元数据与关联内容。 */
    suspend fun loadAll(request: Int) {
        val seasonRequestSeq = ++seasonLoadRequestSeq
        if (detail == null) {
            isLoading = true
        }
        val fetched = repository.fetchMediaServerItemDetail(itemId, server.ifBlank { null }, enrichMetadata = false)
        kotlinx.coroutines.currentCoroutineContext().ensureActive()
        if (request != detailReloadRequest || !repository.isGlobalSearchSessionCurrent(sessionOwner)) return
        isRefreshing = false
        if (fetched == null) {
            isLoading = false
            isLoadingEpisodes = false
            isLoadingSimilar = false
            return
        }

        val activeSrv = fetched.server.ifBlank { server }
        val isMusicAlbumItem = fetched.isMusicAlbum
        val isAudioItem = fetched.isAudioTrack
        val isMusicDetailItem = isMusicAlbumItem || isAudioItem
        val isEpisodeItem = fetched.itemType.equals("Episode", ignoreCase = true)
        val isSeries = !isMusicDetailItem && (fetched.itemType.equals("Series", ignoreCase = true) ||
            (MoviePilotRepository.isTvType(fetched.mediaType) &&
                !isEpisodeItem &&
                !fetched.itemType.equals("Season", ignoreCase = true)))
        val isSeason = fetched.itemType.equals("Season", ignoreCase = true)

        isLoadingSimilar = !isMusicDetailItem && similarItems.isEmpty()
        isLoadingEpisodes = (isSeries || isSeason || isMusicAlbumItem) && episodes.isEmpty()
        detail = fetched
        fetched.favorite?.let { isFavorited = it }
        prePlayState = prePlayState.withDetail(
            itemId = fetched.itemId,
            mediaSources = com.moviepilot.media.playbackVariants(context, fetched.mediaSources).map { it.source },
            preferChineseSub = playbackPrefs.preferChineseSub,
        )
        isLoading = false

        val showRatings = fetched.itemType.lowercase() !in setOf("musicalbum", "audio", "folder", "boxset")
        if (showRatings) {
            // 先用已聚合好的本地缓存铺满评分，避免每次进详情都先只显示 3 个再补齐
            val cachedRatings = repository.cachedMultiSourceRatings(toCardSeed(fetched))
            multiRatings = if (cachedRatings.isNotEmpty()) {
                cachedRatings
            } else {
                repository.seedRatingsForCard(toCardSeed(fetched), fetched.criticRating, fetched.ratings)
            }
        }

        coroutineScope {
            val metadata = async {
                if (isMusicDetailItem) return@async fetched
                val enriched = repository.enrichMediaServerItemDetail(fetched, activeSrv, sessionOwner)
                kotlinx.coroutines.currentCoroutineContext().ensureActive()
                if (request == detailReloadRequest && repository.isGlobalSearchSessionCurrent(sessionOwner)) {
                    detail = enriched
                }
                enriched
            }
            if (showRatings) {
                launch {
                    // 评分聚合也可能读 /media/{id}，等补全返回后再发起，避免重复冷查。
                    val enriched = metadata.await()
                    val applyRatings: (List<com.moviepilot.rustbridge.MediaRatingBadgeDto>) -> Unit = { latest ->
                        // 只允许变多不允许变少，避免补全过程中把已缓存的完整评分又缩回去
                        if (latest.isNotEmpty() && latest.size >= multiRatings.size &&
                            request == detailReloadRequest && repository.isGlobalSearchSessionCurrent(sessionOwner)
                        ) {
                            multiRatings = latest
                        }
                    }
                    val ratings = repository.fetchMultiSourceRatings(
                        item = toCardSeed(enriched),
                        criticRating = enriched.criticRating,
                        serverRatings = enriched.ratings,
                        onPartial = applyRatings,
                    )
                    kotlinx.coroutines.currentCoroutineContext().ensureActive()
                    applyRatings(ratings)
                }
            }
            if (!isMusicDetailItem) {
                launch {
                    try {
                        val items = repository.fetchSimilarMediaForServerItem(metadata.await())
                        kotlinx.coroutines.currentCoroutineContext().ensureActive()
                        if (request == detailReloadRequest && repository.isGlobalSearchSessionCurrent(sessionOwner)) {
                            similarItems = items
                        }
                    } finally {
                        if (request == detailReloadRequest) isLoadingSimilar = false
                    }
                }
            }

            if (isMusicAlbumItem) {
                launch {
                    try {
                        val tracks = repository.fetchMediaServerAlbumTracks(
                            albumId = fetched.itemId,
                            server = activeSrv,
                            serverType = fetched.serverType,
                        )
                        kotlinx.coroutines.currentCoroutineContext().ensureActive()
                        if (request == detailReloadRequest && repository.isGlobalSearchSessionCurrent(sessionOwner)) {
                            episodes = tracks
                            val smartTrackIdx = MoviePilotRepository.smartNextPlayableTrackIndex(tracks) ?: 0
                            selectedEpisodeId = tracks.getOrNull(smartTrackIdx)?.itemId
                        }
                    } finally {
                        if (request == detailReloadRequest) isLoadingEpisodes = false
                    }
                }
            } else if (isEpisodeItem && !fetched.seriesId.isNullOrBlank()) {
                launch {
                    val siblingEps = repository.fetchMediaServerSeasonEpisodes(
                        seriesId = fetched.seriesId!!,
                        server = activeSrv,
                        seasonId = fetched.seasonId,
                        seasonNumber = fetched.seasonNumber,
                    )
                    episodes = siblingEps
                    selectedEpisodeId = fetched.itemId
                }
            } else if (isSeries || isSeason) {
                launch {
                    val requestSeq = seasonRequestSeq
                    try {
                        if (requestSeq != seasonLoadRequestSeq) return@launch
                        val seriesTargetId = if (isSeason) {
                            fetched.seriesId?.takeIf { it.isNotBlank() } ?: fetched.parentId?.takeIf { it.isNotBlank() } ?: fetched.itemId
                        } else {
                            fetched.itemId
                        }
                        val fetchedSeasons = repository.fetchMediaServerSeasons(seriesTargetId, activeSrv)
                        if (requestSeq != seasonLoadRequestSeq) return@launch
                        seasons = fetchedSeasons
                        // 仅按需拉取选中的单季分集并缓存，不再预拉全部 N 季后丢弃 N-1 季
                        val chosenSeason = if (isSeason) {
                            fetchedSeasons.firstOrNull { it.itemId == fetched.itemId || it.seasonNumber == fetched.seasonNumber }
                                ?: fetchedSeasons.firstOrNull()
                        } else {
                            val regular = fetchedSeasons.filter { (it.seasonNumber ?: 1) > 0 }
                                .ifEmpty { fetchedSeasons }
                                .sortedBy { it.seasonNumber ?: 1 }
                            regular.firstOrNull { (it.unplayedCount ?: 0) > 0 || (it.playedKnown && !it.played) }
                                ?: regular.firstOrNull()
                        }
                        val sId = chosenSeason?.itemId ?: (if (isSeason) fetched.itemId else null)
                        val sNum = chosenSeason?.seasonNumber ?: fetched.seasonNumber ?: 1
                        selectedSeasonId = sId
                        selectedSeasonNum = sNum

                        val seasonCacheKey = sId ?: "season:$sNum"
                        val fetchedEps = seasonEpisodesCache[seasonCacheKey]
                            ?: repository.fetchMediaServerSeasonEpisodes(
                                seriesId = seriesTargetId,
                                server = activeSrv,
                                seasonId = sId,
                                seasonNumber = sNum,
                            ).also { seasonEpisodesCache[seasonCacheKey] = it }
                        if (requestSeq != seasonLoadRequestSeq) return@launch
                        episodes = fetchedEps
                        val smartIdx = MoviePilotRepository.smartNextPlayableEpisodeIndex(fetchedEps) ?: 0
                        val firstEp = fetchedEps.getOrNull(smartIdx)
                        selectedEpisodeId = firstEp?.itemId
                        isLoadingEpisodes = false
                        if (fetched.mediaSources.isEmpty()) {
                            prePlayState = prePlayState.withPreviewedEpisodeId(firstEp?.itemId)
                            ensureEpisodeSourcesLoaded(
                                epItemId = firstEp?.itemId,
                                srv = activeSrv,
                                activate = false,
                                forceRefresh = true,
                            )
                        }
                    } finally {
                        if (requestSeq == seasonLoadRequestSeq) isLoadingEpisodes = false
                    }
                }
            }

            if (!isMusicDetailItem) {
                launch {
                    val enriched = metadata.await()
                    val isTv = MoviePilotRepository.isTvType(enriched.mediaType.ifBlank { enriched.itemType })
                    val querySeason = if (isTv) (selectedSeasonNum ?: enriched.seasonNumber ?: 1) else null
                    val libSt = repository.checkMediaInLibraryStatus(toCardSeed(enriched), season = querySeason)
                    kotlinx.coroutines.currentCoroutineContext().ensureActive()
                    if (request != detailReloadRequest || !repository.isGlobalSearchSessionCurrent(sessionOwner)) return@launch
                    libraryStatus = libSt
                    if (isTv) {
                        subscribedSeasons = libSt.subscribedSeasons.keys +
                            (if (libSt.subscribed && querySeason != null) setOf(querySeason) else emptySet())
                        libSt.seasonSubscribeIds.forEach { (k, v) -> seasonSubscribeIds[k] = v }
                        if (querySeason != null && libSt.subscribeId != null) {
                            seasonSubscribeIds.putIfAbsent(querySeason, libSt.subscribeId!!)
                        }
                    } else {
                        subscribedMovie = libSt.subscribed
                        if (libSt.subscribeId != null) movieSubscribeId = libSt.subscribeId
                    }
                }
            }
        }
    }

    /** 播放结束或手动标记观看状态后仅轻量刷新当前条目的已播/续播状态与当前季分集，避免重拉相似推荐与外部元数据。 */
    suspend fun refreshPlaybackStateOnly() {
        val current = detail ?: run {
            requestDetailReload()
            return
        }
        val activeSrv = current.server.ifBlank { server }
        coroutineScope {
            launch {
                val fresh = repository.fetchMediaServerItemDetail(itemId, activeSrv.ifBlank { null }, enrichMetadata = false)
                kotlinx.coroutines.currentCoroutineContext().ensureActive()
                if (fresh != null && detail?.itemId == fresh.itemId && repository.isGlobalSearchSessionCurrent(sessionOwner)) {
                    detail = current.copy(
                        played = fresh.played,
                        playedKnown = fresh.playedKnown,
                        playedPercentage = fresh.playedPercentage,
                        resumePositionMs = fresh.resumePositionMs,
                        favorite = fresh.favorite ?: current.favorite,
                    )
                    fresh.favorite?.let { isFavorited = it }
                }
            }
            val isEpisodeItem = current.itemType.equals("Episode", ignoreCase = true)
            val isSeriesOrSeason = !current.itemType.equals("MusicAlbum", ignoreCase = true) && (
                current.itemType.equals("Series", ignoreCase = true) ||
                    current.itemType.equals("Season", ignoreCase = true) ||
                    (MoviePilotRepository.isTvType(current.mediaType) && !isEpisodeItem)
                )
            if (current.isMusicAlbum && activeSrv.isNotBlank()) {
                launch {
                    val refreshedTracks = repository.fetchMediaServerAlbumTracks(
                        albumId = current.itemId,
                        server = activeSrv,
                        serverType = current.serverType,
                    )
                    kotlinx.coroutines.currentCoroutineContext().ensureActive()
                    if (refreshedTracks.isNotEmpty() && detail?.itemId == current.itemId &&
                        repository.isGlobalSearchSessionCurrent(sessionOwner)
                    ) {
                        episodes = refreshedTracks
                    }
                }
            } else if (isSeriesOrSeason && activeSrv.isNotBlank()) {
                launch {
                    val seriesRootId = if (current.itemType.equals("Season", ignoreCase = true)) {
                        current.seriesId?.takeIf { it.isNotBlank() } ?: current.parentId?.takeIf { it.isNotBlank() } ?: current.itemId
                    } else {
                        current.itemId
                    }
                    val sId = selectedSeasonId
                    val sNum = selectedSeasonNum ?: current.seasonNumber ?: 1
                    val refreshedEps = repository.fetchMediaServerSeasonEpisodes(
                        seriesId = seriesRootId,
                        server = activeSrv,
                        seasonId = sId,
                        seasonNumber = sNum,
                    )
                    kotlinx.coroutines.currentCoroutineContext().ensureActive()
                    if (refreshedEps.isNotEmpty() && selectedSeasonId == sId && selectedSeasonNum == sNum &&
                        repository.isGlobalSearchSessionCurrent(sessionOwner)
                    ) {
                        val cacheKey = sId ?: "season:$sNum"
                        seasonEpisodesCache[cacheKey] = refreshedEps
                        episodes = refreshedEps
                    }
                }
            }
        }
    }

    val request = detailReloadRequest
    LaunchedEffect(this, request) {
        loadAll(request)
    }

    LaunchedEffect(this) {
        kotlinx.coroutines.flow.merge(repository.playbackProgressReporter.playbackStoppedEvents, repository.watchStateChanges).collect { (stoppedServer, _) ->
            val currentSrv = detail?.server?.ifBlank { server } ?: server
            if (stoppedServer.isBlank() || currentSrv.isBlank() || stoppedServer == currentSrv) {
                refreshPlaybackStateOnly()
            }
        }
    }

    /** 切换当前媒体条目的用户收藏状态（写入后端独立收藏表），失败时回滚图标状态。 */
    fun toggleFavorite(targetDetail: MediaServerItemDetailDto) {
        val srv = targetDetail.server.ifBlank { server }
        if (isUpdatingFavorite || srv.isBlank()) return
        val previous = isFavorited
        val target = !previous
        isFavorited = target
        isUpdatingFavorite = true
        scope.launch {
            val result = repository.setMediaServerFavorite(
                server = srv,
                itemId = targetDetail.itemId,
                favorite = target,
                title = targetDetail.title,
                serverType = targetDetail.serverType.ifBlank { null },
                itemType = targetDetail.itemType.ifBlank { null },
                mediaType = targetDetail.mediaType.ifBlank { null },
                year = targetDetail.year.ifBlank { null },
                link = targetDetail.playUrl,
            )
            result.onSuccess { confirmed ->
                isFavorited = confirmed
                feedbackIsError = false
                feedback = if (confirmed) "已收藏" else "已取消收藏"
            }.onFailure { err ->
                isFavorited = previous
                feedbackIsError = true
                feedback = err.message ?: "收藏操作失败"
            }
            isUpdatingFavorite = false
        }
    }

    /** 显式修改单集或作品观看状态，成功后立即同步本地状态并由仓库事件驱动轻量刷新。 */
    fun updatePlayed(targetId: String, played: Boolean) {
        if (updatingPlayedItemId != null) return
        updatingPlayedItemId = targetId
        scope.launch {
            val result = repository.setMediaServerPlayed(detail?.server?.ifBlank { server } ?: server, targetId, played)
            if (result.isSuccess && detail?.itemId == targetId) {
                detail = detail?.copy(
                    played = played,
                    playedKnown = true,
                    resumePositionMs = if (played) 0L else detail?.resumePositionMs ?: 0L,
                    playedPercentage = if (played) 100.0 else detail?.playedPercentage ?: 0.0,
                )
            }
            feedbackIsError = result.isFailure
            feedback = result.exceptionOrNull()?.message ?: if (played) "已标记为已播放" else "已取消已播放"
            updatingPlayedItemId = null
        }
    }

    val d = detail
    val isMusicAlbum = d?.isMusicAlbum == true
    val isAudioItem = d?.isAudioTrack == true
    val isMusicDetail = isMusicAlbum || isAudioItem
    val isTv = d?.let { !isMusicDetail && MoviePilotRepository.isTvType(it.mediaType.ifBlank { it.itemType }) } ?: false
    val activeServerName = d?.server?.ifBlank { server } ?: server
    val partOwnerId = prePlayState.activeOwnerItemId ?: d?.itemId
    val partSourceId = prePlayState.activeSource?.id
    val partTargetId = if (d != null && partOwnerId != null) {
        MediaServerMultipart.detailItemId(partOwnerId, partSourceId, d.serverType)
    } else {
        null
    }
    LaunchedEffect(this, partTargetId, activeServerName, request) {
        partDetail = null
        if (partTargetId == null || partTargetId == d?.itemId) return@LaunchedEffect
        val loaded = repository.fetchMediaServerItemDetail(partTargetId, activeServerName, enrichMetadata = false)
        kotlinx.coroutines.currentCoroutineContext().ensureActive()
        partDetail = loaded
    }
    val currentPartDetail = if (partTargetId == d?.itemId) d else partDetail
    val mayBeBlurayDisc = d?.let { item ->
        if (item.mediaSources.isEmpty()) {
            true
        } else {
            item.mediaSources.any { src ->
                val c = src.container.trim().lowercase()
                val n = src.name.trim().lowercase()
                c.isEmpty() ||
                    c in setOf("bluray", "bdmv", "iso", "m2ts", "mts", "strm", "disc", "folder") ||
                    n.endsWith(".iso") || n.endsWith(".strm") || n.contains("bdmv") || n.contains("bluray")
            }
        }
    } ?: false
    val canPrecheckBluray = BlurayNative.available && mayBeBlurayDisc && d?.let {
        !isMusicDetail && !isTv && (
            it.itemType.equals("Movie", ignoreCase = true) ||
                it.itemType.equals("Video", ignoreCase = true)
            )
    } == true

    // 详情页加载时即预检蓝光，避免用户点击播放后才发现是否原盘。
    LaunchedEffect(this, d?.itemId, canPrecheckBluray, playbackPrefs.blurayDiscEnabled) {
        blurayPresence = null
        blurayManifest = null
        blurayBdj = null
        blurayBdjUnknown = false
        blurayPrechecked = false
        // 蓝光原盘总开关关闭时完全跳过预检，按普通影片播放。
        if (!canPrecheckBluray || !playbackPrefs.blurayDiscEnabled) {
            blurayPrechecked = true
            return@LaunchedEffect
        }
        val current = d ?: run {
            blurayPrechecked = true
            return@LaunchedEffect
        }
        val manifest = repository.fetchVideoStreamInfo(current.itemId, activeServerName.ifBlank { null })
        if (manifest != null) {
            blurayManifest = manifest
            val presence = BlurayProbe.probe(current.itemId, manifest)
            blurayPresence = presence
            // BD-J 盘无法在 App 内运行菜单：不显示蓝光入口，按普通影片直接播放。ISO 同样探测。
            if (presence?.isBluray == true && BlurayNative.supportsMenu(presence.isIso) && !presence.path.isNullOrBlank()) {
                // 先做毫秒级连通性判定：连不上就立刻按普通视频播放，不再等目录遍历超时。
                val reachable = withTimeoutOrNull(5_000L) {
                    probeBlurayReachable(presence.path.orEmpty())
                } ?: false
                if (!reachable) {
                    // 原盘路径不可访问：不显示蓝光入口，直接按普通视频播放；提示由按钮下方文案统一给出。
                    blurayBdjUnknown = true
                    blurayBdj = true
                } else {
                    val probed = withTimeoutOrNull(8_000L) {
                        probeBlurayBdj(presence.path.orEmpty())
                    }
                    blurayBdj = probed ?: true
                    if (probed == null) {
                        blurayBdjUnknown = true
                    }
                }
            } else {
                blurayBdj = presence?.isBluray == true
            }
        }
        blurayPrechecked = true
    }
    val effectiveSources = prePlayState.activeSources
    val selectedSourceIndex = prePlayState.activeSourceIndex
    val selectedSource = prePlayState.activeSource
    val selectedPrePlayAudioOrdinal = prePlayState.activeSelection?.audioOrdinal ?: 0
    val selectedPrePlaySubtitleIdx = prePlayState.activeSelection?.subtitleIndex ?: 0
    val primaryVideoTrack = remember(selectedSource) {
        selectedSource?.streams?.firstOrNull { it.type.equals("video", ignoreCase = true) }
    }
    val audioStreams = remember(selectedSource) {
        selectedSource?.streams?.filter { it.type.equals("audio", ignoreCase = true) }.orEmpty()
    }
    val subtitleStreams = remember(selectedSource) {
        selectedSource?.streams?.filter { it.type.equals("subtitle", ignoreCase = true) }.orEmpty()
    }

    LaunchedEffect(playbackPrefs.preferChineseSub) {
        prePlayState = prePlayState.reapplySubtitlePreference(playbackPrefs.preferChineseSub)
    }

    // 初始选季后让对应季标签可见，包括季数较多的剧集。
    LaunchedEffect(seasons, selectedSeasonId, selectedSeasonNum) {
        val seasonIdx = seasons.indexOfFirst {
            if (selectedSeasonId != null) it.itemId == selectedSeasonId else it.seasonNumber == selectedSeasonNum
        }
        if (seasonIdx >= 0) {
            seasonsRowState.scrollToItem(seasonIdx)
        }
    }

    // 分集加载或播放状态刷新后定位到所选集，目标为首集时也重置上一季的滚动位置。
    LaunchedEffect(this, selectedSeasonId, episodes, isLoadingEpisodes, isMusicAlbum) {
        if (!isMusicAlbum && !isLoadingEpisodes && episodes.isNotEmpty()) {
            val targetIdx = episodes.indexOfFirst { it.itemId == selectedEpisodeId }.takeIf { it >= 0 }
                ?: MoviePilotRepository.smartNextPlayableEpisodeIndex(episodes) ?: 0
            if (targetIdx in episodes.indices) {
                episodesRowState.scrollToItem(targetIdx)
            }
        }
    }

    /** 构造同季或专辑队列，当前条目分卷由统一播放入口展开。 */
    fun buildSeasonOrAlbumQueue(currentDetail: MediaServerItemDetailDto): List<MediaPlaybackRequest> {
        if (episodes.isEmpty()) return emptyList()
        val seriesPrefix = currentDetail.seriesName.ifBlank { currentDetail.title }
        val albumArtist = currentDetail.resolvedArtist.ifBlank { currentDetail.title }
        return episodes.mapIndexed { i, ep ->
            val epNum = if (isMusicAlbum) (ep.effectiveTrackNumber ?: (i + 1)) else (ep.episodeNumber ?: (i + 1))
            val epSrv = ep.server.ifBlank { activeServerName }
            val epTitle = if (isMusicAlbum) {
                ep.title.ifBlank { "曲目 $epNum" }
            } else {
                "$seriesPrefix E%02d · ${ep.title.ifBlank { "第 $epNum 集" }}".format(epNum)
            }
            MediaPlaybackRequest(
                url = "",
                title = epTitle,
                subtitle = if (isMusicAlbum) ep.resolvedArtist.ifBlank { albumArtist } else epSrv,
                albumTitle = if (isMusicAlbum) currentDetail.title else "",
                artworkUrl = ep.thumb ?: ep.backdrop ?: ep.poster ?: currentDetail.poster ?: fallbackPoster,
                isAudio = isMusicAlbum,
                itemId = ep.itemId,
                server = epSrv,
                serverType = currentDetail.serverType,
                resumePositionMs = ep.resumePositionMs,
                queueIndex = i,
                lazySpec = QueueTrackSpec.MediaServerItem(
                    itemId = ep.itemId,
                    server = epSrv,
                ),
                seriesName = seriesPrefix,
                seasonNumber = ep.effectiveDiscNumber ?: ep.seasonNumber,
                episodeNumber = epNum,
            )
        }
    }

    val effectiveSubscribedSeasons = remember(subscribedSeasons, userSeasonOverrides.toMap()) {
        val set = subscribedSeasons.toMutableSet()
        userSeasonOverrides.forEach { (sNum, active) ->
            if (active) set += sNum else set -= sNum
        }
        set.toSet()
    }
    val effectiveMovieSubscribed = userMovieOverride ?: subscribedMovie
    val currentSeasonNum = selectedSeasonNum ?: d?.seasonNumber ?: 1
    val isCurrentSubscribed = if (isTv) {
        currentSeasonNum in effectiveSubscribedSeasons
    } else {
        effectiveMovieSubscribed
    }
    val subscriptionSeed = d?.let { toCardSeed(it) }
    LaunchedEffect(this, d?.itemId, currentSeasonNum, subscriptionSeed?.source, subscriptionSeed?.mediaId) {
        subscriptionState.complete = null
        val seed = subscriptionSeed ?: return@LaunchedEffect
        val complete = repository.fetchMediaLibraryComplete(seed, if (isTv) currentSeasonNum else null)
        kotlinx.coroutines.currentCoroutineContext().ensureActive()
        subscriptionState.complete = complete
    }
    val subscribedEmeraldBg = Color(0xFF1F9D55)
    val subscribedEmeraldBorder = if (colors.isDark) Color(0xFF34C759) else Color(0xFF1F9D55)

    /** 拉取目标条目及所选版本的授权清单，将章节、轨道和播放队列一起交给播放器。 */
    fun startStreamPlayback(
        targetItemId: String,
        titleFallback: String,
        subtitleFallback: String,
        artwork: String?,
        sourceId: String? = null,
        queue: List<MediaPlaybackRequest> = emptyList(),
        queueIndex: Int = 0,
        launchInExternalPlayer: Boolean = false,
        prePlayOverride: ResolvedPrePlayPlayback? = null,
        partItemId: String? = null,
        forceStartFromBeginning: Boolean = false,
    ) {
        scope.launch {
            feedback = null
            val resolvedPrePlay = prePlayOverride
                ?: if (isMusicDetail) null else prePlayState.resolvePlayback(targetItemId, playbackPrefs.preferChineseSub)
            val effectiveSourceId = sourceId ?: resolvedPrePlay?.mediaSourceId
            val manifest = repository.fetchVideoStreamInfo(targetItemId, activeServerName.ifBlank { null }, effectiveSourceId)
            if (manifest != null) {
                val forceAudio = isMusicDetail || manifest.mediaType == "audio"
                val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                // 普通正片播放继承 Emby 当前用户选中的字幕；探测失败时退回播前选择。
                val embySub = if (!forceAudio && targetItemId !in prePlayState.manualSubtitleItems) {
                    withTimeoutOrNull(3_000L) { probeEmbySubtitleSelection(targetItemId, manifest) }
                } else {
                    null
                }
                val embyExternalId = if (embySub != null && !embySub.off && embySub.isExternal) {
                    matchExternalSubtitleId(manifest, embySub)
                } else {
                    null
                }
                val preferredSubtitleId = when {
                    embySub?.off == true -> null
                    embyExternalId != null -> embyExternalId
                    else -> resolvedPrePlay?.preferredSubtitleId
                }
                val preferredSubtitleLang = when {
                    embySub == null -> resolvedPrePlay?.preferredSubtitleLang
                    embySub.off -> null
                    embySub.isExternal && embyExternalId == null ->
                        embySub.language.takeIf { it.isNotBlank() }
                    embySub.isExternal -> null
                    else -> embySub.language.takeIf { it.isNotBlank() }
                        ?: resolvedPrePlay?.preferredSubtitleLang
                }
                val subtitleDisabled = when {
                    embySub?.off == true -> true
                    embySub != null -> false
                    else -> resolvedPrePlay?.disableSubtitles ?: false
                }
                val effectiveQueue = if (forceStartFromBeginning && queue.isNotEmpty() && queueIndex in queue.indices) {
                    queue.mapIndexed { idx, req ->
                        if (idx == queueIndex) req.copy(resumePositionMs = 0L, initialPositionMsOverride = 0L) else req
                    }
                } else {
                    queue
                }

                onPlayMedia(
                    MediaPlaybackRequest(
                        url = manifest.contentUrl,
                        title = if (effectiveQueue.isNotEmpty() && !isMusicAlbum) titleFallback else manifest.title.ifBlank { titleFallback },
                        subtitle = subtitleFallback,
                        albumTitle = if (isMusicAlbum) (d?.title.orEmpty()) else "",
                        artworkUrl = artwork,
                        isAudio = forceAudio,
                        lyricsLrc = lrc,
                        headers = manifest.headers,
                        sameOriginHeaders = manifest.sameOriginHeaders,
                        streamHeaders = manifest.streamHeaders,
                        proxyFallbackUrl = manifest.proxyFallbackUrl,
                        activeRouteKind = manifest.activeRouteKind,
                        fallbackRoutes = manifest.fallbackRoutes,
                        originUrl = manifest.originUrl,
                        itemId = manifest.itemId,
                        server = manifest.server.ifBlank { activeServerName },
                        serverType = manifest.serverType.ifBlank { d?.serverType.orEmpty() },
                        mediaSourceId = manifest.mediaSourceId ?: effectiveSourceId.orEmpty(),
                        playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease,
                        progressSyncMode = manifest.progressSyncMode,
                        resumePositionMs = if (forceStartFromBeginning) 0L else manifest.resumePositionMs,
                        initialPositionMsOverride = if (forceStartFromBeginning) 0L else null,
                        chapters = manifest.chapters,
                        subtitles = manifest.subtitles.map {
                            SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                        },
                        queue = effectiveQueue,
                        queueIndex = queueIndex,
                        requestedPartItemId = partItemId,
                        externalPlayUrl = d?.playUrl,
                        externalPlaybackRequested = launchInExternalPlayer,
                        videoSpec = resolvedPrePlay?.source?.let { selected ->
                            com.moviepilot.media.playbackVariants(context, listOf(selected)).firstOrNull()?.video
                        },
                        audioCommentary = resolvedPrePlay?.audioCommentary,
                        subtitleForced = resolvedPrePlay?.subtitleForced,
                        manualAudio = targetItemId in prePlayState.manualAudioItems,
                        manualSubtitle = targetItemId in prePlayState.manualSubtitleItems,
                        preferredAudioIndex = resolvedPrePlay?.preferredAudioIndex,
                        preferredAudioLang = resolvedPrePlay?.preferredAudioLang,
                        preferredSubtitleId = preferredSubtitleId,
                        preferredSubtitleLang = preferredSubtitleLang,
                        disableSubtitles = subtitleDisabled,
                        danmakuEnabled = manifest.danmakuEnabled,
                        seriesName = manifest.seriesName,
                        seasonNumber = manifest.seasonNumber,
                        episodeNumber = manifest.episodeNumber,
                        year = manifest.year,
                        tmdbId = manifest.tmdbId,
                        isoHint = com.moviepilot.media.bluray.isIsoTarget(manifest.strmUrl),
                        probeDisc = manifest.strmUrl != null,
                        fileName = manifest.fileName,
                        fileSize = manifest.fileSize,
                    ),
                )
            } else {
                feedbackIsError = true
                feedback = "暂无法从媒体服务器获取该条目的直放流"
            }
        }
    }

    /** 蓝光弹窗选择「直接播放正片」或因无法访问共享回退时，走普通直放流即可。 */
    fun playMovieDirect() {
        val current = d ?: return
        val resolved = prePlayState.resolvePlayback(current.itemId, playbackPrefs.preferChineseSub)
        startStreamPlayback(
            targetItemId = current.itemId,
            titleFallback = current.title.ifBlank { fallbackTitle },
            subtitleFallback = listOfNotNull(
                activeServerName.ifBlank { null },
                current.year.ifBlank { null },
            ).joinToString(" · "),
            artwork = current.poster ?: fallbackPoster,
            sourceId = resolved?.mediaSourceId,
            prePlayOverride = resolved,
        )
    }

    /** 只在用户确认完整表单后创建订阅，取消弹层不会产生写请求。 */
    suspend fun handleSubscribeCurrent(draft: SubscribeItemDto) {
        if (isMutatingSubscribe) return
        isMutatingSubscribe = true
        val sNum = draft.season
        val (ok, msg, createdId) = try {
            repository.createOrUpdateSubscriptionFull(draft)
        } finally {
            isMutatingSubscribe = false
        }
        if (ok) {
            subscriptionState.draft = null
            if (isTv && sNum != null) {
                userSeasonOverrides[sNum] = true
                subscribedSeasons = subscribedSeasons + sNum
                if (createdId != null && createdId > 0) seasonSubscribeIds[sNum] = createdId
                feedback = "已订阅第 $sNum 季"
            } else {
                userMovieOverride = true
                subscribedMovie = true
                if (createdId != null && createdId > 0) movieSubscribeId = createdId
                feedback = "已添加到我的订阅"
            }
            feedbackIsError = false
        } else {
            feedbackIsError = true
            feedback = msg
        }
    }

    val externalLinks = remember(d, isTv) {
        if (d == null) {
            emptyList()
        } else {
            buildList {
                val mediaKindPath = if (isTv) "tv" else "movie"
                val traktKind = if (isTv) "show" else "movie"
                d.doubanId?.takeIf { it.isNotBlank() }?.let { dbId ->
                    add(ExternalLinkChipItem("豆瓣", "https://movie.douban.com/subject/$dbId/"))
                }
                d.imdbId?.takeIf { it.isNotBlank() }?.let { imdb ->
                    add(ExternalLinkChipItem("IMDb", "https://www.imdb.com/title/$imdb/"))
                }
                d.tmdbId?.takeIf { it.isNotBlank() }?.let { tmdb ->
                    add(ExternalLinkChipItem("TheMovieDb", "https://www.themoviedb.org/$mediaKindPath/$tmdb"))
                }
                when {
                    !d.imdbId.isNullOrBlank() ->
                        add(ExternalLinkChipItem("Trakt", "https://trakt.tv/search/imdb/${d.imdbId}?id_type=$traktKind"))
                    !d.tmdbId.isNullOrBlank() ->
                        add(ExternalLinkChipItem("Trakt", "https://trakt.tv/search/tmdb/${d.tmdbId}?id_type=$traktKind"))
                }
                d.tvdbId?.takeIf { it.isNotBlank() }?.let { tvdb ->
                    val tvdbKind = if (isTv) "series" else "movie"
                    add(ExternalLinkChipItem("TheTVDB", "https://thetvdb.com/dereferrer/$tvdbKind/$tvdb"))
                }
                d.playUrl?.takeIf { it.isNotBlank() }?.let { pUrl ->
                    add(ExternalLinkChipItem(d.server.ifBlank { "媒体服务器" }, pUrl))
                }
            }
        }
    }

    val scrollUpPxProvider: () -> Float = {
        if (listState.firstVisibleItemIndex == 0) {
            listState.firstVisibleItemScrollOffset.toFloat().coerceAtLeast(0f)
        } else {
            heroHeightPx
        }
    }
    val easedProvider: () -> Float = {
        val p = (scrollUpPxProvider() / (heroHeightPx * 0.62f)).coerceIn(0f, 1f)
        p * p * (3f - 2f * p)
    }
    val isHeroScrolledAway by remember(heroHeightPx) {
        derivedStateOf {
            listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset >= (heroHeightPx * 0.62f).toInt()
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Box(
            modifier = Modifier.fillMaxSize(),
        ) {
            if (colors.isDark && !isHeroScrolledAway) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            alpha = ((1f - easedProvider() * 1.15f).coerceAtLeast(0f)) * 0.55f
                        }
                        .background(Color(0xFF0A0A16)),
                )
            }

            // 底层摄影感视差 Hero 背景（仅在绘制层更新视差与透明度）
            if (!isHeroScrolledAway) {
                MediaServerDetailBackdrop(
                    scrollUpPxProvider = scrollUpPxProvider,
                    easedProvider = easedProvider,
                    heroHeight = heroHeight,
                    heroHeightPx = heroHeightPx,
                    detail = d,
                    fallbackTitle = fallbackTitle,
                    fallbackPoster = fallbackPoster,
                    isPortraitPhone = isPortraitPhone,
                    isMusicDetail = isMusicDetail,
                )
            }

            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = {
                    requestDetailReload(clearOverrides = true)
                },
                modifier = Modifier.fillMaxSize(),
            ) {
                if (isLoading && d == null) {
                    NativeMediaDetailSkeleton(
                        heroHeight = heroHeight,
                        isCompactLandscape = isCompactLandscape,
                        isLandscape = isLandscape,
                        showServerExtras = true,
                    )
                } else {
                ProvideSkeletonShimmer {
                // 合集（BoxSet）需要额外拉取合集内影片，供海报墙展示
                val isBoxSetDetail = d?.itemType?.equals("BoxSet", ignoreCase = true) == true ||
                    d?.itemType?.equals("CollectionFolder", ignoreCase = true) == true
                if (isBoxSetDetail) {
                    LaunchedEffect(d?.itemId, activeServerName) {
                        if (boxSetItems.isEmpty()) {
                            isLoadingBoxSetItems = true
                            boxSetItems = repository.fetchMediaServerBrowse(
                                server = activeServerName,
                                parentId = d?.itemId.orEmpty(),
                                limit = 60,
                            ).items
                            isLoadingBoxSetItems = false
                        }
                    }
                }
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(bottom = 32.dp + bottomOverlayInset),
                    verticalArrangement = Arrangement.spacedBy(if (isCompactLandscape) 14.dp else 20.dp),
                ) {
                    // 1. Hero 标题、服务器徽标与规格胶囊
                    item(key = "ms_hero") {
                        val displayTitle = if (d?.itemType.equals("Episode", ignoreCase = true) && !d?.seriesName.isNullOrBlank()) {
                            d!!.seriesName
                        } else {
                            d?.title?.ifBlank { fallbackTitle } ?: fallbackTitle
                        }
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(heroHeight),
                        ) {
                            Row(
                                modifier = Modifier
                                    .align(Alignment.BottomStart)
                                    .fillMaxWidth()
                                    .padding(horizontal = margin, vertical = if (isCompactLandscape) 8.dp else 14.dp),
                                horizontalArrangement = Arrangement.spacedBy(if (isCompactLandscape) 12.dp else 14.dp),
                                verticalAlignment = Alignment.Bottom,
                            ) {
                            if (!isMusicDetail) {
                                val heroPoster = d?.poster ?: d?.thumb ?: fallbackPoster
                                Box(
                                    modifier = Modifier
                                        .width(if (isCompactLandscape) 76.dp else 104.dp)
                                        .aspectRatio(2f / 3f)
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(colors.surfaceContainerHigh)
                                        .border(0.8.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(12.dp)),
                                ) {
                                    if (!heroPoster.isNullOrBlank()) {
                                        AsyncImage(
                                            model = heroPoster,
                                            contentDescription = displayTitle,
                                            contentScale = ContentScale.Crop,
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                    }
                                    if (activeServerName.isNotBlank()) {
                                        Row(
                                            modifier = Modifier
                                                .align(Alignment.TopStart)
                                                .padding(4.dp)
                                                .clip(CircleShape)
                                                .background(Color.Black.copy(alpha = 0.58f))
                                                .border(0.5.dp, Color.White.copy(alpha = 0.22f), CircleShape)
                                                .padding(horizontal = 5.dp, vertical = 2.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                                        ) {
                                            NativeEntityLogo(
                                                kind = "mediaserver",
                                                value = (d?.serverType?.ifBlank { activeServerName }) ?: activeServerName,
                                                size = 10.dp,
                                                cornerRadius = 2.dp,
                                            )
                                            Text(
                                                text = if (activeServerName == "MoviePilot Local") "本地" else activeServerName,
                                                color = Color.White,
                                                fontSize = 9.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                maxLines = 1,
                                            )
                                        }
                                    }
                                }
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                horizontalAlignment = Alignment.Start,
                                verticalArrangement = Arrangement.spacedBy(if (isCompactLandscape) 4.dp else 8.dp),
                            ) {
                                if (isMusicDetail) {
                                    val coverUrl = d?.poster ?: d?.thumb ?: d?.backdrop ?: fallbackPoster
                                    var coverFailed by remember(coverUrl) { mutableStateOf(false) }
                                    val coverSize = if (isCompactLandscape) 92.dp else 164.dp
                                    Box(
                                        modifier = Modifier
                                            .size(coverSize)
                                            .clip(RoundedCornerShape(18.dp))
                                            .background(
                                                Brush.linearGradient(
                                                    if (colors.isDark) {
                                                        listOf(colors.accent.copy(alpha = 0.28f), Color(0xFF28203A))
                                                    } else {
                                                        listOf(colors.accent.copy(alpha = 0.18f), colors.surfaceContainerHigh)
                                                    },
                                                ),
                                            )
                                            .border(0.8.dp, if (colors.isDark) Color.White.copy(alpha = 0.20f) else colors.chipBorder, RoundedCornerShape(18.dp)),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        if (!coverUrl.isNullOrBlank() && !coverFailed) {
                                            AsyncImage(
                                                model = coverUrl,
                                                contentDescription = displayTitle,
                                                contentScale = ContentScale.Crop,
                                                onError = { coverFailed = true },
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        } else {
                                            Icon(
                                                imageVector = if (isAudioItem) Icons.Rounded.MusicNote else Icons.Rounded.Album,
                                                contentDescription = null,
                                                tint = colors.textMuted.copy(alpha = 0.78f),
                                                modifier = Modifier.size(if (isCompactLandscape) 36.dp else 56.dp),
                                            )
                                        }
                                    }
                                    Spacer(Modifier.height(if (isCompactLandscape) 2.dp else 4.dp))
                                }

                                // 单集 / 分季条目通常没有独立 LOGO，回退到父剧集 LOGO，避免只剩纯文字标题
                                val heroLogoUrl = d?.logoUrl?.takeIf { it.isNotBlank() }
                                    ?: fallbackLogo?.takeIf { it.isNotBlank() }
                                val hasLogo = !heroLogoUrl.isNullOrBlank()
                                Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterStart) {
                                    if (!hasLogo) {
                                        Text(
                                            text = displayTitle.ifBlank { "媒体库详情" },
                                            style = TextStyle(
                                                color = if (colors.isDark) Color.White else colors.textPrimary,
                                                fontSize = if (isCompactLandscape) 22.sp else 26.sp,
                                                fontWeight = FontWeight.ExtraBold,
                                                shadow = if (colors.isDark) {
                                                    Shadow(
                                                        color = Color.Black.copy(alpha = 0.55f),
                                                        offset = Offset(0f, 2f),
                                                        blurRadius = 12f,
                                                    )
                                                } else {
                                                    Shadow(
                                                        color = Color.White.copy(alpha = 0.78f),
                                                        offset = Offset(0f, 1.5f),
                                                        blurRadius = 10f,
                                                    )
                                                },
                                            ),
                                            textAlign = TextAlign.Start,
                                            maxLines = if (isCompactLandscape) 1 else 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    } else {
                                        AsyncImage(
                                            model = heroLogoUrl,
                                            contentDescription = displayTitle,
                                            contentScale = ContentScale.Fit,
                                            modifier = Modifier
                                                .fillMaxWidth(if (isCompactLandscape) 0.62f else 0.82f)
                                                .height(if (isCompactLandscape) 44.dp else 60.dp),
                                        )
                                    }
                                }
                                // LOGO 与文字名称共存：有 LOGO 时仍保留一行清晰可读的片名，超宽自动换到第二行
                                if (hasLogo && displayTitle.isNotBlank()) {
                                    Text(
                                        text = displayTitle,
                                        color = if (colors.isDark) Color.White.copy(alpha = 0.96f) else colors.textPrimary,
                                        fontSize = 17.sp,
                                        fontWeight = FontWeight.Bold,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.offset(y = 3.dp),
                                    )
                                }

                                if (isMusicDetail) {
                                    val musicSub = listOfNotNull(
                                        d?.resolvedArtist?.takeIf { it.isNotBlank() },
                                        d?.album?.takeIf { it.isNotBlank() && !it.equals(displayTitle, ignoreCase = true) },
                                    ).joinToString(" · ")
                                    if (musicSub.isNotBlank()) {
                                        Text(
                                            text = musicSub,
                                            color = if (colors.isDark) Color.White.copy(alpha = 0.80f) else colors.textSecondary,
                                            fontSize = 14.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            textAlign = TextAlign.Center,
                                        )
                                    }
                                } else if (!isCompactLandscape) {
                                    Spacer(Modifier.height(0.dp))
                                }

                                val resolutionTag = remember(primaryVideoTrack) {
                                    val wPx = primaryVideoTrack?.width ?: 0
                                    val hPx = primaryVideoTrack?.height ?: 0
                                    when {
                                        wPx >= 3800 || hPx >= 2100 -> "4K"
                                        wPx >= 1900 || hPx >= 1000 -> "1080P"
                                        wPx >= 1200 || hPx >= 700 -> "720P"
                                        else -> null
                                    }
                                }
                                val heroSpecLine = remember(
                                    d,
                                    isMusicAlbum,
                                    isAudioItem,
                                    episodes.size,
                                    seasons.size,
                                    selectedSource,
                                    primaryVideoTrack,
                                    resolutionTag,
                                ) {
                                    buildList {
                                        if (isMusicAlbum) {
                                            val count = episodes.size.takeIf { it > 0 } ?: d?.childCount?.takeIf { it > 0 }
                                            if (count != null) add("共 $count 首")
                                            formatCinemaDuration(d?.durationMs)?.let { add(it) }
                                            formatCinemaPremiereDate(d?.premiereDate, d?.year)?.let { add(it) }
                                        } else if (isAudioItem) {
                                            MoviePilotRepository.formatTrackDurationMs(d?.durationMs ?: selectedSource?.durationMs)?.let { add(it) }
                                            formatCinemaPremiereDate(d?.premiereDate, d?.year)?.let { add(it) }
                                            selectedSource?.container?.uppercase()?.takeIf { it.isNotBlank() }?.let { add(it) }
                                            formatCinemaCompactFileSize(selectedSource?.size)?.let { add(it) }
                                        } else {
                                            d?.year?.takeIf { it.isNotBlank() }?.let { add(it) }
                                            if (d?.itemType.equals("Series", ignoreCase = true) && seasons.isNotEmpty()) {
                                                add("共 ${seasons.size} 季")
                                            } else if (d?.itemType.equals("Season", ignoreCase = true) && episodes.isNotEmpty()) {
                                                add("共 ${episodes.size} 集")
                                            } else {
                                                formatCinemaDuration(d?.durationMs ?: selectedSource?.durationMs)?.let { add(it) }
                                            }
                                            resolutionTag?.let { add(it) }
                                            primaryVideoTrack?.videoRange?.takeIf { it.isNotBlank() }?.let { add(it) }
                                            formatCinemaFrameRate(primaryVideoTrack?.frameRate)?.let { add(it) }
                                            formatCinemaCompactFileSize(selectedSource?.size)?.let { add(it) }
                                        }
                                    }.distinct().joinToString("  ")
                                }
                                if (heroSpecLine.isNotBlank()) {
                                    Text(
                                        text = heroSpecLine,
                                        color = if (colors.isDark) Color.White.copy(alpha = 0.88f) else colors.textPrimary.copy(alpha = 0.84f),
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Medium,
                                        textAlign = TextAlign.Start,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }

                                if (!d?.genres.isNullOrEmpty() && !isCompactLandscape) {
                                    Text(
                                        text = d!!.genres.take(3).joinToString(" · "),
                                        color = if (colors.isDark) Color.White.copy(alpha = 0.78f) else colors.textSecondary,
                                        fontSize = 12.5.sp,
                                        fontWeight = FontWeight.Medium,
                                        textAlign = TextAlign.Start,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }

                                val resolvedBadges = multiRatings.ifEmpty {
                                    if (d != null) {
                                        repository.seedRatingsForCard(
                                            item = toCardSeed(d),
                                            criticRating = d.criticRating,
                                            serverRatings = d.ratings,
                                        )
                                    } else {
                                        emptyList()
                                    }
                                }
                                if (resolvedBadges.isNotEmpty()) {
                                    MultiSourceRatingsRow(
                                        badges = resolvedBadges.take(5).map { it.source to it.label },
                                        isDark = colors.isDark,
                                        metrics = MultiSourceRatingsMetrics.Hero,
                                    )
                                } else if ((d?.rating ?: 0.0) > 0.0) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                                    ) {
                                        Icon(Icons.Rounded.Star, contentDescription = null, tint = Color(0xFFFFC845), modifier = Modifier.size(16.dp))
                                        Text(String.format("%.1f", d!!.rating), color = Color(0xFFFFC845), fontWeight = FontWeight.Bold, fontSize = 14.sp)
                                    }
                                }
                            }
                            }
                        }
                    }

                    if (d != null) {
                        // 1.5 海报下方三按钮：洗版（第一位、最宽）/ 搜索 / 收藏
                        item(key = "ms_quick_actions") {
                            val quickHeight = if (isCompactLandscape) 42.dp else 46.dp
                            val allowQuickSubscribe = !isMusicDetail && grants?.subscribe == true &&
                                grants.features[if (isTv) "subscribe.tv" else "subscribe.movie"] != false
                            val quickSubscribeLabel = when {
                                isCurrentSubscribed && isTv && effectiveSubscribedSeasons.size > 1 ->
                                    "已订阅 ${effectiveSubscribedSeasons.size} 季"
                                isCurrentSubscribed && isTv ->
                                    "第 ${if (currentSeasonNum in effectiveSubscribedSeasons) currentSeasonNum else (effectiveSubscribedSeasons.firstOrNull() ?: currentSeasonNum)} 季已订阅"
                                isCurrentSubscribed -> "已订阅"
                                subscriptionState.preparing -> "准备中…"
                                subscriptionState.complete == true && isTv -> "洗版第 $currentSeasonNum 季"
                                subscriptionState.complete == true -> "洗版"
                                isTv -> "订阅第 $currentSeasonNum 季"
                                else -> "添加订阅"
                            }
                            val isBoxSetQuick = d.itemType.equals("BoxSet", ignoreCase = true) ||
                                d.itemType.equals("CollectionFolder", ignoreCase = true) ||
                                d.itemType.equals("Folder", ignoreCase = true)
                            val canTogglePlayedQuick = !isMusicDetail && !isBoxSetQuick &&
                                activeServerName.isNotBlank() && d.itemId.isNotBlank()
                            val knownSubscribeIdQuick = if (isTv) {
                                val targetSeason = if (currentSeasonNum in effectiveSubscribedSeasons) {
                                    currentSeasonNum
                                } else {
                                    effectiveSubscribedSeasons.minOrNull() ?: currentSeasonNum
                                }
                                seasonSubscribeIds[targetSeason] ?: libraryStatus.seasonSubscribeIds[targetSeason]
                            } else {
                                movieSubscribeId ?: libraryStatus.subscribeId
                            }
                            val showSubFilesQuick = allowQuickSubscribe && isCurrentSubscribed &&
                                knownSubscribeIdQuick != null && knownSubscribeIdQuick > 0
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = margin),
                                horizontalArrangement = Arrangement.SpaceEvenly,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                if (canTogglePlayedQuick) {
                                    Surface(
                                        onClick = { updatePlayed(d.itemId, !d.played) },
                                        enabled = updatingPlayedItemId == null,
                                        shape = CircleShape,
                                        color = if (d.played) {
                                            Color(0xFF1F9D55).copy(alpha = if (colors.isDark) 0.20f else 0.13f)
                                        } else {
                                            colors.surfaceContainerHigh
                                        },
                                        border = BorderStroke(
                                            0.8.dp,
                                            if (d.played) Color(0xFF1F9D55).copy(alpha = 0.42f) else colors.chipBorder,
                                        ),
                                        modifier = Modifier.size(quickHeight),
                                    ) {
                                        Box(contentAlignment = Alignment.Center) {
                                            Icon(
                                                if (d.played) Icons.Rounded.CheckCircle else Icons.Outlined.CheckCircle,
                                                contentDescription = if (d.played) "取消已观看" else "标记为已观看",
                                                tint = if (d.played) Color(0xFF1F9D55) else colors.textPrimary,
                                                modifier = Modifier.size(21.dp),
                                            )
                                        }
                                    }
                                }
                                Surface(
                                    onClick = { toggleFavorite(d) },
                                    enabled = !isUpdatingFavorite && activeServerName.isNotBlank(),
                                    shape = CircleShape,
                                    color = if (isFavorited) {
                                        Color(0xFFFF3B30).copy(alpha = if (colors.isDark) 0.20f else 0.13f)
                                    } else {
                                        colors.surfaceContainerHigh
                                    },
                                    border = BorderStroke(
                                        0.8.dp,
                                        if (isFavorited) Color(0xFFFF3B30).copy(alpha = 0.42f) else colors.chipBorder,
                                    ),
                                    modifier = Modifier.size(quickHeight),
                                ) {
                                    Box(contentAlignment = Alignment.Center) {
                                        Icon(
                                            if (isFavorited) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                                            contentDescription = if (isFavorited) "取消收藏" else "收藏",
                                            tint = if (isFavorited) Color(0xFFFF3B30) else colors.textPrimary,
                                            modifier = Modifier.size(21.dp),
                                        )
                                    }
                                }
                                if (allowQuickSubscribe) {
                                    Surface(
                                        onClick = {
                                            if (isCurrentSubscribed) {
                                                showUnsubscribeDialog = true
                                            } else {
                                                scope.launch {
                                                    subscriptionState.preparing = true
                                                    try {
                                                        val seed = toCardSeed(d)
                                                        val season = if (isTv) currentSeasonNum else null
                                                        val complete = subscriptionState.complete
                                                            ?: repository.fetchMediaLibraryComplete(seed, season)
                                                        subscriptionState.draft = repository.prepareMediaLibrarySubscription(seed, season, complete)
                                                        if (subscriptionState.draft == null) {
                                                            feedbackIsError = true
                                                            feedback = "无法获取媒体标识或默认订阅规则，请重试"
                                                        }
                                                    } finally {
                                                        subscriptionState.preparing = false
                                                    }
                                                }
                                            }
                                        },
                                        enabled = !isMutatingSubscribe && !subscriptionState.preparing,
                                        shape = CircleShape,
                                        color = if (isCurrentSubscribed) Color(0xFF1F9D55) else colors.surfaceContainerHigh,
                                        border = BorderStroke(0.8.dp, if (isCurrentSubscribed) Color(0xFF1F9D55).copy(alpha = 0.5f) else colors.chipBorder),
                                        modifier = Modifier.size(quickHeight),
                                    ) {
                                        Box(contentAlignment = Alignment.Center) {
                                            Icon(
                                                if (isCurrentSubscribed) Icons.Rounded.Bookmark else Icons.Outlined.BookmarkBorder,
                                                contentDescription = quickSubscribeLabel,
                                                tint = if (isCurrentSubscribed) Color.White else colors.textPrimary,
                                                modifier = Modifier.size(21.dp),
                                            )
                                        }
                                    }
                                }
                                if (showSubFilesQuick) {
                                    Surface(
                                        onClick = { activeSubscribeFilesId = knownSubscribeIdQuick },
                                        shape = CircleShape,
                                        color = colors.surfaceContainerHigh,
                                        border = BorderStroke(0.8.dp, colors.chipBorder),
                                        modifier = Modifier.size(quickHeight),
                                    ) {
                                        Box(contentAlignment = Alignment.Center) {
                                            Icon(
                                                Icons.Rounded.FolderOpen,
                                                contentDescription = "订阅文件详情",
                                                tint = colors.textPrimary,
                                                modifier = Modifier.size(21.dp),
                                            )
                                        }
                                    }
                                }
                                if (resourceSearchEnabled) {
                                    Surface(
                                        onClick = { onSearchResource(d.seriesName.ifBlank { d.title }) },
                                        shape = CircleShape,
                                        color = colors.surfaceContainerHigh,
                                        border = BorderStroke(0.8.dp, colors.chipBorder),
                                        modifier = Modifier.size(quickHeight),
                                    ) {
                                        Box(contentAlignment = Alignment.Center) {
                                            Icon(
                                                Icons.Rounded.Search,
                                                contentDescription = "搜索资源",
                                                tint = colors.textPrimary,
                                                modifier = Modifier.size(21.dp),
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        // 2. 两层影院播放操作区：第一层白色进度播放胶囊 + 第二层居中极简图标行 + 播前选轨卡
                        item(key = "ms_actions") {
                            val smartEpIdx = remember(episodes, isMusicAlbum) {
                                if (isMusicAlbum) {
                                    MoviePilotRepository.smartNextPlayableTrackIndex(episodes) ?: 0
                                } else {
                                    MoviePilotRepository.smartNextPlayableEpisodeIndex(episodes) ?: 0
                                }
                            }
                            val targetPlayEpIdx = if (episodes.isNotEmpty()) {
                                if (d.itemType.equals("Episode", ignoreCase = true)) {
                                    episodes.indexOfFirst { it.itemId == d.itemId }.takeIf { it >= 0 } ?: smartEpIdx
                                } else {
                                    episodes.indexOfFirst { it.itemId == selectedEpisodeId }.takeIf { it >= 0 } ?: smartEpIdx
                                }
                            } else {
                                0
                            }
                            val targetPlayEp = if (episodes.isNotEmpty() && !d.itemType.equals("Episode", ignoreCase = true)) {
                                episodes.getOrNull(targetPlayEpIdx)
                            } else {
                                null
                            }
                            val playTargetId = targetPlayEp?.itemId ?: d.itemId
                            val playTargetResumeMs = targetPlayEp?.resumePositionMs ?: d.resumePositionMs
                            val playTargetDurationMs = targetPlayEp?.durationMs ?: d.durationMs ?: selectedSource?.durationMs
                            val playTargetPlayedPct = targetPlayEp?.playedPercentage ?: d.playedPercentage
                            val playTargetIsPlayed = targetPlayEp?.played ?: d.played
                            val hasActiveResume = !playTargetIsPlayed && (
                                if (isMusicDetail) playTargetResumeMs >= 1_000L else playTargetResumeMs > 0L
                                )
                            val progressFraction = computeCinemaProgressFraction(
                                resumePositionMs = playTargetResumeMs,
                                durationMs = playTargetDurationMs,
                                playedPercentage = playTargetPlayedPct,
                                isPlayed = playTargetIsPlayed,
                            )
                            val resolvedPrePlay = if (isMusicDetail) {
                                null
                            } else {
                                prePlayState.resolvePlayback(playTargetId, playbackPrefs.preferChineseSub)
                            }
                            val resolvedSourceId = resolvedPrePlay?.mediaSourceId
                            // BD-J 探测未完成前先显示检测态，避免按钮从「蓝光原盘」闪成「播放」。
                            val blurayChecking = !isMusicDetail && targetPlayEp == null && canPrecheckBluray &&
                                (!blurayPrechecked || (blurayPresence?.isBluray == true && blurayBdj == null))
                            val blurayActive = !isMusicDetail && targetPlayEp == null && !blurayBdjUnknown &&
                                blurayPresence?.isBluray == true && blurayBdj == false
                            val hasPlay = !isMusicAlbum || episodes.isNotEmpty()
                            val playLabel: String
                            val playTimecode: String?
                            when {
                                isMusicAlbum -> {
                                    playLabel = if (hasActiveResume) "播放" else "播放全部"
                                    playTimecode = if (hasActiveResume) formatCinemaTimecode(playTargetResumeMs) else null
                                }
                                blurayChecking -> {
                                    playLabel = "检测蓝光…"
                                    playTimecode = null
                                }
                                blurayActive -> {
                                    playLabel = "蓝光原盘"
                                    playTimecode = null
                                }
                                // 直接打开单集详情时也要明确播放的是哪一集
                                d.itemType.equals("Episode", ignoreCase = true) -> {
                                    val epNum = d.episodeNumber?.takeIf { it > 0 }
                                    val seasonNum = d.seasonNumber?.takeIf { it > 0 }
                                    playLabel = when {
                                        epNum != null && seasonNum != null -> "播放 S%02dE%02d".format(seasonNum, epNum)
                                        epNum != null -> "播放 E%02d".format(epNum)
                                        else -> "播放"
                                    }
                                    playTimecode = if (hasActiveResume) formatCinemaTimecode(playTargetResumeMs) else null
                                }
                                targetPlayEp != null -> {
                                    val epCode = "E%02d".format(targetPlayEp.episodeNumber ?: (targetPlayEpIdx + 1))
                                    playLabel = "播放 $epCode"
                                    playTimecode = if (hasActiveResume) "· ${formatCinemaTimecode(playTargetResumeMs)}" else null
                                }
                                else -> {
                                    playLabel = "播放"
                                    playTimecode = if (hasActiveResume) formatCinemaTimecode(playTargetResumeMs) else null
                                }
                            }
                            val launchPrimaryPlayback: (Boolean) -> Unit = { startFromZero ->
                                val queue = buildSeasonOrAlbumQueue(d)
                                val titleFallback = if (targetPlayEp != null && !isMusicAlbum) {
                                    val epNum = targetPlayEp.episodeNumber ?: (targetPlayEpIdx + 1)
                                    "${d.seriesName.ifBlank { d.title }} E%02d · ${targetPlayEp.title}".format(epNum)
                                } else {
                                    targetPlayEp?.title?.ifBlank { d.title } ?: d.title
                                }
                                startStreamPlayback(
                                    targetItemId = playTargetId,
                                    titleFallback = titleFallback,
                                    subtitleFallback = listOfNotNull(
                                        activeServerName.ifBlank { null },
                                        d.year.ifBlank { null },
                                    ).joinToString(" · "),
                                    artwork = targetPlayEp?.thumb ?: d.poster ?: fallbackPoster,
                                    sourceId = resolvedSourceId,
                                    queue = queue,
                                    queueIndex = targetPlayEpIdx,
                                    prePlayOverride = resolvedPrePlay,
                                    forceStartFromBeginning = startFromZero,
                                )
                            }
                            val isBoxSet = d.itemType.equals("BoxSet", ignoreCase = true) ||
                                d.itemType.equals("CollectionFolder", ignoreCase = true) ||
                                d.itemType.equals("Folder", ignoreCase = true)
                            val canTogglePlayed = !isMusicDetail && !isBoxSet && activeServerName.isNotBlank() && d.itemId.isNotBlank()
                            val allowSubscribe = !isMusicDetail && grants?.subscribe == true &&
                                grants.features[if (isTv) "subscribe.tv" else "subscribe.movie"] != false
                            val knownSubscribeId = if (isTv) {
                                val targetSeason = if (currentSeasonNum in effectiveSubscribedSeasons) {
                                    currentSeasonNum
                                } else {
                                    effectiveSubscribedSeasons.minOrNull()
                                }
                                targetSeason?.let { seasonSubscribeIds[it] ?: libraryStatus.seasonSubscribeIds[it] }
                            } else {
                                movieSubscribeId ?: libraryStatus.subscribeId
                            }
                            val subscribeLabel = when {
                                isCurrentSubscribed && isTv && effectiveSubscribedSeasons.size > 1 ->
                                    "已订阅 ${effectiveSubscribedSeasons.size} 季"
                                isCurrentSubscribed && isTv ->
                                    "第 ${if (currentSeasonNum in effectiveSubscribedSeasons) currentSeasonNum else (effectiveSubscribedSeasons.firstOrNull() ?: currentSeasonNum)} 季已订阅"
                                isCurrentSubscribed -> "已订阅"
                                subscriptionState.preparing -> "准备中…"
                                subscriptionState.complete == true && isTv -> "洗版第 $currentSeasonNum 季"
                                subscriptionState.complete == true -> "洗版"
                                isTv -> "订阅第 $currentSeasonNum 季"
                                else -> "添加订阅"
                            }

                            Column(
                                modifier = Modifier.padding(horizontal = margin),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                // Tier 1：全宽居中白色影院播放胶囊（内嵌左侧播放进度填充与等宽时间码）
                                // 续播时右侧并排一枚独立「从头播放」圆钮，保证足够大的独立点击区
                                // 合集条目本身不可播放，改为下方海报墙选择具体影片
                                val showRestart = hasPlay && hasActiveResume && !blurayChecking && !blurayActive
                                if (!isBoxSet) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    CinemaPlayProgressPill(
                                        label = playLabel,
                                        timecode = playTimecode,
                                        progressFraction = if (blurayChecking || blurayActive) 0f else progressFraction,
                                        icon = when {
                                            blurayChecking -> Icons.Rounded.HourglassEmpty
                                            blurayActive -> Icons.Rounded.Album
                                            else -> Icons.Rounded.PlayArrow
                                        },
                                        enabled = hasPlay,
                                        isCompactLandscape = isCompactLandscape,
                                        modifier = if (showRestart) Modifier.weight(1f) else Modifier.fillMaxWidth(),
                                        onClick = {
                                            // 预检已命中蓝光时直接弹窗；BD-J 检测中先不响应，完成后按普通视频起播。
                                            if (blurayActive) {
                                                blurayDialogOpen = true
                                            } else if (!blurayChecking) {
                                                launchPrimaryPlayback(false)
                                            }
                                        },
                                    )
                                    if (showRestart) {
                                        Surface(
                                            onClick = { launchPrimaryPlayback(true) },
                                            shape = CircleShape,
                                            color = colors.surfaceContainerHigh,
                                            border = BorderStroke(0.8.dp, colors.chipBorder),
                                            modifier = Modifier.size(if (isCompactLandscape) 44.dp else 50.dp),
                                        ) {
                                            Box(contentAlignment = Alignment.Center) {
                                                Icon(
                                                    Icons.Rounded.Replay,
                                                    contentDescription = "从头播放",
                                                    tint = colors.textPrimary,
                                                    modifier = Modifier.size(22.dp),
                                                )
                                            }
                                        }
                                    }
                                }
                                }

                                // 原盘路径不可达时明确提示：当前走普通视频播放，不提供蓝光入口。
                                if (blurayBdjUnknown && !isMusicAlbum) {
                                    Text(
                                        text = "原盘路径无法访问，已按普通视频播放",
                                        color = colors.warning,
                                        fontSize = 12.sp,
                                    )
                                }

                                val parts = MediaServerMultipart.playableParts(currentPartDetail?.parts.orEmpty())
                                if (parts.isNotEmpty()) {
                                    Text("选段 · ${currentPartDetail?.partCount ?: parts.size} 段", fontWeight = FontWeight.Bold)
                                    parts.forEachIndexed { index, part ->
                                        TextButton(onClick = {
                                            val ownerId = partOwnerId ?: d.itemId
                                            val queue = buildSeasonOrAlbumQueue(d)
                                            startStreamPlayback(ownerId, currentPartDetail?.title ?: d.title, activeServerName,
                                                d.poster ?: fallbackPoster, queue = queue,
                                                queueIndex = queue.indexOfFirst { it.itemId == ownerId }.coerceAtLeast(0),
                                                partItemId = part.itemId)
                                        }) {
                                            Text("第 ${index + 1} 段 · ${part.name}", modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            part.durationMs?.takeIf { it > 0 }?.let { Text(com.moviepilot.media.formatDurationMs(it)) }
                                        }
                                    }
                                }

                                // 播前版本 / 音轨 / 字幕选择器卡（1:1 对齐 iOS prePlayTrackSelectorCard）
                                if (!isMusicDetail && selectedSource != null) {
                                    val curAudioLabel = audioStreams.getOrNull(selectedPrePlayAudioOrdinal)?.let {
                                        formatAudioStreamSummary(it, selectedPrePlayAudioOrdinal)
                                    } ?: "默认音轨"
                                    val curSubtitleLabel = when {
                                        selectedPrePlaySubtitleIdx < 0 -> "关闭字幕"
                                        subtitleStreams.isNotEmpty() -> subtitleStreams.getOrNull(selectedPrePlaySubtitleIdx)?.let {
                                            formatSubtitleStreamSummary(it, selectedPrePlaySubtitleIdx)
                                        } ?: "默认字幕"
                                        else -> "无字幕"
                                    }
                                    CinematicPanel(padding = 0.dp, showsShadow = false) {
                                        Column {
                                            PrePlaySelectorRow(
                                                label = if (effectiveSources.size > 1) "版本" else "视频",
                                                value = formatSourceSpecSummary(selectedSource, selectedSourceIndex),
                                                interactive = effectiveSources.size > 1,
                                                onClick = {
                                                    pendingEpisodePlayback = null
                                                    showVersionPickerSheet = true
                                                },
                                            )
                                            if (audioStreams.isNotEmpty()) {
                                                HorizontalDivider(color = colors.divider, modifier = Modifier.padding(start = 16.dp))
                                                PrePlaySelectorRow(
                                                    label = "音轨",
                                                    value = curAudioLabel,
                                                    interactive = audioStreams.size > 1,
                                                    onClick = { showPrePlayAudioSheet = true },
                                                )
                                            }
                                            if (subtitleStreams.isNotEmpty()) {
                                                HorizontalDivider(color = colors.divider, modifier = Modifier.padding(start = 16.dp))
                                                PrePlaySelectorRow(
                                                    label = "字幕",
                                                    value = curSubtitleLabel,
                                                    interactive = true,
                                                    onClick = { showPrePlaySubtitleSheet = true },
                                                )
                                            }
                                        }
                                    }
                                }

                                feedback?.let { msg ->
                                    Text(
                                        text = msg,
                                        color = if (feedbackIsError) colors.warning else colors.success,
                                        fontSize = 13.sp,
                                    )
                                }
                            }
                        }

                        // 2.5 合集（BoxSet）内容：以海报墙列出合集内影片，点击进入各自详情
                        if (isBoxSetDetail) {
                            item(key = "ms_boxset_items") {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = margin),
                                    verticalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text("合集影片", color = colors.textPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                                        if (boxSetItems.isNotEmpty()) {
                                            Text("共 ${boxSetItems.size} 部", color = colors.textMuted, fontSize = 13.sp)
                                        }
                                    }
                                    if (isLoadingBoxSetItems && boxSetItems.isEmpty()) {
                                        NativeEpisodeShelfSkeleton(
                                            cardWidth = 104.dp,
                                            cardHeight = 156.dp,
                                            count = 3,
                                            showHeader = false,
                                        )
                                    } else if (boxSetItems.isEmpty()) {
                                        Text("该合集暂无可展示的影片", color = colors.textMuted, fontSize = 13.sp)
                                    } else {
                                        boxSetItems.chunked(3).forEach { rowItems ->
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                                            ) {
                                                rowItems.forEach { movie ->
                                                    Column(
                                                        modifier = Modifier
                                                            .weight(1f)
                                                            .clip(RoundedCornerShape(12.dp))
                                                            .clickable {
                                                                onOpenServerDetail(
                                                                    movie.itemId,
                                                                    movie.server.ifBlank { activeServerName },
                                                                    movie.title,
                                                                    movie.poster,
                                                                )
                                                            },
                                                        verticalArrangement = Arrangement.spacedBy(6.dp),
                                                    ) {
                                                        Box(
                                                            modifier = Modifier
                                                                .fillMaxWidth()
                                                                .aspectRatio(2f / 3f)
                                                                .clip(RoundedCornerShape(12.dp))
                                                                .background(colors.chipFill),
                                                        ) {
                                                            val art = movie.poster ?: movie.imageUrl ?: movie.thumb
                                                            if (!art.isNullOrBlank()) {
                                                                AsyncImage(
                                                                    model = art,
                                                                    contentDescription = movie.title,
                                                                    contentScale = ContentScale.Crop,
                                                                    modifier = Modifier.fillMaxSize(),
                                                                )
                                                            }
                                                        }
                                                        Text(
                                                            text = movie.title,
                                                            color = colors.textPrimary,
                                                            fontSize = 12.5.sp,
                                                            fontWeight = FontWeight.Medium,
                                                            maxLines = 2,
                                                            overflow = TextOverflow.Ellipsis,
                                                        )
                                                    }
                                                }
                                                // 末行不足 3 个时补位，保证海报宽度一致
                                                repeat(3 - rowItems.size) {
                                                    Spacer(Modifier.weight(1f))
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 3. 剧情简介（与影视详情页保持裸排样式）
                        if (d.overview.isNotBlank() || d.studios.isNotEmpty()) {
                            item(key = "ms_overview") {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = margin + 2.dp, vertical = 2.dp)
                                        .clickable { expandOverview = !expandOverview },
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text("剧情简介", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                    }
                                    if (d.overview.isNotBlank()) {
                                        Text(
                                            text = d.overview,
                                            color = colors.textSecondary,
                                            fontSize = 14.sp,
                                            lineHeight = 22.sp,
                                            maxLines = if (expandOverview) Int.MAX_VALUE else 4,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    if (d.studios.isNotEmpty()) {
                                        Text(
                                            text = "出品：${d.studios.take(3).joinToString(" / ")}",
                                            color = colors.textMuted,
                                            fontSize = 12.sp,
                                        )
                                    }
                                }
                            }
                        }

                        // 4. 剧集列表 / 音乐专辑曲目列表
                        if (seasons.isNotEmpty() || episodes.isNotEmpty() || isLoadingEpisodes) {
                            item(key = "ms_episodes") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    if (!isMusicAlbum && !isMusicDetail && seasons.size > 1) {
                                        LazyRow(
                                            state = seasonsRowState,
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            items(seasons, key = { "season_poster_${it.itemId}_${it.seasonNumber}" }) { sea ->
                                                val sNum = sea.seasonNumber ?: 1
                                                val isPicked = (selectedSeasonId != null && sea.itemId == selectedSeasonId) ||
                                                    (selectedSeasonId == null && selectedSeasonNum == sNum)
                                                val seasonPoster = sea.poster?.takeIf { it.isNotBlank() }
                                                    ?: sea.thumb?.takeIf { it.isNotBlank() }
                                                    ?: d.poster
                                                Column(
                                                    modifier = Modifier
                                                        .width(96.dp)
                                                        .clickable {
                                                            if (!isPicked) {
                                                                val requestSeq = ++seasonLoadRequestSeq
                                                                selectedSeasonId = sea.itemId
                                                                selectedSeasonNum = sNum
                                                                val seasonCacheKey = sea.itemId.ifBlank { "season:$sNum" }
                                                                val cachedSeasonEps = seasonEpisodesCache[seasonCacheKey]
                                                                if (cachedSeasonEps != null) {
                                                                    episodes = cachedSeasonEps
                                                                    val smartIdx = MoviePilotRepository.smartNextPlayableEpisodeIndex(cachedSeasonEps) ?: 0
                                                                    val firstEp = cachedSeasonEps.getOrNull(smartIdx)
                                                                    selectedEpisodeId = firstEp?.itemId
                                                                    isLoadingEpisodes = false
                                                                    if (d.mediaSources.isEmpty()) {
                                                                        prePlayState = prePlayState.withPreviewedEpisodeId(firstEp?.itemId)
                                                                        scope.launch {
                                                                            ensureEpisodeSourcesLoaded(
                                                                                epItemId = firstEp?.itemId,
                                                                                srv = activeServerName,
                                                                                activate = false,
                                                                            )
                                                                        }
                                                                    }
                                                                } else {
                                                                    isLoadingEpisodes = true
                                                                    scope.launch {
                                                                        try {
                                                                            val seriesRootId = if (d.itemType.equals("Season", true)) {
                                                                                d.seriesId ?: d.parentId ?: d.itemId
                                                                            } else {
                                                                                d.itemId
                                                                            }
                                                                            val newEps = repository.fetchMediaServerSeasonEpisodes(
                                                                                seriesId = seriesRootId,
                                                                                server = activeServerName,
                                                                                seasonId = sea.itemId,
                                                                                seasonNumber = sNum,
                                                                            )
                                                                            seasonEpisodesCache[seasonCacheKey] = newEps
                                                                            if (requestSeq != seasonLoadRequestSeq) return@launch
                                                                            episodes = newEps
                                                                            val smartIdx = MoviePilotRepository.smartNextPlayableEpisodeIndex(newEps) ?: 0
                                                                            val firstEp = newEps.getOrNull(smartIdx)
                                                                            selectedEpisodeId = firstEp?.itemId
                                                                            isLoadingEpisodes = false
                                                                            if (d.mediaSources.isEmpty()) {
                                                                                prePlayState = prePlayState.withPreviewedEpisodeId(firstEp?.itemId)
                                                                                ensureEpisodeSourcesLoaded(
                                                                                    epItemId = firstEp?.itemId,
                                                                                    srv = activeServerName,
                                                                                    activate = false,
                                                                                )
                                                                            }
                                                                        } finally {
                                                                            if (requestSeq == seasonLoadRequestSeq) isLoadingEpisodes = false
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        },
                                                    verticalArrangement = Arrangement.spacedBy(5.dp),
                                                ) {
                                                    Box(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .aspectRatio(2f / 3f)
                                                            .clip(RoundedCornerShape(10.dp))
                                                            .background(colors.surfaceContainerHigh)
                                                            .border(
                                                                width = if (isPicked) 1.2.dp else 0.6.dp,
                                                                color = if (isPicked) colors.accent else Color.White.copy(alpha = 0.12f),
                                                                shape = RoundedCornerShape(10.dp),
                                                            ),
                                                    ) {
                                                        if (!seasonPoster.isNullOrBlank()) {
                                                            AsyncImage(
                                                                model = seasonPoster,
                                                                contentDescription = sea.title,
                                                                contentScale = ContentScale.Crop,
                                                                modifier = Modifier.fillMaxSize(),
                                                            )
                                                        }
                                                    }
                                                    Text(
                                                        text = sea.title.ifBlank { "第 $sNum 季" },
                                                        color = if (isPicked) colors.accent else colors.textPrimary,
                                                        fontSize = 11.sp,
                                                        fontWeight = if (isPicked) FontWeight.SemiBold else FontWeight.Normal,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                }
                                            }
                                        }
                                    }
                                    val sectionTitle = when {
                                        isMusicAlbum -> "曲目列表"
                                        d.itemType.equals("Episode", ignoreCase = true) -> "本季更多剧集"
                                        else -> "剧集列表"
                                    }
                                    val sectionSub = if (!isLoadingEpisodes && episodes.isNotEmpty()) {
                                        "共 ${episodes.size} ${if (isMusicAlbum) "首" else "集"}"
                                    } else {
                                        null
                                    }
                                    // 当前季信息，供「全部剧集」独立页顶部展示
                                    val seasonNow = seasons.firstOrNull {
                                        if (selectedSeasonId != null) it.itemId == selectedSeasonId else it.seasonNumber == currentSeasonNum
                                    }
                                    val targetRatings = multiRatings.ifEmpty {
                                        repository.seedRatingsForCard(toCardSeed(d), d.criticRating, d.ratings)
                                    }.map { it.source to it.label }
                                    Row(
                                        modifier = Modifier.fillMaxWidth().padding(horizontal = margin),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(
                                                text = sectionTitle,
                                                color = colors.textPrimary,
                                                fontSize = 18.sp,
                                                fontWeight = FontWeight.Bold,
                                            )
                                            sectionSub?.let {
                                                Text(text = it, color = colors.textMuted, fontSize = 12.sp)
                                            }
                                        }
                                        if (onOpenSeasonEpisodes != null && !isMusicAlbum && !isMusicDetail && episodes.isNotEmpty()) {
                                            Text(
                                                text = "点击查看更多 ›",
                                                color = colors.accent,
                                                fontSize = 12.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(8.dp))
                                                    .clickable {
                                                        onOpenSeasonEpisodes(
                                                            SeasonEpisodesTarget(
                                                                seriesItemId = d.itemId,
                                                                server = activeServerName,
                                                                seasonNumber = currentSeasonNum,
                                                                seasonId = selectedSeasonId,
                                                                title = seasonNow?.title?.takeIf { it.isNotBlank() }
                                                                    ?: "第 $currentSeasonNum 季",
                                                                poster = seasonNow?.poster ?: d.poster ?: fallbackPoster,
                                                                backdrop = seasonNow?.backdrop ?: d.backdrop ?: seasonNow?.poster ?: d.poster,
                                                                overview = seasonNow?.overview?.takeIf { it.isNotBlank() }
                                                                    ?: d.overview.orEmpty(),
                                                                logoUrl = d.logoUrl,
                                                                ratings = targetRatings,
                                                            ),
                                                        )
                                                    }
                                                    .padding(horizontal = 6.dp, vertical = 5.dp),
                                            )
                                        }
                                    }

                                    if (isLoadingEpisodes && isMusicAlbum) {
                                        CinematicPanel(
                                            padding = 0.dp,
                                            showsShadow = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        ) {
                                            Column {
                                                repeat(4) { idx ->
                                                    Row(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .padding(horizontal = 16.dp, vertical = 14.dp),
                                                        verticalAlignment = Alignment.CenterVertically,
                                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                                    ) {
                                                        NativeSkeletonBlock(
                                                            cornerRadius = 4.dp,
                                                            modifier = Modifier.size(width = 20.dp, height = 14.dp),
                                                        )
                                                        NativeSkeletonBlock(
                                                            cornerRadius = 6.dp,
                                                            modifier = Modifier.weight(1f).height(15.dp),
                                                        )
                                                        NativeSkeletonBlock(
                                                            cornerRadius = 10.dp,
                                                            modifier = Modifier.size(22.dp),
                                                        )
                                                    }
                                                    if (idx < 3) {
                                                        HorizontalDivider(
                                                            color = colors.divider,
                                                            modifier = Modifier.padding(start = 48.dp, end = 16.dp),
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    } else if (isLoadingEpisodes) {
                                        NativeEpisodeShelfSkeleton(
                                            cardWidth = 228.dp,
                                            cardHeight = 128.dp,
                                            count = 4,
                                            contentPadding = PaddingValues(horizontal = margin),
                                        )
                                    } else if (isMusicAlbum && episodes.isNotEmpty()) {
                                        val albumArtist = d.resolvedArtist
                                        CinematicPanel(
                                            padding = 0.dp,
                                            showsShadow = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        ) {
                                            Column {
                                                episodes.forEachIndexed { idx, track ->
                                                    val trackNum = track.effectiveTrackNumber ?: (idx + 1)
                                                    val trackArtist = track.resolvedArtist
                                                        .takeIf { it.isNotBlank() && !it.equals(albumArtist, ignoreCase = true) }
                                                    val trackDur = MoviePilotRepository.formatTrackDurationMs(track.durationMs)
                                                    Row(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .clickable {
                                                                selectedEpisodeId = track.itemId
                                                                val queue = buildSeasonOrAlbumQueue(d)
                                                                startStreamPlayback(
                                                                    targetItemId = track.itemId,
                                                                    titleFallback = track.title.ifBlank { "曲目 $trackNum" },
                                                                    subtitleFallback = track.resolvedArtist.ifBlank { albumArtist.ifBlank { d.title } },
                                                                    artwork = track.thumb ?: track.poster ?: d.poster ?: fallbackPoster,
                                                                    queue = queue,
                                                                    queueIndex = idx,
                                                                )
                                                            }
                                                            .padding(horizontal = 16.dp, vertical = 13.dp),
                                                        verticalAlignment = Alignment.CenterVertically,
                                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                                    ) {
                                                        Text(
                                                            text = trackNum.toString(),
                                                            color = if (selectedEpisodeId == track.itemId) colors.accent else colors.textMuted,
                                                            fontSize = 13.sp,
                                                            fontWeight = FontWeight.SemiBold,
                                                            textAlign = TextAlign.Center,
                                                            modifier = Modifier.width(24.dp),
                                                        )
                                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                            Text(
                                                                text = track.title.ifBlank { "曲目 $trackNum" },
                                                                color = colors.textPrimary,
                                                                fontSize = 15.sp,
                                                                fontWeight = FontWeight.SemiBold,
                                                                maxLines = 1,
                                                                overflow = TextOverflow.Ellipsis,
                                                            )
                                                            if (trackArtist != null) {
                                                                Text(
                                                                    text = trackArtist,
                                                                    color = colors.textMuted,
                                                                    fontSize = 12.sp,
                                                                    maxLines = 1,
                                                                    overflow = TextOverflow.Ellipsis,
                                                                )
                                                            }
                                                        }
                                                        if (trackDur != null) {
                                                            Text(
                                                                text = trackDur,
                                                                color = colors.textMuted,
                                                                fontSize = 12.sp,
                                                            )
                                                        }
                                                        Icon(
                                                            Icons.Rounded.PlayCircle,
                                                            contentDescription = "播放 ${track.title}",
                                                            tint = colors.accent,
                                                            modifier = Modifier.size(24.dp),
                                                        )
                                                    }
                                                    if (idx < episodes.lastIndex) {
                                                        HorizontalDivider(
                                                            color = colors.divider,
                                                            modifier = Modifier.padding(start = 52.dp, end = 16.dp),
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    } else if (episodes.isNotEmpty()) {
                                        LazyRow(
                                            state = episodesRowState,
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            itemsIndexed(episodes, key = { idx, ep -> "ep_${ep.itemId}_$idx" }) { idx, ep ->
                                                val epNum = ep.episodeNumber ?: (idx + 1)
                                                val stillImage = ep.thumb ?: ep.backdrop ?: d.backdrop ?: ep.poster ?: d.poster
                                                val isSelectedEp = ep.itemId == selectedEpisodeId

                                                Column(
                                                    modifier = Modifier
                                                        .width(228.dp)
                                                        .clickable {
                                                            val reqSeq = ++episodePlayRequestSeq
                                                            val wasActivePreview = prePlayState.activeOwnerItemId == ep.itemId
                                                            val shouldActivate = d.mediaSources.isEmpty()
                                                            selectedEpisodeId = ep.itemId
                                                            if (shouldActivate) {
                                                                prePlayState = prePlayState.withPreviewedEpisodeId(ep.itemId)
                                                            }
                                                            val queue = buildSeasonOrAlbumQueue(d)
                                                            val epTitle = "${d.seriesName.ifBlank { d.title }} E%02d · ${ep.title}".format(epNum)
                                                            scope.launch {
                                                                val sources = ensureEpisodeSourcesLoaded(
                                                                    epItemId = ep.itemId,
                                                                    srv = ep.server.ifBlank { activeServerName },
                                                                    activate = shouldActivate,
                                                                )
                                                                if (reqSeq != episodePlayRequestSeq) return@launch
                                                                if (prePlayState.shouldPromptVersionPicker(ep.itemId, wasActivePreview) && sources.size > 1) {
                                                                    pendingEpisodePlayback = PendingEpisodePlayback(
                                                                        targetItemId = ep.itemId,
                                                                        titleFallback = epTitle,
                                                                        subtitleFallback = activeServerName,
                                                                        artwork = stillImage,
                                                                        queue = queue,
                                                                        queueIndex = idx,
                                                                        sources = sources,
                                                                    )
                                                                    showVersionPickerSheet = true
                                                                    return@launch
                                                                }
                                                                val resolved = prePlayState.resolvePlayback(
                                                                    targetItemId = ep.itemId,
                                                                    preferChineseSub = playbackPrefs.preferChineseSub,
                                                                )
                                                                startStreamPlayback(
                                                                    targetItemId = ep.itemId,
                                                                    titleFallback = epTitle,
                                                                    subtitleFallback = activeServerName,
                                                                    artwork = stillImage,
                                                                    sourceId = resolved?.mediaSourceId,
                                                                    queue = queue,
                                                                    queueIndex = idx,
                                                                    prePlayOverride = resolved,
                                                                )
                                                            }
                                                        },
                                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                                ) {
                                                    Box(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .aspectRatio(16f / 9f)
                                                            .clip(RoundedCornerShape(14.dp))
                                                            .background(colors.surfaceContainerHigh)
                                                            .border(
                                                                width = if (isSelectedEp) 1.2.dp else 0.6.dp,
                                                                color = when {
                                                                    isSelectedEp -> colors.accent
                                                                    colors.isDark -> Color.White.copy(alpha = 0.14f)
                                                                    else -> colors.chipBorder
                                                                },
                                                                shape = RoundedCornerShape(14.dp),
                                                            ),
                                                    ) {
                                                        if (!stillImage.isNullOrBlank()) {
                                                            AsyncImage(
                                                                model = stillImage,
                                                                contentDescription = ep.title,
                                                                contentScale = ContentScale.Crop,
                                                                modifier = Modifier.fillMaxSize(),
                                                            )
                                                        }
                                                        if (ep.played) {
                                                            Box(
                                                                modifier = Modifier
                                                                    .align(Alignment.TopEnd)
                                                                    .padding(8.dp)
                                                                    .size(20.dp)
                                                                    .clip(CircleShape)
                                                                    .background(Color(0xFF1F9D55)),
                                                                contentAlignment = Alignment.Center,
                                                            ) {
                                                                Icon(
                                                                    Icons.Rounded.Check,
                                                                    contentDescription = "已看完",
                                                                    tint = Color.White,
                                                                    modifier = Modifier.size(13.dp),
                                                                )
                                                            }
                                                        }
                                                        // 集号角标
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.TopStart)
                                                                .padding(8.dp)
                                                                .clip(CircleShape)
                                                                .background(Color.Black.copy(alpha = 0.64f))
                                                                .padding(horizontal = 8.dp, vertical = 2.5.dp),
                                                        ) {
                                                            Text(
                                                                text = "E%02d".format(epNum),
                                                                color = Color.White,
                                                                fontSize = 11.sp,
                                                                fontWeight = FontWeight.Bold,
                                                            )
                                                        }
                                                        Box(Modifier.align(Alignment.BottomEnd).padding(8.dp).size(30.dp)
                                                            .clip(CircleShape).background(Color.Black.copy(alpha = 0.5f)), contentAlignment = Alignment.Center) {
                                                            Icon(Icons.Rounded.PlayArrow, contentDescription = "播放", tint = Color.White, modifier = Modifier.size(18.dp))
                                                        }
                                                        // 时长胶囊
                                                        formatDurationMinutes(ep.durationMs)?.let { epDur ->
                                                            Box(
                                                                modifier = Modifier
                                                                    .align(Alignment.BottomStart)
                                                                    .padding(start = 8.dp, end = 8.dp, bottom = if (ep.playedPercentage > 0.0) 11.dp else 8.dp)
                                                                    .clip(RoundedCornerShape(6.dp))
                                                                    .background(Color.Black.copy(alpha = 0.66f))
                                                                    .padding(horizontal = 6.dp, vertical = 2.dp),
                                                            ) {
                                                                Text(epDur, color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Medium)
                                                            }
                                                        }
                                                        // 底部观看进度条
                                                        if (ep.playedPercentage > 0.0) {
                                                            Box(
                                                                modifier = Modifier
                                                                    .align(Alignment.BottomCenter)
                                                                    .fillMaxWidth()
                                                                    .height(3.5.dp)
                                                                    .background(Color.White.copy(alpha = 0.25f)),
                                                            ) {
                                                                Box(
                                                                    modifier = Modifier
                                                                        .fillMaxWidth((ep.playedPercentage / 100.0).toFloat().coerceIn(0.05f, 1f))
                                                                        .height(3.5.dp)
                                                                        .background(colors.accent),
                                                                )
                                                            }
                                                        }
                                                    }

                                                    Row(
                                                        modifier = Modifier.fillMaxWidth(),
                                                        verticalAlignment = Alignment.CenterVertically,
                                                    ) {
                                                        Text(
                                                            text = "$epNum.${ep.title.ifBlank { "第 $epNum 集" }}",
                                                            color = colors.textPrimary,
                                                            fontSize = 14.sp,
                                                            fontWeight = FontWeight.Bold,
                                                            maxLines = 1,
                                                            overflow = TextOverflow.Ellipsis,
                                                            modifier = Modifier.weight(1f),
                                                        )
                                                        formatEpisodeDurationShort(ep.durationMs)?.let {
                                                            Text(it, color = colors.textMuted, fontSize = 11.sp)
                                                        }
                                                    }
                                                    if (ep.overview.isNotBlank()) {
                                                        Text(
                                                            text = ep.overview,
                                                            color = colors.textMuted,
                                                            fontSize = 12.sp,
                                                            lineHeight = 16.sp,
                                                            maxLines = 2,
                                                            overflow = TextOverflow.Ellipsis,
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 5. 演职员横栏
                        if (d.people.isNotEmpty()) {
                            item(key = "ms_people") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    NativeSectionHeader(title = "演职员", modifier = Modifier.padding(horizontal = margin))
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = margin),
                                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                                    ) {
                                        items(d.people.take(20), key = { "${it.id}_${it.name}_${it.role}" }) { p ->
                                            Column(
                                                horizontalAlignment = Alignment.CenterHorizontally,
                                                modifier = Modifier
                                                    .width(80.dp)
                                                    .clickable {
                                                        if (p.id.toIntOrNull() != null) {
                                                            onOpenPerson(
                                                                MediaPersonDto(
                                                                    id = p.id,
                                                                    name = p.name,
                                                                    character = p.role,
                                                                    department = p.type,
                                                                    profilePath = p.image,
                                                                    source = "themoviedb",
                                                                ),
                                                            )
                                                        } else {
                                                            scope.launch {
                                                                val matched = repository.searchMedia(p.name, "person", 1).firstOrNull()
                                                                if (matched != null) {
                                                                    onOpenPerson(
                                                                        MediaPersonDto(
                                                                            id = matched.mediaId ?: matched.tmdbId?.toString().orEmpty(),
                                                                            name = matched.title.ifBlank { p.name },
                                                                            character = p.role,
                                                                            profilePath = matched.posterPath ?: p.image,
                                                                            source = matched.source,
                                                                        ),
                                                                    )
                                                                }
                                                            }
                                                        }
                                                    },
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .size(70.dp)
                                                        .clip(CircleShape)
                                                        .background(colors.chipFill)
                                                        .border(0.8.dp, if (colors.isDark) Color.White.copy(alpha = 0.16f) else colors.chipBorder, CircleShape),
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    Icon(Icons.Rounded.Person, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(28.dp))
                                                    if (!p.image.isNullOrBlank()) {
                                                        AsyncImage(
                                                            model = p.image,
                                                            contentDescription = p.name,
                                                            contentScale = ContentScale.Crop,
                                                            modifier = Modifier.fillMaxSize(),
                                                        )
                                                    }
                                                }
                                                Spacer(Modifier.height(6.dp))
                                                Text(p.name, color = colors.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                if (p.role.isNotBlank()) {
                                                    Text(p.role, color = colors.textMuted, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 6. 类似作品（1:1 对齐图2：2:3 竖版圆角海报 + 右下角深色半透明评分角标 + 1 行粗体标题 + 1 行年份）
                        if (isLoadingSimilar && similarItems.isEmpty()) {
                            item(key = "ms_similar_loading") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    NativeSectionHeader(title = "类似作品", modifier = Modifier.padding(horizontal = margin))
                                    NativePosterShelfSkeleton(
                                        posterWidth = 118.dp,
                                        count = 6,
                                        contentPadding = PaddingValues(horizontal = margin),
                                    )
                                }
                            }
                        } else if (similarItems.isNotEmpty()) {
                            item(key = "ms_similar") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    NativeSectionHeader(title = "类似作品", modifier = Modifier.padding(horizontal = margin))
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = margin),
                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    ) {
                                        items(similarItems, key = { "sim_${it.resolvedId}_${it.title}" }) { sim ->
                                            val (simZoomTrackModifier, captureSimZoomSource) = rememberMediaZoomSourceTracker(cornerRadius = 13.dp)
                                            Column(
                                                modifier = Modifier
                                                    .width(118.dp)
                                                    .clickable {
                                                        captureSimZoomSource()
                                                        if (!sim.serverItemId.isNullOrBlank() && !sim.serverName.isNullOrBlank()) {
                                                            onOpenServerDetail(sim.serverItemId!!, sim.serverName!!, sim.title, sim.posterPath)
                                                        } else {
                                                            onOpenMedia(sim)
                                                        }
                                                    },
                                                verticalArrangement = Arrangement.spacedBy(5.dp),
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .aspectRatio(2f / 3f)
                                                        .then(simZoomTrackModifier)
                                                        .clip(RoundedCornerShape(13.dp))
                                                        .background(colors.surfaceContainerHigh)
                                                        .border(0.6.dp, if (colors.isDark) Color.White.copy(alpha = 0.14f) else colors.chipBorder, RoundedCornerShape(13.dp)),
                                                ) {
                                                    if (!sim.posterPath.isNullOrBlank()) {
                                                        AsyncImage(
                                                            model = sim.posterPath,
                                                            contentDescription = sim.title,
                                                            contentScale = ContentScale.Crop,
                                                            modifier = Modifier.fillMaxSize(),
                                                        )
                                                    }
                                                    if (sim.voteAverage > 0.0) {
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.BottomEnd)
                                                                .padding(6.dp)
                                                                .clip(RoundedCornerShape(6.dp))
                                                                .background(Color.Black.copy(alpha = 0.72f))
                                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                                        ) {
                                                            Text(
                                                                text = String.format(Locale.US, "%.1f", sim.voteAverage),
                                                                color = Color.White,
                                                                fontSize = 12.sp,
                                                                fontWeight = FontWeight.Bold,
                                                            )
                                                        }
                                                    }
                                                }
                                                Text(
                                                    text = sim.title,
                                                    color = colors.textPrimary,
                                                    fontSize = 13.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                                if (sim.year.isNotBlank()) {
                                                    Text(
                                                        text = sim.year,
                                                        color = colors.textMuted,
                                                        fontSize = 12.sp,
                                                        maxLines = 1,
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 7. 链接（1:1 对齐图2：带前缀链接图标的深色描边胶囊：豆瓣 / IMDb / TheMovieDb / Trakt 等）
                        if (externalLinks.isNotEmpty()) {
                            item(key = "ms_links") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    NativeSectionHeader(title = "链接", modifier = Modifier.padding(horizontal = margin))
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = margin),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        items(externalLinks, key = { it.title + it.url }) { linkItem ->
                                            Row(
                                                modifier = Modifier
                                                    .clip(CircleShape)
                                                    .background(
                                                        if (colors.isDark) Color.White.copy(alpha = 0.05f) else colors.surfaceContainerLow,
                                                    )
                                                    .border(
                                                        width = 0.85.dp,
                                                        color = if (colors.isDark) Color.White.copy(alpha = 0.16f) else colors.chipBorder,
                                                        shape = CircleShape,
                                                    )
                                                    .clickable {
                                                        runCatching {
                                                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(linkItem.url)))
                                                        }
                                                    }
                                                    .padding(horizontal = 15.dp, vertical = 8.5.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(7.dp),
                                            ) {
                                                Icon(
                                                    Icons.Rounded.Link,
                                                    contentDescription = null,
                                                    tint = colors.textSecondary,
                                                    modifier = Modifier.size(16.dp),
                                                )
                                                Text(
                                                    text = linkItem.title,
                                                    color = colors.textPrimary,
                                                    fontSize = 14.sp,
                                                    fontWeight = FontWeight.Medium,
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 8. 媒体信息（1:1 对齐图2：顶对齐横向滚动深色描边规格卡：视频 / 音频 / 字幕）
                        val activeStreams = selectedSource?.streams.orEmpty()
                        if (activeStreams.isNotEmpty()) {
                            item(key = "ms_media_info") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    NativeSectionHeader(title = "媒体信息", modifier = Modifier.padding(horizontal = margin))
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = margin),
                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        verticalAlignment = Alignment.Top,
                                    ) {
                                        itemsIndexed(activeStreams, key = { idx, tr -> "tr_${selectedSource?.id}_${tr.type}_${tr.index ?: idx}" }) { _, track ->
                                            val videoCount = activeStreams.count { it.type.equals("video", true) }
                                            MediaStreamInfoCard(
                                                track = track,
                                                sourceBitrate = if (videoCount == 1) selectedSource?.bitrate else null,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                }
                }
            }
        }

        // 顶部状态栏渐进柔化保护 + 返回圆钮 + 右上角「…」圆形更多菜单
        val topBarKnownSubscribeId = if (isTv) {
            val targetSeason = if (currentSeasonNum in effectiveSubscribedSeasons) {
                currentSeasonNum
            } else {
                effectiveSubscribedSeasons.minOrNull()
            }
            targetSeason?.let { seasonSubscribeIds[it] ?: libraryStatus.seasonSubscribeIds[it] }
        } else {
            movieSubscribeId ?: libraryStatus.subscribeId
        }
        MediaServerDetailTopBar(
            easedProvider = easedProvider,
            isCompactLandscape = isCompactLandscape,
            onBack = onBack,
            showMoreMenu = showTopMoreMenu,
            onShowMoreMenuChange = { showTopMoreMenu = it },
            detail = d,
            fallbackPoster = fallbackPoster,
            activeServerName = activeServerName,
            episodes = episodes,
            selectedEpisodeId = selectedEpisodeId,
            isMusicAlbum = isMusicAlbum,
            isMusicDetail = isMusicDetail,
            isSubscribed = isCurrentSubscribed,
            knownSubscribeId = topBarKnownSubscribeId,
            updatingPlayedItemId = updatingPlayedItemId,
            onUpdatePlayed = { id, played -> updatePlayed(id, played) },
            onOpenSubscribeFiles = { subId -> activeSubscribeFilesId = subId },
            onShowFeedback = { msg, isErr ->
                feedbackIsError = isErr
                feedback = msg
            },
            resolvePrePlay = { targetId -> prePlayState.resolvePlayback(targetId, playbackPrefs.preferChineseSub) },
            onPlayExternal = { targetItemId, titleFallback, subtitleFallback, artwork, sourceId, prePlayOverride ->
                startStreamPlayback(
                    targetItemId = targetItemId,
                    titleFallback = titleFallback,
                    subtitleFallback = subtitleFallback,
                    artwork = artwork,
                    sourceId = sourceId,
                    launchInExternalPlayer = true,
                    prePlayOverride = prePlayOverride,
                )
            },
            onOpenMetadataPage = { current ->
                onOpenMedia(toCardSeed(current).copy(serverItemId = null, serverName = null))
            },
        )
    }

    // 取消订阅或查看关联订阅文件详情弹窗
    subscriptionState.draft?.let { draft ->
        SubscribeEditorSheet(
            item = draft,
            repository = repository,
            onDismiss = { if (!isMutatingSubscribe) subscriptionState.draft = null },
            isSaving = isMutatingSubscribe,
            onSave = { edited -> scope.launch { handleSubscribeCurrent(edited) } },
        )
    }

    if (blurayDialogOpen) {
        MediaServerBlurayDialog(
            isIso = blurayPresence?.isIso == true,
            embyPath = blurayPresence?.path,
            bdjUnknown = blurayBdjUnknown,
            onDismiss = { blurayDialogOpen = false },
            onEnterMenu = { embyPath ->
                if (embyPath.isNullOrBlank()) {
                    feedbackIsError = true
                    feedback = "无法读取蓝光目录，已切换直接播放正片"
                    playMovieDirect()
                } else {
                    scope.launch {
                        val opened = onOpenBlurayMenu(
                            d?.title?.ifBlank { fallbackTitle } ?: fallbackTitle,
                            d?.poster ?: fallbackPoster,
                            embyPath,
                            blurayManifest?.resumePositionMs ?: 0L,
                            blurayManifest?.chapters.orEmpty(),
                            blurayManifest?.playSessionId,
                            blurayManifest?.mediaSourceId,
                        )
                        if (!opened) {
                            feedbackIsError = true
                            feedback = "无法访问蓝光目录，已切换直接播放正片"
                            playMovieDirect()
                        }
                    }
                }
            },
            onPlayDirect = { playMovieDirect() },
        )
    }

    if (showUnsubscribeDialog && d != null) {
        val targetSeason = if (isTv) {
            if (currentSeasonNum in effectiveSubscribedSeasons) currentSeasonNum else effectiveSubscribedSeasons.minOrNull()
        } else {
            null
        }
        val knownSubId = if (isTv && targetSeason != null) {
            seasonSubscribeIds[targetSeason] ?: libraryStatus.seasonSubscribeIds[targetSeason]
        } else {
            movieSubscribeId ?: libraryStatus.subscribeId
        }
        MediaServerUnsubscribeDialog(
            title = if (isTv && targetSeason != null) "第 $targetSeason 季已订阅" else "《${d.seriesName.ifBlank { d.title }}》已订阅",
            knownSubscribeId = knownSubId,
            onDismiss = { showUnsubscribeDialog = false },
            onViewFiles = { subId -> activeSubscribeFilesId = subId },
            onConfirm = {
                scope.launch {
                    isMutatingSubscribe = true
                    val (ok, msg) = repository.unsubscribeMediaWithMessage(toCardSeed(d), season = if (isTv) targetSeason else null)
                    isMutatingSubscribe = false
                    if (ok) {
                        if (isTv && targetSeason != null) {
                            userSeasonOverrides[targetSeason] = false
                            subscribedSeasons = subscribedSeasons - targetSeason
                            seasonSubscribeIds.remove(targetSeason)
                            feedback = "已取消第 $targetSeason 季订阅"
                        } else {
                            userMovieOverride = false
                            subscribedMovie = false
                            movieSubscribeId = null
                            feedback = "已取消订阅"
                        }
                        feedbackIsError = false
                    } else {
                        feedbackIsError = true
                        feedback = msg
                    }
                }
            },
        )
    }

    if (activeSubscribeFilesId != null && d != null) {
        val subId = activeSubscribeFilesId!!
        SubscribeFilesSheet(
            subscribeId = subId,
            seedSubscribe = SubscribeItemDto(
                id = subId,
                name = d.seriesName.ifBlank { d.title },
                year = d.year,
                type = if (isTv) "电视剧" else "电影",
                season = if (isTv) currentSeasonNum else null,
                poster = d.poster ?: fallbackPoster,
                backdrop = d.backdrop,
                vote = d.rating,
            ),
            repository = repository,
            onDismiss = { activeSubscribeFilesId = null },
            onPlayMedia = onPlayMedia,
            onOpenServerItem = { targetId, targetSrv, title ->
                activeSubscribeFilesId = null
                if (targetId != itemId || targetSrv != activeServerName) {
                    onOpenServerDetail(targetId, targetSrv, title, d.poster)
                }
            },
        )
    }

    // 播前版本选择弹窗（支持播前卡切换与多版本分集点播直选）
    val pickerSources = pendingEpisodePlayback?.sources ?: effectiveSources
    val pickerTargetItemId = pendingEpisodePlayback?.targetItemId ?: prePlayState.activeOwnerItemId
    val pickerSelectedSourceId = pickerTargetItemId?.let { prePlayState.selectionsByItemId[it]?.mediaSourceId }
        ?: pickerSources.firstOrNull { !it.manualPlaybackOnly }?.id
    if (showVersionPickerSheet && pickerSources.size > 1) {
        MediaServerVersionPickerSheet(
            sources = pickerSources,
            selectedSourceId = pickerSelectedSourceId,
            onDismiss = {
                showVersionPickerSheet = false
                pendingEpisodePlayback = null
            },
            onPick = { src ->
                val pending = pendingEpisodePlayback
                val updated = prePlayState.selectingSource(
                    sourceId = src.id,
                    targetItemId = pending?.targetItemId,
                    preferChineseSub = playbackPrefs.preferChineseSub,
                )
                prePlayState = updated
                pendingEpisodePlayback = null
                showVersionPickerSheet = false
                if (pending != null) {
                    val resolved = updated.resolvePlayback(
                        targetItemId = pending.targetItemId,
                        preferChineseSub = playbackPrefs.preferChineseSub,
                    )
                    startStreamPlayback(
                        targetItemId = pending.targetItemId,
                        titleFallback = pending.titleFallback,
                        subtitleFallback = pending.subtitleFallback,
                        artwork = pending.artwork,
                        sourceId = resolved?.mediaSourceId,
                        queue = pending.queue,
                        queueIndex = pending.queueIndex,
                        prePlayOverride = resolved,
                    )
                }
            },
        )
    }

    // 播前音轨预选弹窗
    if (showPrePlayAudioSheet && audioStreams.isNotEmpty()) {
        MediaServerPrePlayAudioSheet(
            streams = audioStreams,
            selectedOrdinal = selectedPrePlayAudioOrdinal,
            onDismiss = { showPrePlayAudioSheet = false },
            onPick = { idx ->
                prePlayState = prePlayState.selectingAudio(
                    audioOrdinal = idx,
                    preferChineseSub = playbackPrefs.preferChineseSub,
                )
                showPrePlayAudioSheet = false
            },
        )
    }

    // 播前字幕预选弹窗
    if (showPrePlaySubtitleSheet && subtitleStreams.isNotEmpty()) {
        MediaServerPrePlaySubtitleSheet(
            streams = subtitleStreams,
            selectedIndex = selectedPrePlaySubtitleIdx,
            onDismiss = { showPrePlaySubtitleSheet = false },
            onPick = { idx ->
                prePlayState = prePlayState.selectingSubtitle(
                    subtitleIndex = idx,
                    preferChineseSub = playbackPrefs.preferChineseSub,
                )
                showPrePlaySubtitleSheet = false
            },
        )
    }
}

/** 详情页顶栏：状态栏柔化、左上角返回圆钮与右上角对称「···」玻璃圆钮及溢出菜单。 */
@Composable
private fun BoxScope.MediaServerDetailTopBar(
    easedProvider: () -> Float,
    isCompactLandscape: Boolean,
    onBack: () -> Unit,
    showMoreMenu: Boolean,
    onShowMoreMenuChange: (Boolean) -> Unit,
    detail: MediaServerItemDetailDto?,
    fallbackPoster: String?,
    activeServerName: String,
    episodes: List<MediaServerBrowseItemDto>,
    selectedEpisodeId: String?,
    isMusicAlbum: Boolean,
    isMusicDetail: Boolean,
    isSubscribed: Boolean,
    knownSubscribeId: Int?,
    updatingPlayedItemId: String?,
    onUpdatePlayed: (String, Boolean) -> Unit,
    onOpenSubscribeFiles: (Int) -> Unit,
    onShowFeedback: (String, Boolean) -> Unit,
    resolvePrePlay: (String) -> ResolvedPrePlayPlayback?,
    onPlayExternal: (
        targetItemId: String,
        titleFallback: String,
        subtitleFallback: String,
        artwork: String?,
        sourceId: String?,
        prePlayOverride: ResolvedPrePlayPlayback?,
    ) -> Unit,
    onOpenMetadataPage: (MediaServerItemDetailDto) -> Unit,
) {
    val context = LocalContext.current
    val d = detail
    val targetEp = remember(episodes, selectedEpisodeId, d?.itemType) {
        if (d != null && !d.itemType.equals("Episode", ignoreCase = true)) {
            episodes.firstOrNull { it.itemId == selectedEpisodeId }
        } else {
            null
        }
    }
    val playTargetId = targetEp?.itemId ?: d?.itemId.orEmpty()
    val nativeClientScheme = remember(d?.serverType, activeServerName, playTargetId, d?.playUrl) {
        if (d != null && playTargetId.isNotBlank()) {
            ExternalPlayerLauncher.buildMediaServerDeepLink(d.serverType, activeServerName, playTargetId, d.playUrl)
        } else {
            null
        }
    }
    val canTogglePlayed = d != null && !isMusicDetail &&
        !d.itemType.equals("BoxSet", ignoreCase = true) &&
        !d.itemType.equals("CollectionFolder", ignoreCase = true) &&
        !d.itemType.equals("Folder", ignoreCase = true)

    // 顶部状态栏渐进柔化保护
    NativeTopStatusBarProgressiveBlur(
        visibilityProgressProvider = easedProvider,
        extraHeight = 56.dp,
        modifier = Modifier.align(Alignment.TopCenter),
    )

    // 左上角悬浮返回圆钮
    CinematicCircleButton(
        icon = Icons.AutoMirrored.Rounded.ArrowBack,
        contentDescription = "返回",
        onClick = onBack,
        size = if (isCompactLandscape) 40.dp else 44.dp,
        modifier = Modifier
            .align(Alignment.TopStart)
            .windowInsetsPadding(
                WindowInsets.statusBars
                    .union(WindowInsets.displayCutout)
                    .only(WindowInsetsSides.Top + WindowInsetsSides.Start),
            )
            .padding(start = 16.dp, top = if (isCompactLandscape) 6.dp else 8.dp),
    )

    // 右上角与返回钮对称的「···」悬浮玻璃圆钮，收拢外部播放器、客户端、元数据与订阅文件入口
    Box(
        modifier = Modifier
            .align(Alignment.TopEnd)
            .windowInsetsPadding(
                WindowInsets.statusBars
                    .union(WindowInsets.displayCutout)
                    .only(WindowInsetsSides.Top + WindowInsetsSides.End),
            )
            .padding(end = 16.dp, top = if (isCompactLandscape) 6.dp else 8.dp),
    ) {
        CinematicCircleButton(
            icon = Icons.Rounded.MoreHoriz,
            contentDescription = "更多操作",
            onClick = { onShowMoreMenuChange(true) },
            size = if (isCompactLandscape) 40.dp else 44.dp,
        )
        DropdownMenu(expanded = showMoreMenu, onDismissRequest = { onShowMoreMenuChange(false) }) {
            if (d != null) {
                DropdownMenuItem(
                    text = { Text("外部播放器") },
                    leadingIcon = { Icon(Icons.AutoMirrored.Rounded.OpenInNew, contentDescription = null) },
                    onClick = {
                        onShowMoreMenuChange(false)
                        val resolved = if (isMusicAlbum) null else resolvePrePlay(playTargetId)
                        onPlayExternal(
                            playTargetId,
                            targetEp?.title?.ifBlank { d.title } ?: d.title,
                            activeServerName,
                            d.poster ?: fallbackPoster,
                            resolved?.mediaSourceId,
                            resolved,
                        )
                    },
                )
                if (!nativeClientScheme.isNullOrBlank() || !d.playUrl.isNullOrBlank()) {
                    DropdownMenuItem(
                        text = { Text("在 ${activeServerName.ifBlank { "媒体客户端" }} 打开") },
                        leadingIcon = { Icon(Icons.Rounded.Link, contentDescription = null) },
                        onClick = {
                            onShowMoreMenuChange(false)
                            val ok = ExternalPlayerLauncher.launchMediaServerClientOrFallback(
                                context = context,
                                serverType = d.serverType,
                                serverName = activeServerName,
                                itemId = playTargetId,
                                playUrl = d.playUrl,
                            )
                            if (!ok) {
                                onShowFeedback("本机暂未安装对应媒体客户端且无网页播放地址", true)
                            }
                        },
                    )
                }
                if (canTogglePlayed) {
                    DropdownMenuItem(
                        text = { Text(if (d.played) "取消已播放" else "标记为已播放") },
                        leadingIcon = { Icon(Icons.Rounded.CheckCircle, contentDescription = null) },
                        enabled = updatingPlayedItemId == null,
                        onClick = {
                            onShowMoreMenuChange(false)
                            onUpdatePlayed(d.itemId, !d.played)
                        },
                    )
                }
                if (isSubscribed && knownSubscribeId != null && knownSubscribeId > 0) {
                    DropdownMenuItem(
                        text = { Text("订阅文件详情") },
                        leadingIcon = { Icon(Icons.Rounded.FolderOpen, contentDescription = null) },
                        onClick = {
                            onShowMoreMenuChange(false)
                            onOpenSubscribeFiles(knownSubscribeId)
                        },
                    )
                }
                if (!isMusicDetail) {
                    DropdownMenuItem(
                        text = { Text("查看刮削元数据详情") },
                        leadingIcon = { Icon(Icons.Rounded.Person, contentDescription = null) },
                        onClick = {
                            onShowMoreMenuChange(false)
                            onOpenMetadataPage(d)
                        },
                    )
                }
                if (!d.playUrl.isNullOrBlank()) {
                    DropdownMenuItem(
                        text = { Text("在浏览器打开播放页") },
                        leadingIcon = { Icon(Icons.AutoMirrored.Rounded.OpenInNew, contentDescription = null) },
                        onClick = {
                            onShowMoreMenuChange(false)
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(d.playUrl))) }
                        },
                    )
                }
            }
        }
    }
}

/** 详情页视差主图背景：绘制顺序、渐变与缩放插值均与原实现一致。 */
@Composable
private fun MediaServerDetailBackdrop(
    scrollUpPxProvider: () -> Float,
    easedProvider: () -> Float,
    heroHeight: Dp,
    heroHeightPx: Float,
    detail: MediaServerItemDetailDto?,
    fallbackTitle: String,
    fallbackPoster: String?,
    isPortraitPhone: Boolean,
    isMusicDetail: Boolean = false,
) {
    val colors = LocalMoviePilotColors.current
    val reduceMotion = rememberReduceMotionEnabled()
    val backdropHeight = heroHeight * 1.06f
    val fadeBase = MaterialTheme.colorScheme.background

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(backdropHeight)
            .graphicsLayer {
                val sPx = scrollUpPxProvider()
                translationY = if (reduceMotion) 0f else -sPx.coerceAtMost(heroHeightPx) * 0.08f
                alpha = (1f - easedProvider() * 0.96f).coerceIn(0f, 1f)
                compositingStrategy = CompositingStrategy.Offscreen
            }
            .drawWithContent {
                drawContent()
                val maskShiftY = -scrollUpPxProvider() * 0.85f
                val hPx = size.height.coerceAtLeast(1f)
                val shiftFraction = (maskShiftY / hPx).coerceIn(-0.95f, 0f)
                val p1 = (0.56f + shiftFraction).coerceIn(0f, 1f)
                val p2 = (0.72f + shiftFraction).coerceIn(p1, 1f)
                val p3 = (0.86f + shiftFraction).coerceIn(p2, 1f)
                val p4 = (1.00f + shiftFraction).coerceIn(p3, 1f)
                drawRect(
                    brush = Brush.verticalGradient(
                        0.0f to Color.Black,
                        p1 to Color.Black,
                        p2 to Color.Black.copy(alpha = 0.86f),
                        p3 to Color.Black.copy(alpha = 0.38f),
                        p4 to Color.Transparent,
                        1.0f to Color.Transparent,
                    ),
                    blendMode = BlendMode.DstIn,
                )
            },
    ) {
        val artCandidates = remember(detail?.poster, detail?.backdrop, detail?.thumb, fallbackPoster, isPortraitPhone) {
            if (isPortraitPhone) {
                listOfNotNull(detail?.poster, fallbackPoster, detail?.backdrop, detail?.thumb).filter { it.isNotBlank() }.distinct()
            } else {
                listOfNotNull(detail?.backdrop, detail?.thumb, detail?.poster, fallbackPoster).filter { it.isNotBlank() }.distinct()
            }
        }
        var artIdx by remember(artCandidates) { mutableIntStateOf(0) }
        val resolvedArt = artCandidates.getOrNull(artIdx)
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clipToBounds()
                .graphicsLayer {
                    val heroScale = MediaDetailHeroMotion.scrollUpScale(
                        scrollUpPx = scrollUpPxProvider(),
                        heroHeightPx = heroHeightPx,
                        reduceMotion = reduceMotion,
                    )
                    scaleX = heroScale
                    scaleY = heroScale
                    transformOrigin = TransformOrigin(0.5f, 0.38f)
                },
        ) {
            if (!resolvedArt.isNullOrBlank()) {
                AsyncImage(
                    model = resolvedArt,
                    contentDescription = detail?.title ?: fallbackTitle,
                    contentScale = ContentScale.Crop,
                    onError = { if (artIdx + 1 < artCandidates.size) artIdx++ },
                    modifier = Modifier
                        .fillMaxSize()
                        .then(if (isMusicDetail) Modifier.blur(26.dp) else Modifier),
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.verticalGradient(
                                if (colors.isDark) {
                                    listOf(
                                        colors.accent.copy(alpha = if (isMusicDetail) 0.24f else 0.42f),
                                        Color(0xFF231C35),
                                    )
                                } else {
                                    listOf(
                                        colors.accent.copy(alpha = if (isMusicDetail) 0.16f else 0.24f),
                                        colors.surfaceContainerHigh,
                                        fadeBase,
                                    )
                                },
                            ),
                        ),
                )
            }
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0.0f to Color.Transparent,
                        0.46f to Color.Transparent,
                        0.68f to fadeBase.copy(alpha = if (colors.isDark) 0.40f else 0.44f),
                        0.88f to fadeBase.copy(alpha = if (colors.isDark) 0.88f else 0.90f),
                        1.0f to fadeBase,
                    ),
                ),
        )
    }
}

/** 显示当前预选项，并提供打开版本或轨道列表的入口。 */
@Composable
private fun PrePlaySelectorRow(
    label: String,
    value: String,
    interactive: Boolean,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .then(if (interactive) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 16.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            text = label,
            color = colors.textSecondary,
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
        )
        Text(
            text = value,
            color = colors.textPrimary,
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.End,
            modifier = Modifier.weight(1f),
        )
        if (interactive) {
            Icon(
                imageVector = Icons.Rounded.UnfoldMore,
                contentDescription = null,
                tint = colors.textMuted,
                modifier = Modifier.size(17.dp),
            )
        }
    }
}

/**
 * 单个视频 / 音频 / 字幕轨道技术规格卡（1:1 对齐图2 `媒体信息` 卡片视觉与字段排布）。
 */
@Composable
private fun MediaStreamInfoCard(
    track: MediaServerStreamTrackDto,
    sourceBitrate: Long? = null,
) {
    val colors = LocalMoviePilotColors.current
    val kind = track.type.lowercase()
    val (headerIcon, headerTitle, showDefaultTick) = when (kind) {
        "video" -> Triple<ImageVector, String, Boolean>(Icons.Rounded.Videocam, "视频", false)
        "audio" -> Triple<ImageVector, String, Boolean>(Icons.AutoMirrored.Rounded.VolumeUp, "音频", track.isDefault)
        "subtitle" -> Triple<ImageVector, String, Boolean>(Icons.Rounded.Subtitles, "字幕", track.isDefault)
        else -> Triple<ImageVector, String, Boolean>(Icons.Rounded.Videocam, track.type.ifBlank { "轨道" }, track.isDefault)
    }

    val rows: List<Pair<String, String>> = remember(track, sourceBitrate) {
        buildList {
            /** 仅添加有实际值的轨道参数行。 */
            fun putIfPresent(label: String, value: String?) {
                val clean = value?.trim()
                if (!clean.isNullOrEmpty() && !clean.equals("null", ignoreCase = true)) {
                    add(label to clean)
                }
            }
            when (kind) {
                "video" -> {
                    val autoTitle = track.displayTitle ?: listOfNotNull(
                        track.height?.takeIf { it > 0 }?.let { "${it}p" },
                        track.codec?.uppercase(),
                    ).joinToString(" ").ifBlank { null }
                    val fallbackBitrate = track.formattedBitrate ?: sourceBitrate?.takeIf { it > 0L }?.let {
                        String.format(Locale.US, "%.1fmbps", it / 1_000_000.0)
                    }
                    putIfPresent("标题", autoTitle)
                    putIfPresent("内嵌标题", track.title)
                    putIfPresent("编码", track.codec)
                    putIfPresent("分辨率", track.formattedResolution)
                    putIfPresent("帧率", track.frameRate)
                    putIfPresent("比特率", fallbackBitrate)
                    putIfPresent("动态范围", track.videoRange)
                    putIfPresent("配置", track.profile)
                    putIfPresent("等级", track.level)
                    putIfPresent("长宽比", track.inferredAspectRatio)
                    track.isInterlaced?.let { putIfPresent("交错", if (it) "是" else "否") }
                    putIfPresent("基色", track.colorPrimaries)
                    putIfPresent("色域", track.colorSpace)
                    track.bitDepth?.takeIf { it > 0 }?.let { putIfPresent("位深", it.toString()) }
                }

                "audio" -> {
                    val autoTitle = track.displayTitle ?: listOfNotNull(
                        track.language,
                        track.codec?.uppercase(),
                    ).joinToString(" ").ifBlank { null }
                    putIfPresent("标题", autoTitle)
                    putIfPresent("内嵌标题", track.title)
                    putIfPresent("语言", track.language)
                    putIfPresent("布局", track.channelLayout)
                    track.channels?.takeIf { it > 0 }?.let { putIfPresent("声道", it.toString()) }
                    putIfPresent("编码", track.codec)
                    putIfPresent("比特率", track.formattedBitrate)
                    track.sampleRate?.takeIf { it > 0 }?.let { putIfPresent("采样率", "${it}Hz") }
                    putIfPresent("外部", if (track.isExternal) "是" else "否")
                    putIfPresent("默认", if (track.isDefault) "是" else "否")
                }

                "subtitle" -> {
                    val autoTitle = track.displayTitle ?: track.title ?: track.language
                    putIfPresent("标题", autoTitle)
                    putIfPresent("内嵌标题", track.title)
                    putIfPresent("语言", track.language)
                    putIfPresent("编码", track.codec)
                    putIfPresent("强制", if (track.isForced) "是" else "否")
                    putIfPresent("外部", if (track.isExternal) "是" else "否")
                    putIfPresent("默认", if (track.isDefault) "是" else "否")
                }

                else -> {
                    putIfPresent("标题", track.displayTitle ?: track.title)
                    putIfPresent("编码", track.codec)
                    putIfPresent("语言", track.language)
                }
            }
        }
    }

    val cardShape = RoundedCornerShape(18.dp)
    val cardBg = if (colors.isDark) Color.White.copy(alpha = 0.045f) else colors.surfaceContainerLow
    val cardBorder = if (colors.isDark) Color.White.copy(alpha = 0.13f) else colors.chipBorder

    Column(
        modifier = Modifier
            .width(236.dp)
            .clip(cardShape)
            .background(cardBg, cardShape)
            .border(0.85.dp, cardBorder, cardShape)
            .padding(horizontal = 16.dp, vertical = 15.dp),
        verticalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                imageVector = headerIcon,
                contentDescription = null,
                tint = colors.textPrimary,
                modifier = Modifier.size(19.dp),
            )
            Text(
                text = headerTitle,
                color = colors.textPrimary,
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold,
            )
            if (showDefaultTick) {
                Icon(
                    imageVector = Icons.Rounded.Check,
                    contentDescription = "默认轨道",
                    tint = colors.textPrimary,
                    modifier = Modifier.size(16.dp),
                )
            }
        }

        Spacer(Modifier.height(1.dp))

        rows.forEach { (label, value) ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = label,
                    color = colors.textMuted,
                    fontSize = 12.sp,
                    maxLines = 1,
                )
                Text(
                    text = value,
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** 蓝光原盘入口弹窗：进入完整菜单或直接播放正片，文案与顺序保持一致。 */
@Composable
private fun MediaServerBlurayDialog(
    isIso: Boolean,
    embyPath: String?,
    bdjUnknown: Boolean,
    onDismiss: () -> Unit,
    onEnterMenu: (String?) -> Unit,
    onPlayDirect: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("蓝光原盘") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = if (isIso) {
                        "检测到蓝光 ISO 镜像，可直接播放正片。"
                    } else {
                        "检测到蓝光原盘，选择进入方式。"
                    },
                    color = colors.textSecondary,
                    fontSize = 14.sp,
                )
                if (bdjUnknown) {
                    Text(
                        text = "原盘路径不可访问，将直接播放正片。",
                        color = colors.warning,
                        fontSize = 12.sp,
                    )
                }
            }
        },
        confirmButton = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                // 次操作：进入完整蓝光菜单。
                Surface(
                    onClick = {
                        onDismiss()
                        onEnterMenu(embyPath)
                    },
                    shape = RoundedCornerShape(12.dp),
                    color = Color.Transparent,
                    border = BorderStroke(1.dp, colors.textSecondary.copy(alpha = 0.35f)),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier.size(26.dp).clip(CircleShape).background(colors.chipFill),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                Icons.Rounded.Album,
                                contentDescription = null,
                                tint = colors.accent,
                                modifier = Modifier.size(16.dp),
                            )
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                "进入蓝光菜单",
                                color = colors.textPrimary,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            Text("浏览完整碟片菜单", color = colors.textSecondary, fontSize = 11.sp)
                        }
                    }
                }
                // 主操作：直接播放正片。
                Surface(
                    onClick = {
                        onDismiss()
                        onPlayDirect()
                    },
                    shape = RoundedCornerShape(12.dp),
                    color = colors.accent,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(26.dp)
                                .clip(CircleShape)
                                .background(colors.primaryButtonFg.copy(alpha = 0.18f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                Icons.Rounded.PlayArrow,
                                contentDescription = null,
                                tint = colors.primaryButtonFg,
                                modifier = Modifier.size(16.dp),
                            )
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                "直接播放正片",
                                color = colors.primaryButtonFg,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(
                                "跳过菜单立即开始",
                                color = colors.primaryButtonFg.copy(alpha = 0.8f),
                                fontSize = 11.sp,
                            )
                        }
                    }
                }
                TextButton(onClick = onDismiss, modifier = Modifier.fillMaxWidth()) {
                    Text("取消")
                }
            }
        },
    )
}

/** 已订阅条目的取消订阅确认弹窗。 */
@Composable
private fun MediaServerUnsubscribeDialog(
    title: String,
    knownSubscribeId: Int?,
    onDismiss: () -> Unit,
    onViewFiles: (Int) -> Unit,
    onConfirm: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    if (knownSubscribeId != null && knownSubscribeId > 0) {
                        "可查看当前订阅关联的下载任务与媒体库文件详情，或取消该订阅。"
                    } else {
                        "确认取消该订阅吗？已入库的媒体文件不会受任何影响。"
                    },
                )
                if (knownSubscribeId != null && knownSubscribeId > 0) {
                    NativeAdaptivePill(
                        title = "查看订阅文件详情",
                        selected = true,
                        icon = Icons.Rounded.FolderOpen,
                        tint = colors.accent,
                        onClick = {
                            onDismiss()
                            onViewFiles(knownSubscribeId)
                        },
                    )
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("保留订阅") }
        },
        confirmButton = {
            TextButton(onClick = { onDismiss(); onConfirm() }) {
                Text("取消订阅", color = colors.danger)
            }
        },
    )
}

/** 播前版本选择弹窗（支持播前卡切换与多版本分集点播直选）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MediaServerVersionPickerSheet(
    sources: List<MediaServerSourceDto>,
    selectedSourceId: String?,
    onDismiss: () -> Unit,
    onPick: (MediaServerSourceDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text("选择播放版本", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            LazyColumn(
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                itemsIndexed(sources) { idx, src ->
                    val picked = src.id == selectedSourceId
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (picked) colors.activeIndicator else colors.surfaceContainerLow)
                            .clickable { onPick(src) }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = formatSourceSpecSummary(src, idx),
                            color = colors.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = if (picked) FontWeight.Bold else FontWeight.Normal,
                            modifier = Modifier.weight(1f),
                        )
                        if (picked) {
                            Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
        }
    }
}

/** 播前音轨预选弹窗。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MediaServerPrePlayAudioSheet(
    streams: List<MediaServerStreamTrackDto>,
    selectedOrdinal: Int,
    onDismiss: () -> Unit,
    onPick: (Int) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text("预选播放音轨", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            LazyColumn(
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                itemsIndexed(streams) { idx, tr ->
                    val picked = idx == selectedOrdinal
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (picked) colors.activeIndicator else colors.surfaceContainerLow)
                            .clickable { onPick(idx) }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = formatAudioStreamSummary(tr, idx),
                            color = colors.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = if (picked) FontWeight.Bold else FontWeight.Normal,
                            modifier = Modifier.weight(1f),
                        )
                        if (picked) {
                            Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
        }
    }
}

/** 播前字幕预选弹窗（含关闭字幕项）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MediaServerPrePlaySubtitleSheet(
    streams: List<MediaServerStreamTrackDto>,
    selectedIndex: Int,
    onDismiss: () -> Unit,
    onPick: (Int) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text("预选播放字幕", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            LazyColumn(
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                item(key = "sub_off") {
                    val offPicked = selectedIndex < 0
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (offPicked) colors.activeIndicator else colors.surfaceContainerLow)
                            .clickable { onPick(-1) }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = "关闭字幕",
                            color = colors.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = if (offPicked) FontWeight.Bold else FontWeight.Normal,
                        )
                        if (offPicked) {
                            Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
                itemsIndexed(streams) { idx, tr ->
                    val picked = idx == selectedIndex
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (picked) colors.activeIndicator else colors.surfaceContainerLow)
                            .clickable { onPick(idx) }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = formatSubtitleStreamSummary(tr, idx),
                            color = colors.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = if (picked) FontWeight.Bold else FontWeight.Normal,
                            modifier = Modifier.weight(1f),
                        )
                        if (picked) {
                            Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
        }
    }
}

/** 打开「全部剧集」独立页所需的当前季信息。 */
data class SeasonEpisodesTarget(
    val seriesItemId: String,
    val server: String,
    val seasonNumber: Int?,
    val seasonId: String?,
    val title: String,
    val poster: String?,
    val backdrop: String?,
    val overview: String,
    val logoUrl: String?,
    val ratings: List<Pair<String, String>>,
)

/** 集时长按「23分 42秒」展示，缺失或非法时返回 null。 */
private fun formatEpisodeDurationShort(durationMs: Long?): String? {
    val ms = durationMs?.takeIf { it > 0 } ?: return null
    val totalSeconds = ms / 1000
    return "${totalSeconds / 60}分 ${totalSeconds % 60}秒"
}

/**
 * 本季全部剧集独立页：顶部用季海报墙压暗承托 LOGO、评分与本季简介，下方竖排列出该季全部剧集。
 */
@Composable
fun SeasonEpisodesScreen(
    target: SeasonEpisodesTarget,
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onOpenEpisode: (itemId: String, title: String, poster: String?) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomInset = LocalBottomOverlayInset.current
    var episodes by remember(target) { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var loading by remember(target) { mutableStateOf(true) }
    var overviewExpanded by remember(target) { mutableStateOf(false) }
    val expandedRows = remember(target) { mutableStateMapOf<String, Boolean>() }
    LaunchedEffect(target) {
        loading = true
        episodes = repository.fetchMediaServerSeasonEpisodes(
            seriesId = target.seriesItemId,
            server = target.server,
            seasonId = target.seasonId,
            seasonNumber = target.seasonNumber,
        )
        loading = false
    }
    Box(modifier = Modifier.fillMaxSize().background(colors.solidSurface)) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(bottom = bottomInset + 28.dp),
        ) {
            item(key = "season_head") {
                Box(modifier = Modifier.fillMaxWidth().height(268.dp)) {
                    val art = target.backdrop ?: target.poster
                    if (!art.isNullOrBlank()) {
                        AsyncImage(
                            model = art,
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                Brush.verticalGradient(
                                    listOf(
                                        Color.Black.copy(alpha = 0.3f),
                                        Color.Black.copy(alpha = 0.52f),
                                        colors.solidSurface,
                                    ),
                                ),
                            ),
                    )
                    Column(
                        modifier = Modifier
                            .align(Alignment.BottomStart)
                            .fillMaxWidth()
                            .padding(horizontal = margin + 2.dp, vertical = 18.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (!target.logoUrl.isNullOrBlank()) {
                            AsyncImage(
                                model = target.logoUrl,
                                contentDescription = target.title,
                                contentScale = ContentScale.Fit,
                                modifier = Modifier
                                    .fillMaxWidth(0.66f)
                                    .height(50.dp),
                            )
                        } else {
                            Text(
                                text = target.title,
                                color = Color.White,
                                fontSize = 25.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 2,
                            )
                        }
                        if (target.ratings.isNotEmpty()) {
                            MultiSourceRatingsRow(
                                badges = target.ratings.take(5),
                                isDark = true,
                                metrics = MultiSourceRatingsMetrics.Hero,
                            )
                        }
                        if (target.overview.isNotBlank()) {
                            Text(
                                text = target.overview,
                                color = Color.White.copy(alpha = 0.84f),
                                fontSize = 12.5.sp,
                                lineHeight = 19.sp,
                                maxLines = if (overviewExpanded) Int.MAX_VALUE else 2,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.clickable { overviewExpanded = !overviewExpanded },
                            )
                        }
                    }
                    Box(
                        modifier = Modifier
                            .statusBarsPadding()
                            .padding(start = margin, top = 12.dp)
                            .size(40.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.42f))
                            .clickable(onClick = onBack),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = "返回",
                            tint = Color.White,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }
            item(key = "episodes_header") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = margin + 2.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("本季剧集", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.weight(1f))
                    Text(
                        text = if (loading) "加载中…" else "共 ${episodes.size} 集",
                        color = colors.textMuted,
                        fontSize = 12.sp,
                    )
                }
            }
            itemsIndexed(episodes, key = { _, ep -> ep.itemId }) { index, ep ->
                val expanded = expandedRows[ep.itemId] == true
                val epOverview = ep.overview.orEmpty()
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onOpenEpisode(ep.itemId, ep.title, ep.thumb ?: ep.backdrop ?: ep.poster) }
                        .padding(horizontal = margin + 2.dp, vertical = 14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(0.56f)
                                .aspectRatio(16f / 9f)
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.surfaceContainerHigh),
                        ) {
                            val still = ep.thumb ?: ep.backdrop ?: ep.poster
                            if (!still.isNullOrBlank()) {
                                AsyncImage(
                                    model = still,
                                    contentDescription = ep.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            }
                            if (ep.played) {
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .padding(6.dp)
                                        .size(22.dp)
                                        .clip(CircleShape)
                                        .background(Color(0xFF5B6CFF)),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        Icons.Rounded.Check,
                                        contentDescription = "已看完",
                                        tint = Color.White,
                                        modifier = Modifier.size(14.dp),
                                    )
                                }
                            }
                        }
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .padding(top = 6.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = "${ep.episodeNumber ?: (index + 1)}.${ep.title.ifBlank { "第 ${index + 1} 集" }}",
                                color = colors.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            formatEpisodeDurationShort(ep.durationMs)?.let {
                                Text(it, color = colors.textMuted, fontSize = 12.sp)
                            }
                        }
                    }
                    if (epOverview.isNotBlank()) {
                        Text(
                            text = epOverview,
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                            lineHeight = 18.sp,
                            maxLines = if (expanded) Int.MAX_VALUE else 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.clickable { expandedRows[ep.itemId] = !expanded },
                        )
                    }
                }
            }
        }
    }
}
