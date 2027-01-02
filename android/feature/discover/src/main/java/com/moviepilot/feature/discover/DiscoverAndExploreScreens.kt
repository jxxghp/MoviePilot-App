package com.moviepilot.feature.discover

import android.content.Context
import android.graphics.RenderEffect as AndroidRenderEffect
import android.graphics.Shader as AndroidShader
import android.os.Build
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.BookmarkAdd
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.FolderSpecial
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.TransformOrigin
import com.moviepilot.designsystem.MediaDetailHeroMotion
import com.moviepilot.designsystem.rememberMediaZoomSourceTracker
import com.moviepilot.designsystem.rememberReduceMotionEnabled
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.feature.subscribe.SubscribeEditorSheet
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicGlassSurface
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveMixCollageHeader
import com.moviepilot.designsystem.ExpressiveMixCollageHeaderSkeleton
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.MultiSourceRatingsRow
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeBrandDrawable
import com.moviepilot.designsystem.NativeDiscoverSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativePersonGridSkeleton
import com.moviepilot.designsystem.NativePosterCard
import com.moviepilot.designsystem.NativePosterGridSkeleton
import com.moviepilot.designsystem.NativeSectionHeader
import com.moviepilot.designsystem.NativeTopStatusBarProgressiveBlur
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.designsystem.nativePosterGridSkeletonItems
import com.moviepilot.designsystem.petCardEdge
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.rustbridge.ContinueWatchingItem
import com.moviepilot.rustbridge.DiscoverSessionSnapshot
import com.moviepilot.rustbridge.ExploreSessionSnapshot
import com.moviepilot.rustbridge.LOCAL_LIBRARY
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaRatingBadgeDto
import com.moviepilot.rustbridge.MediaSearchSourceDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.MusicAlbumDto
import com.moviepilot.rustbridge.RecommendSourceDto
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import androidx.compose.runtime.mutableLongStateOf
import com.moviepilot.designsystem.rememberForegroundRevision
import com.moviepilot.designsystem.rememberIsResumed
import com.moviepilot.rustbridge.InvalidatedContentKind
import com.moviepilot.rustbridge.MediaPlaybackManifestDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.PlaybackChapterDto
import com.moviepilot.media.bluray.BlurayNative
import com.moviepilot.media.bluray.BlurayProbe
import com.moviepilot.media.bluray.BlurayProbeResult
import androidx.compose.foundation.BorderStroke
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Surface
import kotlinx.coroutines.withTimeoutOrNull

/** 蓝光卡片点击后待确认的续播上下文。 */
private data class PendingBlurayContinue(
    val item: ContinueWatchingItem,
    val manifest: MediaPlaybackManifestDto,
    val siblingBundle: Triple<MediaServerItemDetailDto, List<MediaServerBrowseItemDto>, Int>?,
    val presence: BlurayProbeResult,
    val posterUrl: String?,
)

private fun continueBlurayKey(item: ContinueWatchingItem): String = "${item.server}|${item.id}"

private fun isMovieContinue(item: ContinueWatchingItem): Boolean =
    item.type == "电影" || item.type.equals("Movie", ignoreCase = true)

/** 发现页可编排模块项（覆盖内置 10 大发现模块 + 插件通过 `RecommendSource` 动态注册的推荐榜单）。 */
data class DiscoverModuleToggle(
    val id: String,
    val title: String,
    val enabled: Boolean,
    val subtitle: String = "",
    val apiPath: String? = null,
) {
    val isPluginRecommend: Boolean
        get() = id.startsWith(PLUGIN_RECOMMEND_PREFIX) && !apiPath.isNullOrBlank()
}

private const val PLUGIN_RECOMMEND_PREFIX = "plugin_recommend:"

/** 发现页需重拉「最新入库 / 我的媒体库」的内容失效域。 */
private val MEDIA_LIBRARY_INVALIDATIONS = setOf(InvalidatedContentKind.Library)

/** 媒体内容超过该时长即视为过期，回到前台时静默补拉一次。 */
private const val MEDIA_CONTENT_STALE_MS = 5 * 60_000L
/** discover 页面在内容失效登记表中的消费方标识。 */
private const val DISCOVER_CONTENT_CONSUMER = "discover"


/** 模块文案保留共享资源键，只在显示时随当前语言解析（媒体库类栏目已独立至「片库」主页）。 */
private fun defaultDiscoverModules(): List<DiscoverModuleToggle> = listOf(
    DiscoverModuleToggle("movies", "热门电影", true),
    DiscoverModuleToggle("tvs", "热门剧集", true),
    DiscoverModuleToggle("trending", "本周趋势", true),
    DiscoverModuleToggle("douban_music", "热门音乐", true),
    DiscoverModuleToggle("douban_showing", "豆瓣热映", false),
    DiscoverModuleToggle("douban_top250", "豆瓣 Top250", false),
    DiscoverModuleToggle("categories", "分类浏览", true),
)

private fun readRawDiscoverModulePrefs(context: Context): List<Pair<String, Boolean>> {
    val raw = context.getSharedPreferences("mp_discover_modules_v3", Context.MODE_PRIVATE)
        .getString("modules_spec", null)
        ?.takeIf { it.isNotBlank() } ?: return emptyList()
    return raw.split("\n", ",").mapNotNull { token ->
        val sep = token.lastIndexOf('|').takeIf { it > 0 } ?: token.lastIndexOf(':')
        if (sep <= 0) return@mapNotNull null
        val id = token.substring(0, sep).trim()
        val flag = token.substring(sep + 1).trim()
        if (id.isEmpty()) null else id to (flag == "1")
    }
}

/** 合并动态榜单与旧版开关偏好，音乐关闭时保留暂时不下发的插件偏好。 */
private fun mergeDiscoverModules(
    context: Context,
    extraSources: List<RecommendSourceDto>,
    forceResetDefaults: Boolean = false,
    musicEnabled: Boolean = true,
): List<DiscoverModuleToggle> {
    val defaults = defaultDiscoverModules()
    val defaultById = defaults.associateBy { it.id }
    val extraById = extraSources.associateBy { "$PLUGIN_RECOMMEND_PREFIX${it.apiPath}" }
    val persisted = if (forceResetDefaults) emptyList() else readRawDiscoverModulePrefs(context)

    val seen = LinkedHashSet<String>()
    val result = mutableListOf<DiscoverModuleToggle>()
    for ((id, enabled) in persisted) {
        val def = defaultById[id]
        if (def != null && seen.add(id)) {
            result += def.copy(enabled = enabled)
            continue
        }
        val extra = extraById[id]
        // 旧偏好只保存 ID 与开关；关闭期间无法判定已隐藏插件的类型，等重新开启后再清理失效项。
        if (extra == null && !musicEnabled && id.startsWith(PLUGIN_RECOMMEND_PREFIX) && seen.add(id)) {
            result += DiscoverModuleToggle(id, "推荐榜单", enabled, subtitle = "音乐", apiPath = id.removePrefix(PLUGIN_RECOMMEND_PREFIX))
        }
        if (extra != null && seen.add(id)) {
            result += DiscoverModuleToggle(
                id = id,
                title = extra.name,
                enabled = enabled,
                subtitle = extra.type,
                apiPath = extra.apiPath,
            )
        }
    }

    defaults.forEach { def ->
        if (seen.add(def.id)) result += def
    }

    extraSources.forEach { src ->
        val modId = "$PLUGIN_RECOMMEND_PREFIX${src.apiPath}"
        if (seen.add(modId)) {
            val newItem = DiscoverModuleToggle(
                id = modId,
                title = src.name,
                enabled = true,
                subtitle = src.type,
                apiPath = src.apiPath,
            )
            val insertIdx = result.indexOfFirst { it.id == "categories" }
            if (insertIdx >= 0) result.add(insertIdx, newItem) else result += newItem
        }
    }
    return result
}

private fun loadPersistedDiscoverModules(
    context: Context,
    extraSources: List<RecommendSourceDto> = emptyList(),
): List<DiscoverModuleToggle> = mergeDiscoverModules(context, extraSources)

private fun savePersistedDiscoverModules(context: Context, list: List<DiscoverModuleToggle>) {
    // 使用换行 + `|` 分隔，兼容插件 `api_path` 中可能出现的 `:` 或 `,` 字符
    val encoded = list.joinToString("\n") { "${it.id}|${if (it.enabled) "1" else "0"}" }
    context.getSharedPreferences("mp_discover_modules_v3", Context.MODE_PRIVATE)
        .edit()
        .putString("modules_spec", encoded)
        .apply()
}

/**
 * 发现首页（完整覆盖 iOS 10 大发现模块，同时遵循 Android Material 3 Expressive 规范）：
 * - 全幅无遮挡沉浸主视觉轮播（透明片名 Logo、TMDB 中文类型、发行日期与评分）
 * - 继续观看 / 热门电影 / 热门剧集 / 本周趋势（16:9 宽幅横卡）/ 热门音乐（1:1 方卡）/
 *   豆瓣热映 / 豆瓣 Top250 / 最新入库 / 我的媒体库（纯封面+右上角数据角标）/ 分类浏览
 * - 支持自定义模块显隐与顺序编排并本地持久化。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun DiscoverScreen(
    repository: MoviePilotRepository,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenExplore: (String) -> Unit,
    onOpenMusicAlbum: ((MusicAlbumDto) -> Unit)? = null,
    onOpenMediaLibrary: (MediaServerLibraryDto) -> Unit = {},
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
    /** 蓝光盘本地路径是否可达；不可达时继续观看直接按普通视频续播。 */
    probeBlurayReachable: suspend (embyPath: String) -> Boolean = { false },
    /** 打开蓝光导航；返回 false 表示原盘不可访问，调用方回落直接续播。 */
    onOpenBlurayMenu: suspend (
        title: String,
        poster: String?,
        embyPath: String?,
        itemId: String,
        server: String,
        resumePositionMs: Long,
        chapters: List<PlaybackChapterDto>,
        embyPlaySessionId: String?,
        embyMediaSourceId: String?,
    ) -> Boolean = { _, _, _, _, _, _, _, _, _ -> false },
    scrollToTopNonce: Int = 0,
) {
    val currentSession by repository.session.collectAsState()
    val canBrowse = (currentSession as? com.moviepilot.rustbridge.SessionState.Authenticated)?.permissions?.library == true
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val snackbar = LocalSnackbarHostState.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val context = LocalContext.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
    val contentWidthDp = AdaptiveDeviceLayout.effectiveContentWidthDp()
    val categoryCols = when {
        contentWidthDp >= 960 -> 4
        contentWidthDp >= 640 -> 3
        else -> 2
    }
    val heroHeight = AdaptiveDeviceLayout.discoverHeroHeight()
    val posterWidth = AdaptiveDeviceLayout.discoverPosterWidth()
    val landscapeCardWidth = AdaptiveDeviceLayout.discoverLandscapeCardWidth()
    val density = LocalDensity.current
    val heroHeightPx = with(density) { heroHeight.toPx().coerceAtLeast(1f) }
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()

    // 「继续观看」蓝光角标：客户端按需探测，只有命中的条目才缓存并显示角标。
    val blurayPresence = remember { mutableStateMapOf<String, BlurayProbeResult>() }
    val blurayProbedKeys = remember { mutableSetOf<String>() }
    var pendingBlurayContinue by remember { mutableStateOf<PendingBlurayContinue?>(null) }
    var pendingDeleteServerCard by remember { mutableStateOf<Triple<String, String, String>?>(null) }
    val discoverStrings = rememberMoviePilotStrings()
    val discoverHaptic = androidx.compose.ui.platform.LocalHapticFeedback.current

    /** 继续播放（含分集队列）；蓝光弹窗与普通点击共用同一套请求构造。 */
    fun playContinue(
        cw: ContinueWatchingItem,
        manifest: MediaPlaybackManifestDto,
        siblingBundle: Triple<MediaServerItemDetailDto, List<MediaServerBrowseItemDto>, Int>?,
    ) {
        val activeServer = manifest.server.ifBlank { cw.server }
        val activeServerType = manifest.serverType.ifBlank { cw.serverType }
        val episodeQueue = if (manifest.mediaType != "audio" && siblingBundle != null) {
            val (epDetail, siblingEps, _) = siblingBundle
            val seriesPrefix = epDetail.seriesName.ifBlank { cw.title }
            siblingEps.mapIndexed { idx, ep ->
                val epNum = ep.episodeNumber ?: (idx + 1)
                val epSrv = ep.server.ifBlank { epDetail.server.ifBlank { activeServer } }
                val epTitle = "$seriesPrefix E%02d · ${ep.title.ifBlank { "第 $epNum 集" }}".format(epNum)
                MediaPlaybackRequest(
                    url = "",
                    title = epTitle,
                    subtitle = epSrv,
                    artworkUrl = ep.thumb ?: ep.backdrop ?: ep.poster ?: epDetail.poster ?: cw.image,
                    isAudio = false,
                    itemId = ep.itemId,
                    server = epSrv,
                    serverType = epDetail.serverType.ifBlank { activeServerType },
                    resumePositionMs = ep.resumePositionMs,
                    queueIndex = idx,
                    lazySpec = QueueTrackSpec.MediaServerItem(
                        itemId = ep.itemId,
                        server = epSrv,
                    ),
                    seriesName = seriesPrefix,
                    seasonNumber = ep.seasonNumber,
                    episodeNumber = epNum,
                )
            }
        } else {
            emptyList()
        }
        val episodeQueueIndex = if (episodeQueue.isNotEmpty() && siblingBundle != null) {
            siblingBundle.third
        } else {
            0
        }
        onPlayMedia(
            MediaPlaybackRequest(
                url = manifest.contentUrl,
                title = manifest.title.ifBlank { cw.title },
                subtitle = cw.subtitle,
                artworkUrl = cw.image,
                isAudio = manifest.mediaType == "audio",
                headers = manifest.headers,
                sameOriginHeaders = manifest.sameOriginHeaders,
                streamHeaders = manifest.streamHeaders,
                proxyFallbackUrl = manifest.proxyFallbackUrl,
                activeRouteKind = manifest.activeRouteKind,
                fallbackRoutes = manifest.fallbackRoutes,
                originUrl = manifest.originUrl,
                itemId = manifest.itemId,
                server = activeServer,
                serverType = activeServerType,
                mediaSourceId = manifest.mediaSourceId.orEmpty(),
                playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease,
                progressSyncMode = manifest.progressSyncMode,
                resumePositionMs = manifest.resumePositionMs,
                chapters = manifest.chapters,
                subtitles = manifest.subtitles.map {
                    SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                },
                queue = episodeQueue,
                queueIndex = episodeQueueIndex,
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
    }

    val initialSnapshot = remember { repository.cachedDiscover }
    var trending by remember { mutableStateOf(initialSnapshot?.trending.orEmpty()) }
    var movies by remember { mutableStateOf(initialSnapshot?.movies.orEmpty()) }
    var tvs by remember { mutableStateOf(initialSnapshot?.tvs.orEmpty()) }
    var musicAlbums by remember { mutableStateOf(initialSnapshot?.musicAlbums.orEmpty()) }
    val musicAlbumItems = remember(musicAlbums) { buildMusicAlbumLazyItems(musicAlbums) }
    var doubanShowing by remember { mutableStateOf(initialSnapshot?.showing.orEmpty()) }
    var doubanTop250 by remember { mutableStateOf(initialSnapshot?.top250.orEmpty()) }
    var continueItems by remember {
        mutableStateOf(
            initialSnapshot?.continueWatching.orEmpty().filterNot {
                MoviePilotRepository.isMusicContinueWatchingItem(type = it.type, serverType = it.serverType)
            },
        )
    }
    var latestItems by remember { mutableStateOf(initialSnapshot?.latestItems.orEmpty()) }
    var favoriteItems by remember { mutableStateOf(initialSnapshot?.favoriteItems.orEmpty()) }
    val favoriteKeySet = remember(favoriteItems) {
        favoriteItems.mapNotNull { card ->
            val id = card.serverItemId ?: card.mediaId
            val srv = card.serverName.orEmpty()
            if (id.isNullOrBlank() || srv.isBlank()) null else "$srv::$id"
        }.toSet()
    }
    var mediaLibraries by remember { mutableStateOf(initialSnapshot?.libraries.orEmpty()) }
    var extraRecommendSources by remember { mutableStateOf(initialSnapshot?.extraSources.orEmpty()) }
    val pluginRailItems = remember {
        mutableStateMapOf<String, List<MediaCardItem>>().apply {
            initialSnapshot?.extraRails?.let { putAll(it) }
        }
    }
    var selectedAlbum by remember { mutableStateOf<MusicAlbumDto?>(null) }
    var activeQuickSubscribeEditor by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var isSavingQuickEditor by remember { mutableStateOf(false) }
    val heroLogos = remember {
        mutableStateMapOf<String, String>().apply {
            initialSnapshot?.heroLogos?.let { putAll(it) }
        }
    }
    val heroRatings = remember {
        mutableStateMapOf<String, List<MediaRatingBadgeDto>>().apply {
            initialSnapshot?.heroRatings?.let { putAll(it) }
        }
    }
    var showModulesSheet by remember { mutableStateOf(false) }
    var isInitialLoading by remember { mutableStateOf(initialSnapshot == null) }
    var isRefreshing by remember { mutableStateOf(false) }
    var isLoadingAll by remember { mutableStateOf(false) }
    val inFlightRails = remember { mutableSetOf<String>() }
    val enrichedHeroIds = remember {
        mutableSetOf<String>().apply {
            initialSnapshot?.heroLogos?.keys?.let { addAll(it) }
        }
    }
    val imageConfigVersion by repository.globalImageConfigVersion.collectAsState()
    var seenImageConfigVersion by remember { mutableLongStateOf(imageConfigVersion) }
    val foregroundRevision = rememberForegroundRevision()
    val isResumed = rememberIsResumed()
    val reduceMotion = rememberReduceMotionEnabled()
    var mediaSyncedAtMs by remember { mutableLongStateOf(initialSnapshot?.mediaSyncedAtMs ?: 0L) }
    var isSyncingMediaContent by remember { mutableStateOf(false) }

    LaunchedEffect(scrollToTopNonce) {
        if (scrollToTopNonce > 0) {
            if (reduceMotion) listState.scrollToItem(0) else listState.animateScrollToItem(0)
        }
    }

    val discUnavailable = moviePilotText("原盘路径不可访问，已直接继续播放")

    val modules = remember {
        mutableStateListOf<DiscoverModuleToggle>().apply {
            addAll(loadPersistedDiscoverModules(context, initialSnapshot?.extraSources.orEmpty()))
        }
    }

    fun syncDiscoverCache() {
        repository.cachedDiscover = DiscoverSessionSnapshot(
            trending = trending,
            movies = movies,
            tvs = tvs,
            musicAlbums = musicAlbums,
            showing = doubanShowing,
            top250 = doubanTop250,
            continueWatching = continueItems,
            latestItems = latestItems,
            favoriteItems = favoriteItems,
            libraries = mediaLibraries,
            heroLogos = heroLogos.toMap(),
            heroRatings = heroRatings.toMap(),
            extraSources = extraRecommendSources,
            extraRails = pluginRailItems.toMap(),
            mediaSyncedAtMs = mediaSyncedAtMs,
        )
    }

    /** 媒体库资源卡片长按菜单：添加/取消收藏、标记已观看/未观看、删除并同步到媒体服务器。 */
    @Composable
    fun MediaServerCardQuickMenu(
        server: String,
        itemId: String,
        title: String,
        isFavorited: Boolean,
        isWatched: Boolean,
        serverType: String? = null,
        itemType: String? = null,
        mediaType: String? = null,
        year: String? = null,
        link: String? = null,
        dismiss: () -> Unit,
    ) {
        DropdownMenuItem(
            text = { Text(discoverStrings.text(if (isFavorited) "取消收藏" else "添加收藏")) },
            leadingIcon = {
                Icon(
                    if (isFavorited) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                    contentDescription = null,
                    tint = if (isFavorited) Color(0xFFFF3B30) else colors.textPrimary,
                )
            },
            onClick = {
                dismiss()
                if (server.isBlank() || itemId.isBlank()) return@DropdownMenuItem
                scope.launch {
                    val res = repository.setMediaServerFavorite(
                        server = server,
                        itemId = itemId,
                        favorite = !isFavorited,
                        title = title,
                        serverType = serverType?.takeIf { it.isNotBlank() },
                        itemType = itemType?.takeIf { it.isNotBlank() },
                        mediaType = mediaType?.takeIf { it.isNotBlank() },
                        year = year?.takeIf { it.isNotBlank() },
                        link = link?.takeIf { it.isNotBlank() },
                    )
                    res.onSuccess { confirmed ->
                        snackbar?.showSnackbar(discoverStrings.text(if (confirmed) "已收藏" else "已取消收藏"))
                    }.onFailure { err ->
                        snackbar?.showSnackbar(err.message ?: discoverStrings.text("收藏操作失败"))
                    }
                }
            },
        )
        DropdownMenuItem(
            text = { Text(discoverStrings.text(if (isWatched) "标记为未观看" else "标记为已观看")) },
            leadingIcon = {
                Icon(
                    if (isWatched) Icons.Rounded.VisibilityOff else Icons.Rounded.CheckCircle,
                    contentDescription = null,
                )
            },
            onClick = {
                dismiss()
                if (server.isBlank() || itemId.isBlank()) return@DropdownMenuItem
                val targetPlayed = !isWatched
                scope.launch {
                    val res = repository.setMediaServerPlayed(server, itemId, targetPlayed)
                    res.onSuccess {
                        snackbar?.showSnackbar(discoverStrings.text(if (targetPlayed) "已标记为已观看" else "已标记为未观看"))
                    }.onFailure { err ->
                        snackbar?.showSnackbar(err.message ?: discoverStrings.text("修改观看状态失败"))
                    }
                }
            },
        )
        if (server != LOCAL_LIBRARY) {
            HorizontalDivider()
            DropdownMenuItem(
                text = { Text(discoverStrings.text("删除"), color = colors.danger) },
                leadingIcon = {
                    Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger)
                },
                onClick = {
                    dismiss()
                    if (server.isNotBlank() && itemId.isNotBlank()) {
                        pendingDeleteServerCard = Triple(server, itemId, title)
                    }
                },
            )
        }
    }

    /** 详情入口与快捷订阅菜单，仅读回当前订阅后进入编辑。 */
    @Composable
    fun PosterQuickMenu(item: MediaCardItem, dismiss: () -> Unit) {
        val readbackFailed = moviePilotText("已订阅，规则读取失败，请到我的订阅中编辑")
        DropdownMenuItem(
            text = { Text(moviePilotText("快捷添加订阅")) },
            leadingIcon = { Icon(Icons.Rounded.BookmarkAdd, contentDescription = null) },
            onClick = {
                dismiss()
                scope.launch {
                    val (ok, msg, subId) = repository.quickSubscribeMediaCardFull(item)
                    snackbar?.showSnackbar(msg)
                    if (ok && subId != null && subId > 0 && repository.shouldShowEditDialogOnSubscribe(item.type)) {
                        activeQuickSubscribeEditor = repository.fetchSubscriptionDetail(subId)
                        if (activeQuickSubscribeEditor == null) snackbar?.showSnackbar(readbackFailed)
                    }
                }
            },
        )
    }

    var favoriteRevision by remember(repository) { mutableIntStateOf(0) }

    /** 全量加载、播放结束与收藏变更可能交错，只提交最后一次请求的有效结果。 */
    suspend fun refreshFavorites() {
        val revision = ++favoriteRevision
        val fresh = repository.fetchFavoritePage() ?: return
        if (revision == favoriteRevision) favoriteItems = fresh.items
    }

    /** 渐进式并发加载用户启用的栏目及媒体库内容：核心栏目就绪即解除首屏占位，不阻塞于慢速外部榜单或 Hero 补全。 */
    suspend fun loadAll() {
        isLoadingAll = true
        try {
            coroutineScope {
                launch { runCatching { repository.fetchGlobalAgentPolicy(allowCache = true) } }
                val extraSourcesDef = async { repository.fetchRecommendSources() }
                val trendingDef = async { repository.fetchDiscoverTrending(1) }
                val moviesDef = async { repository.fetchExplore("tmdb_movies", 1) }
                val tvsDef = async { repository.fetchExplore("tmdb_tvs", 1) }

                // 核心趋势与影视栏目返回即渲染，不等待外部豆瓣/插件榜单全部完成
                val fetchedTrending = trendingDef.await()
                trending = fetchedTrending
                movies = moviesDef.await().ifEmpty { fetchedTrending }
                tvs = tvsDef.await()
                isInitialLoading = false
                syncDiscoverCache()

                val loadedExtraSources = extraSourcesDef.await()
                extraRecommendSources = loadedExtraSources
                val mergedMods = mergeDiscoverModules(context, loadedExtraSources, musicEnabled = repository.musicEnabled.value)
                modules.clear()
                modules.addAll(mergedMods)

                val enabledIds = modules.filter { it.enabled }.map { it.id }.toSet()
                val musicJob = if (repository.musicEnabled.value && "douban_music" in enabledIds) {
                    inFlightRails.add("douban_music")
                    launch {
                        try {
                            musicAlbums = repository.fetchMusicFeed("douban", 1)
                            syncDiscoverCache()
                        } finally {
                            inFlightRails.remove("douban_music")
                        }
                    }
                } else null
                val showingJob = if ("douban_showing" in enabledIds) {
                    inFlightRails.add("douban_showing")
                    launch {
                        try {
                            doubanShowing = repository.fetchDoubanShowing(1)
                            syncDiscoverCache()
                        } finally {
                            inFlightRails.remove("douban_showing")
                        }
                    }
                } else null
                val top250Job = if ("douban_top250" in enabledIds) {
                    inFlightRails.add("douban_top250")
                    launch {
                        try {
                            doubanTop250 = repository.fetchDoubanTop250(1)
                            syncDiscoverCache()
                        } finally {
                            inFlightRails.remove("douban_top250")
                        }
                    }
                } else null
                val pluginJobs = modules.filter { it.enabled && it.isPluginRecommend && repository.allowsMediaType(it.subtitle) }.map { mod ->
                    inFlightRails.add(mod.id)
                    launch {
                        try {
                            val list = repository.fetchRecommendByApiPath(mod.apiPath.orEmpty(), page = 1)
                            if (list.isNotEmpty()) {
                                pluginRailItems[mod.id] = list
                                syncDiscoverCache()
                            }
                        } finally {
                            inFlightRails.remove(mod.id)
                        }
                    }
                }

                musicJob?.join()
                showingJob?.join()
                top250Job?.join()
                pluginJobs.forEach { it.join() }
                isRefreshing = false
                mediaSyncedAtMs = System.currentTimeMillis()
                syncDiscoverCache()
            }
        } finally {
            isInitialLoading = false
            isRefreshing = false
            isLoadingAll = false
        }
    }

    val refreshDiscover: () -> Unit = {
        if (!isRefreshing && !isInitialLoading) {
            isRefreshing = true
            scope.launch {
                try {
                    loadAll()
                } finally {
                    isRefreshing = false
                }
            }
        }
    }

    // 媒体库类货架（继续观看 / 我的媒体库 / 最新入库 / 我的收藏）已迁移至独立「片库」Tab，
    // 发现页不再发起冗余的媒体服务器网络预取，仅加载公共探索与插件推荐榜单。
    LaunchedEffect(Unit) {
        if (trending.isEmpty()) {
            loadAll()
        }
    }

    LaunchedEffect(repository) {
        repository.deletedMediaServerItems.collect { (srv, deletedId) ->
            continueItems = continueItems.filterNot { it.id == deletedId && (srv.isBlank() || it.server == srv) }
            latestItems = latestItems.filterNot { (it.serverItemId ?: it.mediaId) == deletedId && (srv.isBlank() || it.serverName == srv) }
            favoriteItems = favoriteItems.filterNot { (it.serverItemId ?: it.mediaId) == deletedId && (srv.isBlank() || it.serverName == srv) }
            syncDiscoverCache()
        }
    }

    LaunchedEffect(foregroundRevision) {
        if (foregroundRevision == 0) return@LaunchedEffect
        if (trending.isEmpty()) {
            loadAll()
        }
    }

    // 全局图片配置同步发生变化时刷新首屏已解析的图片 URL（如首次连接后拉到自定义 TMDB 域名或代理缓存开关）
    LaunchedEffect(imageConfigVersion) {
        if (imageConfigVersion != seenImageConfigVersion) {
            seenImageConfigVersion = imageConfigVersion
            heroLogos.clear()
            enrichedHeroIds.clear()
            if (!isLoadingAll && trending.isNotEmpty()) {
                loadAll()
            }
        }
    }

    // 开启按需榜单（如豆瓣热映 / 豆瓣 Top250 / 热门音乐）时自动懒加载数据；与 loadAll 共享在途集合防重入
    val showingEnabled = modules.any { it.id == "douban_showing" && it.enabled }
    val top250Enabled = modules.any { it.id == "douban_top250" && it.enabled }
    val musicEnabled = musicFeatureEnabled && modules.any { it.id == "douban_music" && it.enabled }
    LaunchedEffect(showingEnabled, isLoadingAll) {
        if (showingEnabled && doubanShowing.isEmpty() && !isLoadingAll && inFlightRails.add("douban_showing")) {
            try {
                doubanShowing = repository.fetchDoubanShowing(1)
                syncDiscoverCache()
            } finally {
                inFlightRails.remove("douban_showing")
            }
        }
    }
    LaunchedEffect(top250Enabled, isLoadingAll) {
        if (top250Enabled && doubanTop250.isEmpty() && !isLoadingAll && inFlightRails.add("douban_top250")) {
            try {
                doubanTop250 = repository.fetchDoubanTop250(1)
                syncDiscoverCache()
            } finally {
                inFlightRails.remove("douban_top250")
            }
        }
    }
    LaunchedEffect(musicEnabled, isLoadingAll) {
        if (musicEnabled && musicAlbums.isEmpty() && !isLoadingAll && inFlightRails.add("douban_music")) {
            try {
                musicAlbums = repository.fetchMusicFeed("douban", 1)
                syncDiscoverCache()
            } finally {
                inFlightRails.remove("douban_music")
            }
        }
    }
    val enabledPluginSpec = modules.filter { it.enabled && it.isPluginRecommend && repository.allowsMediaType(it.subtitle) }.joinToString("|") { it.id }
    LaunchedEffect(enabledPluginSpec, isLoadingAll) {
        if (isLoadingAll) return@LaunchedEffect
        val pendingMods = modules.filter { mod ->
            mod.enabled && mod.isPluginRecommend && repository.allowsMediaType(mod.subtitle) &&
                pluginRailItems[mod.id].isNullOrEmpty() && !mod.apiPath.isNullOrBlank() &&
                inFlightRails.add(mod.id)
        }
        if (pendingMods.isEmpty()) return@LaunchedEffect
        coroutineScope {
            pendingMods.forEach { mod ->
                launch {
                    try {
                        val loaded = repository.fetchRecommendByApiPath(mod.apiPath.orEmpty(), page = 1)
                        if (loaded.isNotEmpty()) {
                            pluginRailItems[mod.id] = loaded
                            syncDiscoverCache()
                        }
                    } finally {
                        inFlightRails.remove(mod.id)
                    }
                }
            }
        }
    }

    LaunchedEffect(musicFeatureEnabled) {
        if (!musicFeatureEnabled) {
            musicAlbums = emptyList()
            selectedAlbum = null
            activeQuickSubscribeEditor = null
        }
    }
    val visibleContinueItems = continueItems.filter { repository.allowsMediaType(it.type) }
    val visibleLatestItems = latestItems.filter { repository.allowsMediaType(it.type) }
    val visibleFavoriteItems = favoriteItems.filter { repository.allowsMediaType(it.type) }
    val visibleMediaLibraries = mediaLibraries.filter { repository.allowsMediaType(it.type) && (musicFeatureEnabled || it.serverType.lowercase() != "navidrome") }
    val librarySources = visibleMediaLibraries.map { it.server }.filter { it.isNotBlank() }.distinct()
    val librarySession by repository.session.collectAsState()
    val libraryPreferences = remember(context) { MediaServerLibraryPreferenceStore(context.applicationContext) }
    val librarySourceKey = remember(repository, librarySession) {
        libraryPreferences.key((librarySession as? SessionState.Authenticated)?.let(repository::playbackStorageKey), "", "")
    }
    var librarySource by remember(librarySourceKey) { mutableStateOf(libraryPreferences.selection(librarySourceKey)) }
    val activeLibrarySource = librarySource.takeIf { it in librarySources }.orEmpty()
    val filteredLibraries = visibleMediaLibraries.filter { activeLibrarySource.isEmpty() || it.server == activeLibrarySource }
    // 与 iOS `NativeDiscoverPage` 对齐的 Hero 数据兜底链路：
    // 优先本周趋势；当趋势为空时自动回退至热门电影(4) + 热门剧集(2) 去重组合，再兜底豆瓣热映与 Top250。
    val heroItems = remember(trending, movies, tvs, doubanShowing, doubanTop250) {
        val candidates = when {
            trending.isNotEmpty() -> trending
            movies.isNotEmpty() || tvs.isNotEmpty() -> movies.take(4) + tvs.take(2)
            doubanShowing.isNotEmpty() -> doubanShowing
            else -> doubanTop250
        }
        candidates.distinctBy { it.resolvedId }.take(6)
    }
    val pagerState = rememberPagerState(pageCount = { heroItems.size.coerceAtLeast(1) })

    // 1:1 复刻 iOS `NativeDiscoverPage` 滚动物理曲线（全部滚动偏移仅在绘制阶段读取，彻底消除滚动逐像素整页重组）：
    // 背景固定于滚动层后方，上滚时 0.07x 轻视差 + 1.0→1.09 呼吸缩放 + API 31+ 渐进高斯模糊 + 6 段软边溶解 + 平滑淡出；
    // 左右滑动时背景与前景 1:1 实时跟手平移；前景透明 Logo/影院标题/评分以 1.0x 正常速度随列表上滚。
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
    val currentHero = heroItems.getOrNull(pagerState.currentPage)

    // 自动轮播（用户拖拽中、Hero 已滚出视口或系统开启减弱动态效果时自动暂停，保持与 iOS/鸿蒙一致的 5.5s 节奏）
    LaunchedEffect(heroItems.size, pagerState.isScrollInProgress, isHeroScrolledAway, reduceMotion) {
        if (reduceMotion || heroItems.size <= 1 || pagerState.isScrollInProgress || isHeroScrolledAway) return@LaunchedEffect
        while (true) {
            kotlinx.coroutines.delay(5_500L)
            if (!reduceMotion && !pagerState.isScrollInProgress && !isHeroScrolledAway && heroItems.size > 1) {
                val nextPage = (pagerState.currentPage + 1) % heroItems.size
                runCatching { pagerState.animateScrollToPage(nextPage) }
            }
        }
    }

    // 按当前可见 Hero 懒加载透明片名 Logo 与多元评分，单次复用 fetchMediaDetail 结果避免重复请求 `/media/{id}`
    LaunchedEffect(currentHero?.resolvedId) {
        val hero = currentHero ?: return@LaunchedEffect
        val key = hero.resolvedId
        if (key in enrichedHeroIds) return@LaunchedEffect
        enrichedHeroIds.add(key)
        val detail = if (heroLogos[key].isNullOrBlank() || hero.imdbId.isNullOrBlank()) {
            repository.fetchMediaDetail(hero)
        } else {
            null
        }
        val logo = detail?.logoPath?.takeIf { it.isNotBlank() } ?: hero.logoPath?.takeIf { it.isNotBlank() }
        if (!logo.isNullOrBlank()) {
            heroLogos[key] = logo
            syncDiscoverCache()
        }
        if (heroRatings[key].isNullOrEmpty()) {
            val badges = repository.fetchMultiSourceRatings(detail ?: hero)
            if (badges.isNotEmpty()) {
                heroRatings[key] = badges
                syncDiscoverCache()
            }
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
        // 1. 底层固定沉浸 Hero 背景（与滚动正文分离，仅在绘制层更新视差与透明度）
        Box(
            modifier = Modifier.fillMaxSize(),
        ) {
            if (colors.isDark && !isHeroScrolledAway) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            alpha = ((1f - easedProvider() * 1.15f).coerceAtLeast(0f)) * 0.52f
                        }
                        .background(Color(0xFF0A0A16)),
                )
            }

            if (currentHero != null && !isHeroScrolledAway) {
                val backdropHeight = heroHeight * 1.08f
                val fadeBase = androidx.compose.material3.MaterialTheme.colorScheme.background

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(backdropHeight)
                        .graphicsLayer {
                            val sPx = scrollUpPxProvider()
                            val easedVal = easedProvider()
                            translationY = -sPx.coerceAtMost(heroHeightPx) * 0.07f
                            alpha = (1f - easedVal * 0.94f).coerceIn(0f, 1f)
                            compositingStrategy = CompositingStrategy.Offscreen
                        }
                        .drawWithContent {
                            drawContent()
                            val sPx = scrollUpPxProvider()
                            val maskShiftY = -sPx * 0.88f
                            val h = size.height.coerceAtLeast(1f)
                            val shiftFraction = (maskShiftY / h).coerceIn(-0.95f, 0f)
                            val p1 = (0.44f + shiftFraction).coerceIn(0f, 1f)
                            val p2 = (0.60f + shiftFraction).coerceIn(p1, 1f)
                            val p3 = (0.78f + shiftFraction).coerceIn(p2, 1f)
                            val p4 = (0.90f + shiftFraction).coerceIn(p3, 1f)
                            val p5 = (1.00f + shiftFraction).coerceIn(p4, 1f)
                            drawRect(
                                brush = Brush.verticalGradient(
                                    0.0f to Color.Black,
                                    p1 to Color.Black,
                                    p2 to Color.Black.copy(alpha = 0.86f),
                                    p3 to Color.Black.copy(alpha = 0.42f),
                                    p4 to Color.Black.copy(alpha = 0.10f),
                                    p5 to Color.Transparent,
                                    1.0f to Color.Transparent,
                                ),
                                blendMode = BlendMode.DstIn,
                            )
                        },
                ) {
                    val maxBlurPx = with(density) { 18.dp.toPx() }
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .clipToBounds()
                            .graphicsLayer {
                                val sPx = scrollUpPxProvider()
                                val easedVal = easedProvider()
                                val heroScale = MediaDetailHeroMotion.scrollUpScale(
                                    scrollUpPx = sPx,
                                    heroHeightPx = heroHeightPx,
                                    reduceMotion = reduceMotion,
                                )
                                scaleX = heroScale
                                scaleY = heroScale
                                transformOrigin = TransformOrigin(0.5f, 0.38f)
                                if (!reduceMotion && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                    val blurRadius = easedVal * maxBlurPx
                                    renderEffect = if (blurRadius >= 0.5f) {
                                        AndroidRenderEffect.createBlurEffect(
                                            blurRadius,
                                            blurRadius,
                                            AndroidShader.TileMode.CLAMP,
                                        ).asComposeRenderEffect()
                                    } else {
                                        null
                                    }
                                }
                            },
                    ) {
                        // 1:1 复刻 iOS `NativeDiscoverHeroBackdropStrip`：
                        // 仅绘制当前页及左右相邻 1 张背景图，在绘制阶段按连续页偏置实时平移，跟手零延迟。
                        val activeCenter = pagerState.currentPage
                        heroItems.forEachIndexed { idx, heroItem ->
                            if (kotlin.math.abs(idx - activeCenter) <= 1) {
                                val backdropUrl = heroItem.backdropPath?.takeIf { it.isNotBlank() }
                                    ?: heroItem.posterPath?.takeIf { it.isNotBlank() }
                                Box(
                                    modifier = Modifier
                                        .fillMaxSize()
                                        .graphicsLayer {
                                            val continuousPos = pagerState.currentPage + pagerState.currentPageOffsetFraction
                                            val delta = idx - continuousPos
                                            translationX = delta * size.width
                                        },
                                ) {
                                    if (!backdropUrl.isNullOrBlank()) {
                                        AsyncImage(
                                            model = backdropUrl,
                                            contentDescription = heroItem.title,
                                            contentScale = ContentScale.Crop,
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                    } else {
                                        Box(
                                            modifier = Modifier
                                                .fillMaxSize()
                                                .background(
                                                    Brush.verticalGradient(
                                                        if (colors.isDark) {
                                                            listOf(Color(0xFF4B3D6B), Color(0xFF2F2342), Color(0xFF241D34))
                                                        } else {
                                                            listOf(
                                                                colors.accent.copy(alpha = 0.24f),
                                                                colors.surfaceContainerHigh,
                                                                fadeBase,
                                                            )
                                                        },
                                                    ),
                                                ),
                                        )
                                    }
                                }
                            }
                        }
                    }
                    // 顶部状态栏柔光保护暗角（statusBar + 56dp），避免浅色模式或亮海报吞噬状态栏图标
                    val statusBarTop = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(statusBarTop + 56.dp)
                            .align(Alignment.TopCenter)
                            .background(
                                Brush.verticalGradient(
                                    0.0f to Color.Black.copy(alpha = if (colors.isDark) 0.44f else 0.30f),
                                    0.58f to Color.Black.copy(alpha = if (colors.isDark) 0.18f else 0.12f),
                                    1.0f to Color.Transparent,
                                ),
                            ),
                    )
                    // 底部多段平滑融底
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                Brush.verticalGradient(
                                    0.0f to Color.Transparent,
                                    0.36f to Color.Transparent,
                                    0.64f to fadeBase.copy(alpha = if (colors.isDark) 0.45f else 0.56f),
                                    0.86f to fadeBase.copy(alpha = if (colors.isDark) 0.86f else 0.92f),
                                    1.0f to fadeBase,
                                ),
                            ),
                    )
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer {
                                val easedVal = easedProvider()
                                alpha = easedVal * (if (colors.isDark) 0.22f else 0.32f)
                            }
                            .background(if (colors.isDark) Color.Black else fadeBase),
                    )
                }
            }

            // 2. 前景滚动内容层（支持 Android 原生下拉刷新 PullToRefreshBox）
            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = refreshDiscover,
                modifier = Modifier.fillMaxSize(),
            ) {
                val showInitialSkeleton = isInitialLoading &&
                    heroItems.isEmpty() &&
                    movies.isEmpty() &&
                    tvs.isEmpty() &&
                    continueItems.isEmpty() &&
                    latestItems.isEmpty()
                if (showInitialSkeleton) {
                    NativeDiscoverSkeleton()
                } else {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(bottom = bottomOverlayInset + 20.dp),
                    verticalArrangement = Arrangement.spacedBy(if (compactHeight) 16.dp else 22.dp),
                ) {
                    // 1. 前景主视觉轮播（始终作为 index 0 顶部锚点，避免异步模块加载后列表自动跳滚）
                    item(key = "discover_hero") {
                        if (heroItems.isNotEmpty()) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(heroHeight),
                            ) {
                                HorizontalPager(state = pagerState, modifier = Modifier.fillMaxSize()) { idx ->
                                    val item = heroItems[idx]
                                    val logoUrl = item.logoPath ?: heroLogos[item.resolvedId]
                                    val (heroZoomTrackModifier, captureHeroZoomSource) = rememberMediaZoomSourceTracker(cornerRadius = 0.dp)
                                    Box(
                                        modifier = Modifier
                                            .fillMaxSize()
                                            .then(heroZoomTrackModifier)
                                            .clickable {
                                                captureHeroZoomSource()
                                                onOpenMedia(item)
                                            },
                                    ) {
                                        Column(
                                            modifier = Modifier
                                                .align(Alignment.BottomCenter)
                                                .fillMaxWidth()
                                                .widthIn(max = 680.dp)
                                                .padding(horizontal = margin, vertical = if (compactHeight) 14.dp else 28.dp),
                                            horizontalAlignment = Alignment.CenterHorizontally,
                                        ) {
                                            var logoReady by remember(logoUrl) { mutableStateOf(false) }
                                            Box(
                                                modifier = Modifier.fillMaxWidth(),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                if (!logoReady) {
                                                    val trimmedTitle = item.title.trim()
                                                    val isWideHero = contentWidthDp >= 740
                                                    val posterFontSize = when {
                                                        compactHeight && trimmedTitle.length <= 4 -> 30.sp
                                                        compactHeight && trimmedTitle.length <= 8 -> 26.sp
                                                        compactHeight -> 22.sp
                                                        isWideHero && trimmedTitle.length <= 4 -> 46.sp
                                                        isWideHero && trimmedTitle.length <= 8 -> 40.sp
                                                        isWideHero -> 34.sp
                                                        trimmedTitle.length <= 4 -> 40.sp
                                                        trimmedTitle.length <= 8 -> 34.sp
                                                        else -> 28.sp
                                                    }
                                                    Text(
                                                        text = trimmedTitle,
                                                        style = TextStyle(
                                                            color = if (colors.isDark) Color.White else colors.textPrimary,
                                                            fontFamily = FontFamily.Serif,
                                                            fontSize = posterFontSize,
                                                            fontWeight = FontWeight.ExtraBold,
                                                            letterSpacing = if (trimmedTitle.length <= 6) 2.5.sp else 0.8.sp,
                                                            lineHeight = posterFontSize * 1.15f,
                                                            shadow = if (colors.isDark) {
                                                                Shadow(
                                                                    color = Color.Black.copy(alpha = 0.58f),
                                                                    offset = Offset(0f, 3f),
                                                                    blurRadius = 14f,
                                                                )
                                                            } else {
                                                                Shadow(
                                                                    color = Color.White.copy(alpha = 0.78f),
                                                                    offset = Offset(0f, 1.5f),
                                                                    blurRadius = 10f,
                                                                )
                                                            },
                                                        ),
                                                        textAlign = TextAlign.Center,
                                                        maxLines = if (compactHeight) 1 else 2,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                }
                                                if (!logoUrl.isNullOrBlank()) {
                                                    AsyncImage(
                                                        model = logoUrl,
                                                        contentDescription = item.title,
                                                        contentScale = ContentScale.Fit,
                                                        onSuccess = { logoReady = true },
                                                        modifier = Modifier
                                                            .widthIn(max = if (compactHeight) 220.dp else 278.dp)
                                                            .fillMaxWidth(0.76f)
                                                            .height(if (compactHeight) 48.dp else 76.dp)
                                                            .then(
                                                                if (!colors.isDark && logoReady) {
                                                                    Modifier.drawBehind {
                                                                        val r = maxOf(size.width, size.height) * 0.62f
                                                                        drawRect(
                                                                            brush = Brush.radialGradient(
                                                                                colors = listOf(
                                                                                    Color.Black.copy(alpha = 0.34f),
                                                                                    Color.Black.copy(alpha = 0.14f),
                                                                                    Color.Transparent,
                                                                                ),
                                                                                center = center,
                                                                                radius = r.coerceAtLeast(1f),
                                                                            ),
                                                                        )
                                                                    }
                                                                } else {
                                                                    Modifier
                                                                },
                                                            ),
                                                    )
                                                }
                                            }
                                            Spacer(Modifier.height(if (compactHeight) 4.dp else 8.dp))
                                            Text(
                                                text = listOfNotNull(
                                                    item.genres.take(3).joinToString(" ").ifBlank { item.type },
                                                    item.releaseDate?.takeIf { it.isNotBlank() } ?: item.year.ifBlank { null },
                                                ).joinToString(" · "),
                                                color = if (colors.isDark) Color.White.copy(alpha = 0.90f) else colors.textPrimary.copy(alpha = 0.85f),
                                                fontSize = if (compactHeight) 12.sp else 13.sp,
                                                fontWeight = FontWeight.Medium,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                            if (item.overview.isNotBlank()) {
                                                Spacer(Modifier.height(if (compactHeight) 3.dp else 6.dp))
                                                Text(
                                                    text = item.overview,
                                                    color = if (colors.isDark) Color.White.copy(alpha = 0.78f) else colors.textSecondary,
                                                    fontSize = 12.sp,
                                                    maxLines = if (compactHeight) 1 else 2,
                                                    overflow = TextOverflow.Ellipsis,
                                                    textAlign = TextAlign.Center,
                                                    lineHeight = 18.sp,
                                                    modifier = Modifier.widthIn(max = 580.dp),
                                                )
                                            }
                                            Spacer(Modifier.height(if (compactHeight) 6.dp else 12.dp))
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                val resolvedHeroBadges = heroRatings[item.resolvedId]
                                                    ?.takeIf { it.isNotEmpty() }
                                                    ?: repository.seedRatingsForCard(item)
                                                if (resolvedHeroBadges.isNotEmpty()) {
                                                    MultiSourceRatingsRow(
                                                        badges = resolvedHeroBadges.map { it.source to it.label },
                                                        isDark = colors.isDark,
                                                        compact = compactHeight,
                                                    )
                                                } else {
                                                    Icon(
                                                        Icons.Rounded.Star,
                                                        contentDescription = null,
                                                        tint = Color(0xFFF5C518),
                                                        modifier = Modifier.size(14.dp),
                                                    )
                                                    Text(
                                                        text = moviePilotText("查看详情"),
                                                        color = if (colors.isDark) Color.White.copy(alpha = 0.92f) else colors.textPrimary,
                                                        fontSize = 13.sp,
                                                        fontWeight = FontWeight.SemiBold,
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }

                                // 均等圆点指示器（与 iOS 一致，仅在多张 Hero 时展示）
                                if (heroItems.size > 1) {
                                    Row(
                                        modifier = Modifier
                                            .align(Alignment.BottomCenter)
                                            .padding(bottom = 8.dp),
                                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        val continuousPage = (pagerState.currentPage + pagerState.currentPageOffsetFraction)
                                            .coerceIn(0f, (heroItems.size - 1).coerceAtLeast(0).toFloat())
                                        repeat(heroItems.size) { i ->
                                            val activeFraction = (1f - kotlin.math.abs(continuousPage - i)).coerceIn(0f, 1f)
                                            val dotSize = (5.5f + 1.0f * activeFraction).dp
                                            val dotColor = if (colors.isDark) Color.White else colors.textPrimary
                                            Box(
                                                modifier = Modifier
                                                    .size(dotSize)
                                                    .clip(CircleShape)
                                                    .background(dotColor.copy(alpha = 0.30f + 0.65f * activeFraction)),
                                            )
                                        }
                                    }
                                }
                            }
                        } else {
                            Spacer(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(if (compactHeight) 56.dp else 72.dp),
                            )
                        }
                    }

                    // 按用户编排顺序渲染全部 10 大发现模块
                    modules.filter { it.enabled && (musicFeatureEnabled || it.id != "douban_music") && repository.allowsMediaType(it.subtitle) }.forEach { mod ->
                        when (mod.id) {
                            "continue" -> if (canBrowse && visibleContinueItems.isNotEmpty()) {
                                item(key = "mod_continue") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("继续观看"),
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                                        ) {
                                            items(visibleContinueItems, key = { "cw_${it.server}_${it.id}_${it.title}" }, contentType = { "continue_card" }) { cw ->
                                                val (cwZoomTrackModifier, captureCwZoomSource) = rememberMediaZoomSourceTracker(cornerRadius = 16.dp)
                                                val cwKey = continueBlurayKey(cw)
                                                // 卡片进入可视区后按需探测一次蓝光，命中才显示角标。
                                                LaunchedEffect(cwKey) {
                                                    if (!BlurayNative.available) return@LaunchedEffect
                                                    if (cwKey in blurayProbedKeys || blurayPresence.containsKey(cwKey)) return@LaunchedEffect
                                                    if (!isMovieContinue(cw) || cw.id.isBlank() || cw.server.isBlank()) return@LaunchedEffect
                                                    blurayProbedKeys += cwKey
                                                    val manifest = repository.fetchVideoStreamInfo(cw.id, cw.server) ?: return@LaunchedEffect
                                                    val probed = BlurayProbe.probe(cw.id, manifest) ?: return@LaunchedEffect
                                                    if (probed.isBluray && BlurayNative.supportsMenu(probed.isIso)) blurayPresence[cwKey] = probed
                                                }
                                                var cwMenuExpanded by remember(cw.id, cw.server) { mutableStateOf(false) }
                                                val cwFavorited = cw.favorite == true || "${cw.server}::${cw.id}" in favoriteKeySet
                                                Box(modifier = Modifier.width(landscapeCardWidth)) {
                                                Column(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .combinedClickable(
                                                            onClick = {
                                                            captureCwZoomSource()
                                                            scope.launch {
                                                                val targetId = cw.id.takeIf { it.isNotBlank() }
                                                                val (manifest, siblingBundle) = if (targetId != null) {
                                                                    coroutineScope {
                                                                        val manifestDeferred = async {
                                                                            repository.fetchVideoStreamInfo(targetId, cw.server)
                                                                        }
                                                                        val siblingDeferred = async {
                                                                            runCatching {
                                                                                repository.fetchSiblingEpisodesForPlayback(targetId, cw.server)
                                                                            }.getOrNull()
                                                                        }
                                                                        manifestDeferred.await() to siblingDeferred.await()
                                                                    }
                                                                } else {
                                                                    null to null
                                                                }
                                                                if (manifest != null) {
                                                                    val probed = blurayPresence[cwKey] ?: if (BlurayNative.available && isMovieContinue(cw)) {
                                                                        BlurayProbe.probe(manifest.itemId, manifest)?.also { result ->
                                                                            blurayProbedKeys += cwKey
                                                                            if (result.isBluray && BlurayNative.supportsMenu(result.isIso)) blurayPresence[cwKey] = result
                                                                        }
                                                                    } else {
                                                                        null
                                                                    }
                                                                    val reachable = if (probed?.isBluray == true && BlurayNative.supportsMenu(probed.isIso) && !probed.path.isNullOrBlank()) {
                                                                        runCatching {
                                                                            withTimeoutOrNull(5_000L) {
                                                                                probeBlurayReachable(probed.path.orEmpty())
                                                                            } ?: false
                                                                        }.getOrDefault(false)
                                                                    } else {
                                                                        false
                                                                    }
                                                                    if (probed?.isBluray == true && reachable) {
                                                                        // 弹窗用竖版海报：继续观看接口给的是横版背景，这里按需补一次条目详情。
                                                                        val posterUrl = runCatching {
                                                                            repository.fetchMediaServerItemDetail(
                                                                                itemId = cw.id,
                                                                                server = cw.server,
                                                                                enrichMetadata = false,
                                                                            )?.poster
                                                                        }.getOrNull()?.takeIf { it.isNotBlank() }
                                                                        pendingBlurayContinue = PendingBlurayContinue(
                                                                            cw,
                                                                            manifest,
                                                                            siblingBundle,
                                                                            probed,
                                                                            posterUrl,
                                                                        )
                                                                    } else {
                                                                        if (probed?.isBluray == true) {
                                                                            snackbar?.showSnackbar(discUnavailable)
                                                                        }
                                                                        playContinue(cw, manifest, siblingBundle)
                                                                    }
                                                                } else {
                                                                    captureCwZoomSource()
                                                                    onOpenMedia(
                                                                        MediaCardItem(
                                                                            title = cw.title,
                                                                            type = cw.type,
                                                                            posterPath = cw.image,
                                                                            backdropPath = cw.image,
                                                                            serverItemId = cw.id.takeIf { it.isNotBlank() },
                                                                            serverName = cw.server.takeIf { it.isNotBlank() },
                                                                            serverType = cw.serverType.takeIf { it.isNotBlank() },
                                                                            inLibrary = true,
                                                                        ),
                                                                    )
                                                                }
                                                            }
                                                            },
                                                            onLongClick = {
                                                                if (cw.id.isNotBlank() && cw.server.isNotBlank()) {
                                                                    discoverHaptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                                                                    cwMenuExpanded = true
                                                                }
                                                            },
                                                        ),
                                                ) {
                                                    Box(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .aspectRatio(16f / 9f)
                                                            .then(cwZoomTrackModifier)
                                                            .clip(RoundedCornerShape(16.dp))
                                                            .background(Brush.linearGradient(listOf(Color(0xFF473766), Color(0xFF282038))))
                                                            .border(0.7.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(16.dp)),
                                                    ) {
                                                        if (!cw.image.isNullOrBlank()) {
                                                            AsyncImage(
                                                                model = cw.image,
                                                                contentDescription = cw.title,
                                                                contentScale = ContentScale.Crop,
                                                                modifier = Modifier.fillMaxSize(),
                                                            )
                                                        }
                                                        Box(
                                                            modifier = Modifier
                                                                .fillMaxSize()
                                                                .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.65f)))),
                                                        )
                                                        if (cw.server.isNotBlank()) {
                                                            Row(
                                                                modifier = Modifier
                                                                    .align(Alignment.TopStart)
                                                                    .padding(8.dp)
                                                                    .clip(CircleShape)
                                                                    .background(Color.Black.copy(alpha = 0.56f))
                                                                    .padding(horizontal = 6.dp, vertical = 3.dp),
                                                                verticalAlignment = Alignment.CenterVertically,
                                                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                                                            ) {
                                                                NativeEntityLogo(
                                                                    kind = "mediaserver",
                                                                    value = cw.serverType.ifBlank { cw.server },
                                                                    size = 15.dp,
                                                                    cornerRadius = 4.dp,
                                                                )
                                                                Text(
                                                                    mediaLibraryServerLabel(cw.server, moviePilotText("本地")),
                                                                    color = Color.White,
                                                                    fontSize = 10.sp,
                                                                    fontWeight = FontWeight.SemiBold,
                                                                )
                                                            }
                                                        }
                                                        if (blurayPresence.containsKey(cwKey)) {
                                                            Row(
                                                                modifier = Modifier
                                                                    .align(Alignment.TopEnd)
                                                                    .padding(8.dp)
                                                                    .clip(CircleShape)
                                                                    .background(Color.Black.copy(alpha = 0.56f))
                                                                    .padding(5.dp),
                                                                verticalAlignment = Alignment.CenterVertically,
                                                            ) {
                                                                Icon(
                                                                    Icons.Rounded.Album,
                                                                    contentDescription = moviePilotText("蓝光原盘"),
                                                                    tint = colors.accent,
                                                                    modifier = Modifier.size(13.dp),
                                                                )
                                                            }
                                                        }
                                                        Column(
                                                            modifier = Modifier
                                                                .align(Alignment.BottomStart)
                                                                .fillMaxWidth()
                                                                .padding(10.dp),
                                                        ) {
                                                            Text(moviePilotText("看到 %d%%", cw.percent), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                                                            Spacer(Modifier.height(4.dp))
                                                            Box(
                                                                modifier = Modifier
                                                                    .fillMaxWidth()
                                                                    .height(3.5.dp)
                                                                    .clip(CircleShape)
                                                                    .background(Color.White.copy(alpha = 0.25f)),
                                                            ) {
                                                                Box(
                                                                    modifier = Modifier
                                                                        .fillMaxWidth((cw.percent / 100f).coerceIn(0.05f, 1f))
                                                                        .height(3.5.dp)
                                                                        .clip(CircleShape)
                                                                        .background(Color.White),
                                                                )
                                                            }
                                                        }
                                                    }
                                                    Spacer(Modifier.height(7.dp))
                                                    Text(cw.title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                    if (cw.subtitle.isNotBlank()) {
                                                        Text(cw.subtitle, color = colors.textMuted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                    }
                                                }
                                                DropdownMenu(
                                                    expanded = cwMenuExpanded,
                                                    onDismissRequest = { cwMenuExpanded = false },
                                                ) {
                                                    MediaServerCardQuickMenu(
                                                        server = cw.server,
                                                        itemId = cw.id,
                                                        title = cw.title,
                                                        isFavorited = cwFavorited,
                                                        isWatched = cw.played == true,
                                                        serverType = cw.serverType,
                                                        mediaType = cw.type,
                                                        link = cw.link,
                                                        dismiss = { cwMenuExpanded = false },
                                                    )
                                                }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            "movies" -> if (movies.isNotEmpty()) {
                                item(key = "mod_movies") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("热门电影"),
                                            onClickMore = { onOpenExplore("tmdb_movies") },
                                            showSeeAllText = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(movies, key = { "mv_${it.resolvedId}_${it.title}" }, contentType = { "poster" }) { item ->
                                                NativePosterCard(
                                                    title = item.title,
                                                    year = item.year,
                                                    posterUrl = item.posterPath,
                                                    voteAverage = item.voteAverage,
                                                    inLibrary = item.inLibrary,
                                                    onClick = { onOpenMedia(item) },
                                                    contextMenuContent = { dismiss -> PosterQuickMenu(item, dismiss) },
                                                    modifier = Modifier.width(posterWidth),
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            "tvs" -> if (tvs.isNotEmpty()) {
                                item(key = "mod_tvs") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("热门剧集"),
                                            onClickMore = { onOpenExplore("tmdb_tvs") },
                                            showSeeAllText = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(tvs, key = { "tv_${it.resolvedId}_${it.title}" }, contentType = { "poster" }) { item ->
                                                NativePosterCard(
                                                    title = item.title,
                                                    year = item.year,
                                                    posterUrl = item.posterPath,
                                                    voteAverage = item.voteAverage,
                                                    inLibrary = item.inLibrary,
                                                    onClick = { onOpenMedia(item) },
                                                    contextMenuContent = { dismiss -> PosterQuickMenu(item, dismiss) },
                                                    modifier = Modifier.width(posterWidth),
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            "trending" -> if (trending.isNotEmpty()) {
                                item(key = "mod_trending") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("本周趋势"),
                                            onClickMore = { onOpenExplore("tmdb_movies") },
                                            showSeeAllText = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(trending, key = { "tr_${it.resolvedId}" }) { item ->
                                                val (trZoomTrackModifier, captureTrZoomSource) = rememberMediaZoomSourceTracker(cornerRadius = 15.dp)
                                                var trMenuOpen by remember(item.resolvedId) { mutableStateOf(false) }
                                                Box(modifier = Modifier.width(landscapeCardWidth)) {
                                                    Column(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .combinedClickable(
                                                                onClick = {
                                                                    captureTrZoomSource()
                                                                    onOpenMedia(item)
                                                                },
                                                                onLongClick = {
                                                                    discoverHaptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                                                                    trMenuOpen = true
                                                                },
                                                            ),
                                                        verticalArrangement = Arrangement.spacedBy(6.dp),
                                                    ) {
                                                        Box(
                                                            modifier = Modifier
                                                                .fillMaxWidth()
                                                                .aspectRatio(16f / 9f)
                                                                .then(trZoomTrackModifier)
                                                                .clip(RoundedCornerShape(15.dp))
                                                                .background(colors.surfaceContainerHigh)
                                                                .border(0.6.dp, colors.textPrimary.copy(alpha = 0.12f), RoundedCornerShape(15.dp)),
                                                        ) {
                                                            val img = item.backdropPath ?: item.posterPath
                                                            if (!img.isNullOrBlank()) {
                                                                AsyncImage(
                                                                    model = img,
                                                                    contentDescription = item.title,
                                                                    contentScale = ContentScale.Crop,
                                                                    modifier = Modifier.fillMaxSize(),
                                                                )
                                                            }
                                                            if (item.inLibrary) {
                                                                Box(
                                                                    modifier = Modifier
                                                                        .align(Alignment.TopEnd)
                                                                        .padding(8.dp)
                                                                        .size(21.dp)
                                                                        .clip(CircleShape)
                                                                        .background(Color(0xFF2CC856))
                                                                        .border(1.4.dp, Color.White.copy(alpha = 0.92f), CircleShape),
                                                                    contentAlignment = Alignment.Center,
                                                                ) {
                                                                    Icon(
                                                                        imageVector = Icons.Rounded.Check,
                                                                        contentDescription = moviePilotText("已入库"),
                                                                        tint = Color.White,
                                                                        modifier = Modifier.size(13.dp),
                                                                    )
                                                                }
                                                            }
                                                        }
                                                        Text(item.title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                        val sub = listOfNotNull(item.year.takeIf { it.isNotBlank() }, item.type.takeIf { it.isNotBlank() }).joinToString(" · ")
                                                        if (sub.isNotBlank()) {
                                                            Text(sub, color = colors.textMuted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                        }
                                                    }
                                                    DropdownMenu(expanded = trMenuOpen, onDismissRequest = { trMenuOpen = false }) {
                                                        PosterQuickMenu(item) { trMenuOpen = false }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            "douban_music" -> if (musicAlbums.isNotEmpty()) {
                                item(key = "mod_music") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("热门音乐"),
                                            onClickMore = { onOpenExplore("music") },
                                            showSeeAllText = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(musicAlbumItems, key = { it.key }) { entry ->
                                                val album = entry.album
                                                val side = (posterWidth + 14.dp).coerceAtLeast(122.dp)
                                                Column(
                                                    modifier = Modifier
                                                        .width(side)
                                                        .clickable {
                                                            if (onOpenMusicAlbum != null) onOpenMusicAlbum(album) else selectedAlbum = album
                                                        },
                                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                                ) {
                                                    Box(
                                                        modifier = Modifier
                                                            .size(side)
                                                            .clip(RoundedCornerShape(14.dp))
                                                            .background(colors.surfaceContainerHigh)
                                                            .border(0.6.dp, colors.textPrimary.copy(alpha = 0.10f), RoundedCornerShape(14.dp)),
                                                        contentAlignment = Alignment.Center,
                                                    ) {
                                                        if (!album.coverUrl.isNullOrBlank()) {
                                                            AsyncImage(
                                                                model = album.coverUrl,
                                                                contentDescription = album.title,
                                                                contentScale = ContentScale.Crop,
                                                                modifier = Modifier.fillMaxSize(),
                                                            )
                                                        } else {
                                                            Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(28.dp))
                                                        }
                                                    }
                                                    Text(album.title, color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                    val caption = listOfNotNull(album.artist.takeIf { it.isNotBlank() }, album.year.takeIf { it.isNotBlank() }).joinToString(" · ")
                                                    if (caption.isNotBlank()) {
                                                        Text(caption, color = colors.textMuted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            "douban_showing" -> if (doubanShowing.isNotEmpty()) {
                                item(key = "mod_douban_showing") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("豆瓣热映"),
                                            onClickMore = { onOpenExplore("douban_movies") },
                                            showSeeAllText = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(doubanShowing, key = { "dbs_${it.resolvedId}_${it.title}" }, contentType = { "poster" }) { item ->
                                                NativePosterCard(
                                                    title = item.title,
                                                    year = item.year,
                                                    posterUrl = item.posterPath,
                                                    voteAverage = item.voteAverage,
                                                    inLibrary = item.inLibrary,
                                                    onClick = { onOpenMedia(item) },
                                                    contextMenuContent = { dismiss -> PosterQuickMenu(item, dismiss) },
                                                    modifier = Modifier.width(posterWidth),
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            "douban_top250" -> if (doubanTop250.isNotEmpty()) {
                                item(key = "mod_douban_top250") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("豆瓣 Top250"),
                                            onClickMore = { onOpenExplore("douban_movies") },
                                            showSeeAllText = false,
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(doubanTop250, key = { "dbt_${it.resolvedId}_${it.title}" }, contentType = { "poster" }) { item ->
                                                NativePosterCard(
                                                    title = item.title,
                                                    year = item.year,
                                                    posterUrl = item.posterPath,
                                                    voteAverage = item.voteAverage,
                                                    inLibrary = item.inLibrary,
                                                    onClick = { onOpenMedia(item) },
                                                    contextMenuContent = { dismiss -> PosterQuickMenu(item, dismiss) },
                                                    modifier = Modifier.width(posterWidth),
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            "latest" -> if (canBrowse && visibleLatestItems.isNotEmpty()) {
                                item(key = "mod_latest") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("最新入库"),
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(visibleLatestItems, key = { "lat_${it.serverName}_${it.serverItemId}_${it.resolvedId}_${it.title}" }, contentType = { "poster" }) { item ->
                                                val itemSrv = item.serverName.orEmpty()
                                                val itemId = item.serverItemId ?: item.mediaId.orEmpty()
                                                val itemFav = item.favorite == true || "$itemSrv::$itemId" in favoriteKeySet
                                                NativePosterCard(
                                                    title = item.title,
                                                    year = item.year,
                                                    posterUrl = item.posterPath,
                                                    voteAverage = 0.0,
                                                    unplayedCount = item.unplayedEpisodeCount,
                                                    watched = item.showsWatchedBadge,
                                                    onClick = { onOpenMedia(item) },
                                                    contextMenuContent = if (itemSrv.isNotBlank() && itemId.isNotBlank()) {
                                                        { dismiss ->
                                                            MediaServerCardQuickMenu(
                                                                server = itemSrv,
                                                                itemId = itemId,
                                                                title = item.title,
                                                                isFavorited = itemFav,
                                                                isWatched = item.showsWatchedBadge || item.played == true,
                                                                serverType = item.serverType,
                                                                itemType = item.serverItemType,
                                                                mediaType = item.type,
                                                                year = item.year,
                                                                dismiss = dismiss,
                                                            )
                                                        }
                                                    } else null,
                                                    modifier = Modifier.width(posterWidth),
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            "favorites" -> if (canBrowse && visibleFavoriteItems.isNotEmpty()) {
                                item(key = "mod_favorites") {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        NativeSectionHeader(
                                            title = moviePilotText("我的收藏"),
                                            onClickMore = { onOpenExplore("favorites") },
                                            modifier = Modifier.padding(horizontal = margin),
                                        )
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            items(visibleFavoriteItems, key = { "fav_${it.serverName}_${it.serverItemId}_${it.resolvedId}_${it.title}" }, contentType = { "poster" }) { item ->
                                                val itemSrv = item.serverName.orEmpty()
                                                val itemId = item.serverItemId ?: item.mediaId.orEmpty()
                                                NativePosterCard(
                                                    title = item.title,
                                                    year = item.year,
                                                    posterUrl = item.posterPath,
                                                    voteAverage = 0.0,
                                                    unplayedCount = item.unplayedEpisodeCount,
                                                    watched = item.showsWatchedBadge,
                                                    onClick = { onOpenMedia(item) },
                                                    contextMenuContent = if (itemSrv.isNotBlank() && itemId.isNotBlank()) {
                                                        { dismiss ->
                                                            MediaServerCardQuickMenu(
                                                                server = itemSrv,
                                                                itemId = itemId,
                                                                title = item.title,
                                                                isFavorited = true,
                                                                isWatched = item.showsWatchedBadge || item.played == true,
                                                                serverType = item.serverType,
                                                                itemType = item.serverItemType,
                                                                mediaType = item.type,
                                                                year = item.year,
                                                                dismiss = dismiss,
                                                            )
                                                        }
                                                    } else null,
                                                    modifier = Modifier.width(posterWidth),
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            "libraries" -> if (canBrowse && filteredLibraries.isNotEmpty()) {
                                item(key = "mod_libraries") {
                                    val firstLib = filteredLibraries.first()
                                    val showingAllServers = activeLibrarySource.isEmpty() && librarySources.size > 1
                                    var serverMenuExpanded by remember { mutableStateOf(false) }
                                    fun resolveSourceType(server: String): String =
                                        visibleMediaLibraries.firstOrNull { it.server == server }
                                            ?.serverType?.ifBlank { server } ?: server
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        if (librarySources.size > 1) {
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .padding(horizontal = margin)
                                                    .heightIn(min = 44.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                            ) {
                                                Text(
                                                    text = moviePilotText("我的媒体库"),
                                                    color = colors.textPrimary,
                                                    style = androidx.compose.material3.MaterialTheme.typography.titleLarge,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f, fill = false),
                                                )
                                                Box {
                                                    Row(
                                                        modifier = Modifier
                                                            .clip(CircleShape)
                                                            .background(colors.surfaceContainerHigh)
                                                            .border(0.7.dp, colors.chipBorder, CircleShape)
                                                            .clickable { serverMenuExpanded = true }
                                                            .padding(horizontal = 11.dp, vertical = 6.dp),
                                                        verticalAlignment = Alignment.CenterVertically,
                                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                    ) {
                                                        if (showingAllServers) {
                                                            Icon(
                                                                imageVector = Icons.Rounded.Dns,
                                                                contentDescription = moviePilotText("媒体服务器"),
                                                                tint = colors.textSecondary,
                                                                modifier = Modifier.size(15.dp),
                                                            )
                                                        } else {
                                                            NativeEntityLogo(
                                                                kind = "mediaserver",
                                                                value = resolveSourceType(activeLibrarySource),
                                                                size = 16.dp,
                                                                cornerRadius = 4.dp,
                                                            )
                                                        }
                                                        Text(
                                                            text = if (showingAllServers) moviePilotText("全部")
                                                            else mediaLibraryServerLabel(activeLibrarySource, moviePilotText("本地")),
                                                            color = colors.textPrimary,
                                                            fontSize = 13.sp,
                                                            fontWeight = FontWeight.SemiBold,
                                                            maxLines = 1,
                                                        )
                                                        Icon(
                                                            imageVector = Icons.Rounded.KeyboardArrowDown,
                                                            contentDescription = moviePilotText("切换媒体服务器"),
                                                            tint = colors.textSecondary,
                                                            modifier = Modifier.size(16.dp),
                                                        )
                                                    }
                                                    DropdownMenu(
                                                        expanded = serverMenuExpanded,
                                                        onDismissRequest = { serverMenuExpanded = false },
                                                    ) {
                                                        (listOf("") + librarySources).forEach { server ->
                                                            val selected = server == activeLibrarySource
                                                            DropdownMenuItem(
                                                                text = {
                                                                    Text(
                                                                        text = if (server.isEmpty()) moviePilotText("全部")
                                                                        else mediaLibraryServerLabel(server, moviePilotText("本地")),
                                                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                                                    )
                                                                },
                                                                leadingIcon = {
                                                                    if (server.isEmpty()) {
                                                                        Icon(
                                                                            imageVector = Icons.Rounded.Dns,
                                                                            contentDescription = null,
                                                                            tint = colors.textSecondary,
                                                                            modifier = Modifier.size(18.dp),
                                                                        )
                                                                    } else {
                                                                        NativeEntityLogo(
                                                                            kind = "mediaserver",
                                                                            value = resolveSourceType(server),
                                                                            size = 20.dp,
                                                                            cornerRadius = 5.dp,
                                                                        )
                                                                    }
                                                                },
                                                                trailingIcon = if (selected) {
                                                                    {
                                                                        Icon(
                                                                            imageVector = Icons.Rounded.Check,
                                                                            contentDescription = null,
                                                                            tint = colors.accent,
                                                                            modifier = Modifier.size(17.dp),
                                                                        )
                                                                    }
                                                                } else null,
                                                                onClick = {
                                                                    serverMenuExpanded = false
                                                                    librarySource = server
                                                                    libraryPreferences.saveSelection(librarySourceKey, server)
                                                                },
                                                            )
                                                        }
                                                    }
                                                }
                                            }
                                        } else {
                                            NativeSectionHeader(
                                                title = moviePilotText("我的媒体库"),
                                                subtitle = mediaLibraryServerLabel(firstLib.server, moviePilotText("本地")),
                                                subtitleLeading = if (firstLib.server.isNotBlank()) {
                                                    {
                                                        NativeEntityLogo(
                                                            kind = "mediaserver",
                                                            value = firstLib.serverType.ifBlank { firstLib.server },
                                                            size = 16.dp,
                                                            cornerRadius = 4.dp,
                                                        )
                                                    }
                                                } else null,
                                                onClickMore = { onOpenMediaLibrary(firstLib) },
                                                modifier = Modifier.padding(horizontal = margin),
                                            )
                                        }
                                        LazyRow(
                                            contentPadding = PaddingValues(horizontal = margin),
                                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                                        ) {
                                            items(filteredLibraries, key = { it.server.length.toString() + ":" + it.server + it.id }) { lib ->
                                                var coverLoaded by remember(lib.imageUrl) { mutableStateOf(false) }
                                                // 纯净封面呈现（不叠标题遮罩避免挡住封面自带文字），左上角展示服务器品牌图标，右上角展示入库数量；与继续观看/本周趋势共用 16:9 尺寸。
                                                Box(
                                                    modifier = Modifier
                                                        .width(landscapeCardWidth)
                                                        .aspectRatio(16f / 9f)
                                                        .petCardEdge()
                                                        .clip(RoundedCornerShape(18.dp))
                                                        .background(colors.surfaceContainerHigh)
                                                        .border(0.7.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(18.dp))
                                                        .clickable { onOpenMediaLibrary(lib) },
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    // 加载中或失败时沿用无封面的品牌图标与库名，成功后再隐藏占位。
                                                    if (!coverLoaded) {
                                                        Column(
                                                            horizontalAlignment = Alignment.CenterHorizontally,
                                                            verticalArrangement = Arrangement.spacedBy(6.dp),
                                                        ) {
                                                            NativeEntityLogo(
                                                                kind = "mediaserver",
                                                                value = lib.serverType.ifBlank { lib.server },
                                                                size = 30.dp,
                                                                cornerRadius = 8.dp,
                                                            )
                                                            Text(
                                                                lib.name,
                                                                color = colors.textPrimary,
                                                                fontSize = 13.sp,
                                                                fontWeight = FontWeight.SemiBold,
                                                                maxLines = 1,
                                                                overflow = TextOverflow.Ellipsis,
                                                            )
                                                        }
                                                    }
                                                    if (!lib.imageUrl.isNullOrBlank()) {
                                                        AsyncImage(
                                                            model = lib.imageUrl,
                                                            contentDescription = lib.name,
                                                            contentScale = ContentScale.Crop,
                                                            modifier = Modifier.fillMaxSize(),
                                                            onLoading = { coverLoaded = false },
                                                            onSuccess = { coverLoaded = true },
                                                            onError = { coverLoaded = false },
                                                        )
                                                    }
                                                    val isLocalLib = lib.serverType.equals("local", ignoreCase = true) ||
                                                        lib.server == LOCAL_LIBRARY
                                                    if (isLocalLib && coverLoaded) {
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.BottomCenter)
                                                                .fillMaxWidth()
                                                                .background(
                                                                    Brush.verticalGradient(
                                                                        listOf(Color.Transparent, Color.Black.copy(alpha = 0.78f)),
                                                                    ),
                                                                )
                                                                .padding(horizontal = 12.dp, vertical = 9.dp),
                                                        ) {
                                                            Text(
                                                                text = lib.name,
                                                                color = Color.White,
                                                                fontSize = 14.sp,
                                                                fontWeight = FontWeight.Bold,
                                                                maxLines = 1,
                                                                overflow = TextOverflow.Ellipsis,
                                                            )
                                                        }
                                                    }
                                                    if (lib.server.isNotBlank()) {
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.TopStart)
                                                                .padding(8.dp)
                                                                .clip(RoundedCornerShape(7.dp))
                                                                .background(Color.Black.copy(alpha = 0.52f))
                                                                .padding(3.dp),
                                                        ) {
                                                            NativeEntityLogo(
                                                                kind = "mediaserver",
                                                                value = lib.serverType.ifBlank { lib.server },
                                                                size = 18.dp,
                                                                cornerRadius = 4.dp,
                                                            )
                                                        }
                                                    }
                                                    val count = lib.itemCount?.takeIf { it >= 0 }
                                                    if (count != null) {
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.TopEnd)
                                                                .padding(8.dp)
                                                                .clip(CircleShape)
                                                                .background(Color.Black.copy(alpha = 0.56f))
                                                                .border(0.6.dp, Color.White.copy(alpha = 0.24f), CircleShape)
                                                                .padding(horizontal = 8.dp, vertical = 3.dp),
                                                        ) {
                                                            Text(
                                                                text = String.format("%,d", count),
                                                                color = Color.White,
                                                                fontSize = 11.sp,
                                                                fontWeight = FontWeight.Bold,
                                                            )
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            "categories" -> {
                                item(key = "mod_categories") {
                                    val categoryEntries = listOf(
                                        Triple("TheMovieDB|${moviePilotText("电影")}", "tmdb_movies", movies.firstOrNull()?.posterPath),
                                        Triple("TheMovieDB|${moviePilotText("剧集")}", "tmdb_tvs", tvs.firstOrNull()?.posterPath),
                                        Triple(
                                            moviePilotText("豆瓣电影"),
                                            "douban_movies",
                                            doubanShowing.firstOrNull()?.posterPath
                                                ?: doubanTop250.firstOrNull()?.posterPath
                                                ?: movies.getOrNull(1)?.posterPath,
                                        ),
                                        Triple(moviePilotText("豆瓣剧集"), "douban_tvs", tvs.getOrNull(1)?.posterPath ?: movies.getOrNull(2)?.posterPath),
                                        Triple(moviePilotText("Bangumi 番剧"), "bangumi", tvs.getOrNull(2)?.posterPath ?: tvs.firstOrNull()?.posterPath),
                                        Triple(moviePilotText("音乐探索"), "music", musicAlbums.firstOrNull()?.coverUrl ?: movies.getOrNull(3)?.posterPath),
                                    ).filter { musicFeatureEnabled || it.second != "music" }
                                    Column(
                                        verticalArrangement = Arrangement.spacedBy(12.dp),
                                        modifier = Modifier.padding(horizontal = margin),
                                    ) {
                                        NativeSectionHeader(
                                            title = moviePilotText("分类浏览"),
                                            onClickMore = { onOpenExplore("tmdb_movies") },
                                            showSeeAllText = false,
                                        )
                                        categoryEntries.chunked(categoryCols).forEach { row ->
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                                            ) {
                                                row.forEach { (rawTitle, sourceKey, poster) ->
                                                    val parts = rawTitle.split("|", limit = 2)
                                                    CategoryPosterTile(
                                                        title = parts[0],
                                                        subtitle = parts.getOrNull(1),
                                                        sourceKey = sourceKey,
                                                        posterUrl = poster,
                                                        modifier = Modifier.weight(1f),
                                                        onClick = { onOpenExplore(sourceKey) },
                                                    )
                                                }
                                                repeat(categoryCols - row.size) {
                                                    Spacer(Modifier.weight(1f))
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            else -> if (mod.isPluginRecommend) {
                                val railList = pluginRailItems[mod.id].orEmpty()
                                if (railList.isNotEmpty()) {
                                    item(key = "mod_${mod.id}") {
                                        val exploreSpec = "$PLUGIN_RECOMMEND_PREFIX${mod.apiPath}|${mod.title}"
                                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                            NativeSectionHeader(
                                                title = mod.title,
                                                onClickMore = { onOpenExplore(exploreSpec) },
                                                showSeeAllText = false,
                                                modifier = Modifier.padding(horizontal = margin),
                                            )
                                            LazyRow(
                                                contentPadding = PaddingValues(horizontal = margin),
                                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                                            ) {
                                                items(railList, key = { "${mod.id}_${it.resolvedId}_${it.title}" }) { item ->
                                                    NativePosterCard(
                                                        title = item.title,
                                                        year = item.year,
                                                        posterUrl = item.posterPath,
                                                        voteAverage = item.voteAverage,
                                                        inLibrary = item.inLibrary,
                                                        onClick = { onOpenMedia(item) },
                                                        contextMenuContent = { dismiss -> PosterQuickMenu(item, dismiss) },
                                                        modifier = Modifier.width(posterWidth),
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 7. 底部自定义发现模块入口（对齐 iOS discover-phase-4，不破坏顶部 Hero 构图）
                    item {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = margin, vertical = 4.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            CinematicGlassSurface(
                                shape = CircleShape,
                                blurRadiusDp = 18.dp,
                                modifier = Modifier.clickable { showModulesSheet = true },
                            ) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 18.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Icon(Icons.Rounded.Tune, contentDescription = null, tint = colors.textPrimary.copy(alpha = 0.85f), modifier = Modifier.size(16.dp))
                                    Text(moviePilotText("管理发现模块"), color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                }
                            }
                        }
                    }
                }
                }
            }
        }

        // 顶部状态栏渐进柔化罩（首屏 scroll=0 时 0% 透明保持海报无遮挡，上滚后仅在绘制层平滑浮现防止内容与状态栏重叠）
        NativeTopStatusBarProgressiveBlur(
            visibilityProgressProvider = easedProvider,
            extraHeight = 40.dp,
            modifier = Modifier.align(Alignment.TopCenter),
        )
        }
    }

    if (showModulesSheet) {
        NativeGlassSheet(onDismissRequest = { showModulesSheet = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column {
                        Text(moviePilotText("编辑发现模块"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text(moviePilotText("开关显隐并调整首页模块展示顺序"), color = colors.textSecondary, fontSize = 12.sp)
                    }
                    NativeAdaptivePill(
                        title = moviePilotText("恢复默认"),
                        selected = false,
                        onClick = {
                            val reset = mergeDiscoverModules(context, extraRecommendSources, forceResetDefaults = true, musicEnabled = musicFeatureEnabled)
                            modules.clear()
                            modules.addAll(reset)
                            savePersistedDiscoverModules(context, modules)
                        },
                    )
                }
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                ) {
                    items(modules.indices.filter { musicFeatureEnabled || (modules[it].id != "douban_music" && repository.allowsMediaType(modules[it].subtitle)) }, key = { modules[it].id }) { idx ->
                        val mod = modules[idx]
                        CinematicPanel(padding = 12.dp, showsShadow = false) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        if (mod.isPluginRecommend) mod.title else moviePilotText(mod.title),
                                        color = colors.textPrimary,
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (mod.isPluginRecommend) {
                                        Text(
                                            text = if (mod.subtitle.isNotBlank()) {
                                                moviePilotText("插件推荐 · %@", moviePilotText(mod.subtitle))
                                            } else moviePilotText("插件推荐榜单"),
                                            color = colors.textMuted,
                                            fontSize = 12.sp,
                                            maxLines = 1,
                                        )
                                    }
                                }
                                IconButton(
                                    onClick = {
                                        if (idx > 0) {
                                            val item = modules.removeAt(idx)
                                            modules.add(idx - 1, item)
                                            savePersistedDiscoverModules(context, modules)
                                        }
                                    },
                                    enabled = idx > 0,
                                    modifier = Modifier.size(44.dp),
                                ) {
                                    Icon(
                                        Icons.Rounded.ArrowUpward,
                                        contentDescription = moviePilotText("上移"),
                                        tint = if (idx > 0) colors.textSecondary else colors.textMuted.copy(alpha = 0.35f),
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                IconButton(
                                    onClick = {
                                        if (idx < modules.lastIndex) {
                                            val item = modules.removeAt(idx)
                                            modules.add(idx + 1, item)
                                            savePersistedDiscoverModules(context, modules)
                                        }
                                    },
                                    enabled = idx < modules.lastIndex,
                                    modifier = Modifier.size(44.dp),
                                ) {
                                    Icon(
                                        Icons.Rounded.ArrowDownward,
                                        contentDescription = moviePilotText("下移"),
                                        tint = if (idx < modules.lastIndex) colors.textSecondary else colors.textMuted.copy(alpha = 0.35f),
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                Switch(
                                    checked = mod.enabled,
                                    onCheckedChange = { checked ->
                                        modules[idx] = mod.copy(enabled = checked)
                                        savePersistedDiscoverModules(context, modules)
                                    },
                                    colors = SwitchDefaults.colors(
                                        checkedTrackColor = colors.accent,
                                        checkedThumbColor = colors.primaryButtonFg,
                                    ),
                                    modifier = Modifier,
                                )
                            }
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }

    // 发现页点击「热门音乐」方卡后的专辑详情与试听弹层
    selectedAlbum?.let { album ->
        var adding by remember(album) { mutableStateOf(false) }
        var added by remember(album) { mutableStateOf(false) }
        var subMsg by remember(album.id) { mutableStateOf<String?>(null) }
        var isResolvingStream by remember(album.id) { mutableStateOf(false) }
        val coverSize = if (compactHeight) 120.dp else 176.dp
        NativeGlassSheet(onDismissRequest = { selectedAlbum = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(if (compactHeight) 10.dp else 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(
                    modifier = Modifier
                        .size(coverSize)
                        .clip(RoundedCornerShape(22.dp))
                        .background(colors.surfaceContainerHigh),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = colors.accent, modifier = Modifier.size(52.dp))
                    if (!album.coverUrl.isNullOrBlank()) {
                        AsyncImage(model = album.coverUrl, contentDescription = album.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                    }
                }
                Text(album.title, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                Text(
                    listOfNotNull(album.artist.ifBlank { null }, album.year.ifBlank { null }).joinToString(" · "),
                    color = colors.textSecondary,
                    fontSize = 14.sp,
                )
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Button(
                        enabled = !adding && !added && album.hasServerIdentity,
                        onClick = {
                            if (adding || added) return@Button
                            adding = true
                            scope.launch {
                                try {
                                    val (ok, msg, subId) = repository.subscribeMusicAlbumFull(
                                        album.title, album.source, album.lookupAlbumId, album.year, album.totalTracks,
                                    )
                                    added = ok
                                    subMsg = if (ok) "已添加音乐专辑订阅" else msg
                                    if (ok && subId != null && subId > 0 && repository.shouldShowEditDialogOnSubscribe("音乐")) {
                                        val detail = repository.fetchSubscriptionDetail(subId)
                                        if (selectedAlbum != album) return@launch
                                        if (detail != null) {
                                            selectedAlbum = null
                                            activeQuickSubscribeEditor = detail
                                        } else {
                                            subMsg = "已订阅，规则读取失败，请到我的订阅中编辑"
                                        }
                                    }
                                } finally {
                                    adding = false
                                }
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.surfaceContainerHigh, contentColor = colors.textPrimary),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f).height(46.dp),
                    ) {
                        Icon(Icons.Rounded.BookmarkAdd, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(if (added) "已订阅" else if (adding) "订阅中…" else "订阅专辑", fontWeight = FontWeight.Bold)
                    }
                    Button(
                        enabled = !isResolvingStream,
                        onClick = {
                            scope.launch {
                                isResolvingStream = true
                                subMsg = null
                                val manifest = repository.fetchMusicStreamInfo(album.title, album.artist.ifBlank { null }, album.title)
                                if (manifest != null) {
                                    val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                    isResolvingStream = false
                                    selectedAlbum = null
                                    onPlayMedia(
                                        MediaPlaybackRequest(
                                            url = manifest.contentUrl,
                                            title = manifest.title.ifBlank { album.title },
                                            subtitle = album.artist,
                                            artworkUrl = album.coverUrl,
                                            isAudio = true,
                                            lyricsLrc = lrc,
                                            headers = manifest.headers,
                                            sameOriginHeaders = manifest.sameOriginHeaders,
                                            streamHeaders = manifest.streamHeaders,
                                            proxyFallbackUrl = manifest.proxyFallbackUrl,
                                            activeRouteKind = manifest.activeRouteKind,
                                            fallbackRoutes = manifest.fallbackRoutes,
                                            originUrl = manifest.originUrl,
                                            itemId = manifest.itemId,
                                            server = manifest.server,
                                        ),
                                    )
                                } else {
                                    isResolvingStream = false
                                    subMsg = "当前媒体服务器未匹配到该专辑可播放音轨"
                                }
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f).height(46.dp),
                    ) {
                        Icon(Icons.Rounded.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(if (isResolvingStream) "匹配音轨中…" else "媒体库直放", fontWeight = FontWeight.Bold)
                    }
                }
                subMsg?.let { Text(it, color = colors.success, fontSize = 13.sp) }
                Spacer(Modifier.height(18.dp))
            }
        }
    }

    activeQuickSubscribeEditor?.let { editing ->
        SubscribeEditorSheet(
            item = editing,
            repository = repository,
            isSaving = isSavingQuickEditor,
            onDismiss = { if (!isSavingQuickEditor) activeQuickSubscribeEditor = null },
            onDelete = if (editing.id > 0) {
                {
                    scope.launch {
                        isSavingQuickEditor = true
                        val ok = repository.deleteSubscription(editing.id)
                        isSavingQuickEditor = false
                        if (ok) {
                            activeQuickSubscribeEditor = null
                            snackbar?.showSnackbar("已取消订阅「${editing.name}」")
                        } else {
                            snackbar?.showSnackbar("取消订阅失败，请稍后重试")
                        }
                    }
                }
            } else null,
            onSave = { updated ->
                scope.launch {
                    isSavingQuickEditor = true
                    val (ok, msg) = repository.createOrUpdateSubscriptionWithMessage(updated, isUpdate = true)
                    isSavingQuickEditor = false
                    if (ok) {
                        activeQuickSubscribeEditor = null
                        snackbar?.showSnackbar("订阅规则已更新")
                    } else {
                        snackbar?.showSnackbar(msg)
                    }
                }
            },
        )
    }

    pendingDeleteServerCard?.let { (srv, itemId, title) ->
        AlertDialog(
            onDismissRequest = { pendingDeleteServerCard = null },
            title = { Text(discoverStrings.text("删除媒体")) },
            text = {
                Text(
                    discoverStrings.text(
                        "确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。",
                        title,
                    ),
                )
            },
            confirmButton = {
                TextButton(
                    colors = ButtonDefaults.textButtonColors(contentColor = colors.danger),
                    onClick = {
                        pendingDeleteServerCard = null
                        scope.launch {
                            val res = repository.deleteMediaServerItem(srv, itemId)
                            res.onSuccess {
                                snackbar?.showSnackbar(discoverStrings.text("已从媒体服务器删除"))
                            }.onFailure { err ->
                                snackbar?.showSnackbar(err.message ?: discoverStrings.text("删除失败"))
                            }
                        }
                    },
                ) {
                    Text(discoverStrings.text("确认删除"))
                }
            },
            dismissButton = {
                TextButton(onClick = { pendingDeleteServerCard = null }) {
                    Text(discoverStrings.text("取消"))
                }
            },
        )
    }

    pendingBlurayContinue?.let { pending ->
        AlertDialog(
            onDismissRequest = { pendingBlurayContinue = null },
            title = { Text("蓝光原盘") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(width = 54.dp, height = 76.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.surfaceContainerHigh),
                        ) {
                            val posterUrl = pending.posterUrl
                            if (!posterUrl.isNullOrBlank()) {
                                AsyncImage(
                                    model = posterUrl,
                                    contentDescription = pending.item.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            }
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                pending.item.title,
                                color = colors.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                "看到 ${pending.item.percent}% · 蓝光原盘",
                                color = colors.textMuted,
                                fontSize = 12.sp,
                            )
                        }
                    }
                    Text(
                        "可直接从 ${pending.item.percent}% 继续播放正片，也可以进入完整蓝光菜单。",
                        color = colors.textMuted,
                        fontSize = 12.sp,
                    )
                }
            },
            confirmButton = {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Surface(
                        onClick = {
                            pendingBlurayContinue = null
                            playContinue(pending.item, pending.manifest, pending.siblingBundle)
                        },
                        shape = RoundedCornerShape(12.dp),
                        color = colors.accent,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                "继续播放",
                                color = colors.primaryButtonFg,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(
                                "从 ${pending.item.percent}% 接着看正片",
                                color = colors.primaryButtonFg.copy(alpha = 0.78f),
                                fontSize = 11.sp,
                            )
                        }
                    }
                    Surface(
                        onClick = {
                            pendingBlurayContinue = null
                            scope.launch {
                                val opened = onOpenBlurayMenu(
                                    pending.manifest.title.ifBlank { pending.item.title },
                                    pending.posterUrl,
                                    pending.presence.path,
                                    pending.manifest.itemId,
                                    pending.manifest.server.ifBlank { pending.item.server },
                                    pending.manifest.resumePositionMs,
                                    pending.manifest.chapters,
                                    pending.manifest.playSessionId,
                                    pending.manifest.mediaSourceId,
                                )
                                if (!opened) {
                                    snackbar?.showSnackbar("无法访问蓝光目录，已直接继续播放")
                                    playContinue(pending.item, pending.manifest, pending.siblingBundle)
                                }
                            }
                        },
                        shape = RoundedCornerShape(12.dp),
                        color = Color.Transparent,
                        border = BorderStroke(1.dp, colors.textSecondary.copy(alpha = 0.35f)),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                "进入蓝光菜单",
                                color = colors.textPrimary,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            Text(
                                "浏览完整碟片菜单",
                                color = colors.textMuted,
                                fontSize = 11.sp,
                            )
                        }
                    }
                }
            },
        )
    }
}

@Composable
private fun CategoryPosterTile(
    title: String,
    subtitle: String? = null,
    sourceKey: String,
    posterUrl: String?,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(
        padding = 12.dp,
        modifier = modifier
            .clip(RoundedCornerShape(18.dp))
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().heightIn(min = 64.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .width(44.dp)
                    .height(64.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(colors.surfaceContainerHigh),
                contentAlignment = Alignment.Center,
            ) {
                if (!posterUrl.isNullOrBlank()) {
                    AsyncImage(
                        model = posterUrl,
                        contentDescription = title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    NativeEntityLogo(
                        kind = "datasource",
                        value = sourceKey,
                        size = 26.dp,
                        cornerRadius = 7.dp,
                    )
                }
            }
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = title,
                    color = colors.textPrimary,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        text = subtitle,
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Icon(
                Icons.Rounded.ChevronRight,
                contentDescription = null,
                tint = colors.textMuted,
                modifier = Modifier.size(16.dp),
            )
        }
    }
}

/** 完整收藏按收藏时间展示，复用发现页角标和媒体服务器详情入口。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FavoriteGrid(
    repository: MoviePilotRepository, onBack: (() -> Unit)?, onOpenMedia: (MediaCardItem) -> Unit,
) {
    val pager = remember(repository) { FavoritePager() }
    val musicEnabled by repository.musicEnabled.collectAsState()
    val cards = remember(pager.cards, musicEnabled) { pager.cards.filter { repository.allowsMediaType(it.type) } }
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val columns = AdaptiveDeviceLayout.posterGridColumns()
    val bottomInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val colors = LocalMoviePilotColors.current
    val fetch: suspend (Int) -> ExploreSessionSnapshot? = { repository.fetchFavoritePage(page = it) }
    val refresh: () -> Unit = { scope.launch { pager.load(true, fetch) } }
    LaunchedEffect(repository) {
        kotlinx.coroutines.flow.merge(repository.favoriteChanges, repository.watchStateChanges,
            repository.playbackProgressReporter.playbackStoppedEvents).collect { refresh() }
    }
    ExpressiveTintedScaffold(title = moviePilotText("我的收藏"), onBack = onBack) {
        PullToRefreshBox(isRefreshing = pager.loading && pager.cards.isNotEmpty() && pager.nextPage == 1,
            onRefresh = refresh, modifier = Modifier.fillMaxSize()) {
            LazyVerticalGrid(columns = GridCells.Fixed(columns), modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = margin, end = margin, top = 12.dp, bottom = bottomInset + 20.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                itemsIndexed(cards, key = { _, item ->
                    val server = item.serverName ?: item.source
                    "${server.length}:$server:${item.serverItemId ?: item.resolvedId}"
                }) { _, item ->
                    NativePosterCard(title = item.title, year = item.year, posterUrl = item.posterPath,
                        unplayedCount = item.unplayedEpisodeCount, watched = item.showsWatchedBadge,
                        onClick = { onOpenMedia(item) })
                }
                item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) {
                    when {
                        pager.failed -> Button(onClick = { scope.launch { pager.load(pager.nextPage == 1, fetch) } }) {
                            Text(moviePilotText("重试"))
                        }
                        pager.hasMore -> {
                            LaunchedEffect(pager.nextPage) { pager.load(false, fetch) }
                            androidx.compose.material3.LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                        }
                        cards.isEmpty() -> Text(moviePilotText("暂无收藏"), color = colors.textSecondary)
                    }
                }
            }
        }
    }
}

/** 探索数据源卡定义。 */
private data class ExploreSourceTab(val id: String, val brand: String, val sub: String, val logo: String)

/**
 * 探索片库页面（1:1 复刻 iOS `native-v2-live-explore.jpg`、`explore-douban.jpg`、`music.jpg`）：
 * 顶部 6 张品牌来源横滑卡（TMDB 电影/剧集、豆瓣电影/剧集、Bangumi 番剧、音乐榜单与专辑）
 * + 动态源筛选胶囊 + 自动无限分页海报网格 + 音乐专辑详情与播放弹窗。
 */
/** TMDB 电影探索可选类型（对应 TMDB 电影类型 ID）。 */
internal val EXPLORE_TMDB_MOVIE_GENRES = listOf("全部类型", "动作", "科幻", "动画", "喜剧", "剧情", "悬疑", "犯罪", "奇幻")

/** TMDB 剧集探索可选类型（对应 TMDB 剧集类型 ID，与 iOS / HarmonyOS 对齐）。 */
internal val EXPLORE_TMDB_TV_GENRES = listOf("全部类型", "动作冒险", "科幻奇幻", "动画", "喜剧", "剧情", "悬疑", "犯罪")

/** Bangumi 番剧探索支持的排序档位（对齐后端 `v0/subjects` 支持的 `rank` / `date`）。 */
internal val EXPLORE_BANGUMI_SORTS = listOf("rank" to "评分排行", "date" to "放送日期")

/** 按 TMDB 来源返回对应的类型筛选档位，避免剧集页出现电影专属类型。 */
internal fun exploreTmdbGenres(source: String): List<String> =
    if (source == "tmdb_tvs") EXPLORE_TMDB_TV_GENRES else EXPLORE_TMDB_MOVIE_GENRES

/** 切换 TMDB 电影与剧集来源时校验当前类型是否仍有效，不兼容时回退全部类型。 */
internal fun normalizeExploreTmdbGenre(source: String, genre: String): String =
    if (genre in exploreTmdbGenres(source)) genre else "全部类型"

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExploreScreen(
    repository: MoviePilotRepository,
    initialSource: String = "tmdb_movies",
    onBack: (() -> Unit)? = null,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenMusicAlbum: ((MusicAlbumDto) -> Unit)? = null,
    onPlayAudio: (MediaPlaybackRequest) -> Unit = {},
) {
    if (initialSource == "favorites") {
        FavoriteGrid(repository, onBack, onOpenMedia)
        return
    }
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val snackbar = LocalSnackbarHostState.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
    val columns = AdaptiveDeviceLayout.posterGridColumns()
    val musicColumns = AdaptiveDeviceLayout.squareGridColumns()
    val scope = rememberCoroutineScope()
    val posterGridState = rememberLazyGridState()
    val musicGridState = rememberLazyGridState()

    val sources = remember(musicFeatureEnabled) {
        listOf(
            ExploreSourceTab("tmdb_movies", "TheMovieDB", "电影", "logo_tmdb"),
            ExploreSourceTab("tmdb_tvs", "TheMovieDB", "剧集", "logo_tmdb"),
            ExploreSourceTab("douban_movies", "豆瓣", "电影", "logo_douban"),
            ExploreSourceTab("douban_tvs", "豆瓣", "剧集", "logo_douban"),
            ExploreSourceTab("bangumi", "Bangumi", "番剧", "logo_bangumi"),
            ExploreSourceTab("music", "音乐", "榜单与专辑", "logo_musicbrainz"),
        ).filter { musicFeatureEnabled || it.id != "music" }
    }
    val tmdbSorts = listOf("热门", "最新", "高分")
    val tmdbLangs = listOf("全部语言", "华语", "英语", "日语", "韩语")
    val doubanSorts = listOf("U" to "综合", "R" to "最新上线", "T" to "近期热门", "S" to "高分优先")
    val doubanTags = listOf("全部", "华语", "欧美", "韩国", "日本", "动作", "喜剧", "科幻", "悬疑")
    val bangumiSorts = EXPLORE_BANGUMI_SORTS
    val bangumiCats = listOf("" to "全部", "1" to "TV", "3" to "剧场版", "2" to "OVA", "5" to "WEB", "0" to "其他")
    val bangumiYears = remember {
        val currentYear = java.time.LocalDate.now().year
        listOf("" to "全部年份") + (0 until 10).map { offset ->
            val y = (currentYear - offset).toString()
            y to y
        }
    }
    val musicFeeds = listOf("douban" to "豆瓣音乐", "weekly" to "本周榜单", "popular" to "热门专辑", "latest" to "近期新发")

    var activeSource by rememberSaveable { mutableStateOf(initialSource) }
    var lastAppliedInitial by rememberSaveable { mutableStateOf(initialSource) }
    LaunchedEffect(initialSource) {
        if (initialSource != lastAppliedInitial) {
            activeSource = initialSource
            lastAppliedInitial = initialSource
        }
    }
    var activeSort by rememberSaveable { mutableStateOf("热门") }
    var activeGenre by rememberSaveable { mutableStateOf("全部类型") }
    var activeLang by rememberSaveable { mutableStateOf("全部语言") }
    var activeDoubanSort by rememberSaveable { mutableStateOf("U") }
    var activeDoubanTag by rememberSaveable { mutableStateOf("全部") }
    var activeBangumiSort by rememberSaveable { mutableStateOf("rank") }
    var activeBangumiCat by rememberSaveable { mutableStateOf("") }
    var activeBangumiYear by rememberSaveable { mutableStateOf("") }
    var activeMusicFeed by rememberSaveable { mutableStateOf("douban") }

    val activeTmdbGenres = exploreTmdbGenres(activeSource)
    val effectiveGenre = normalizeExploreTmdbGenre(activeSource, activeGenre)
    LaunchedEffect(activeSource) {
        if (activeSource.startsWith("tmdb") && activeGenre !in activeTmdbGenres) {
            activeGenre = "全部类型"
        }
    }

    val isPluginRecommendSource = activeSource.startsWith(PLUGIN_RECOMMEND_PREFIX)
    val pluginRecommendApiPath = remember(activeSource) {
        if (isPluginRecommendSource) {
            activeSource.removePrefix(PLUGIN_RECOMMEND_PREFIX).substringBefore('|')
        } else {
            ""
        }
    }
    val pluginRecommendTitle = remember(activeSource) {
        if (isPluginRecommendSource && '|' in activeSource) {
            activeSource.substringAfter('|').ifBlank { "推荐榜单" }
        } else {
            "推荐榜单"
        }
    }

    val cacheKey = remember(
        activeSource,
        activeSort,
        effectiveGenre,
        activeLang,
        activeDoubanSort,
        activeDoubanTag,
        activeBangumiSort,
        activeBangumiCat,
        activeBangumiYear,
        activeMusicFeed,
    ) {
        when {
            isPluginRecommendSource -> activeSource
            activeSource == "music" -> "music|$activeMusicFeed"
            activeSource.startsWith("douban") -> "$activeSource|$activeDoubanSort|$activeDoubanTag"
            activeSource == "bangumi" -> "$activeSource|$activeBangumiSort|$activeBangumiCat|$activeBangumiYear"
            else -> "$activeSource|$activeSort|$effectiveGenre|$activeLang"
        }
    }
    val initialCached = remember(cacheKey) { repository.cachedExplore[cacheKey] }

    var page by remember(cacheKey) { mutableIntStateOf(initialCached?.page ?: 1) }
    var isLoading by remember(cacheKey) { mutableStateOf(initialCached == null) }
    var isRefreshing by remember { mutableStateOf(false) }
    var canLoadMore by remember(cacheKey) { mutableStateOf(initialCached?.hasMore ?: true) }
    var items by remember(cacheKey) { mutableStateOf(initialCached?.items.orEmpty()) }
    var musicAlbums by remember(cacheKey) { mutableStateOf(initialCached?.musicAlbums.orEmpty()) }
    val musicAlbumItems = remember(musicAlbums) { buildMusicAlbumLazyItems(musicAlbums) }
    var selectedAlbum by remember { mutableStateOf<MusicAlbumDto?>(null) }
    var activeQuickSubscribeEditor by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var isSavingQuickEditor by remember { mutableStateOf(false) }

    /** 按当前数据源与筛选项请求指定页码（豆瓣 4 排序与 Bangumi 分类/年份走同源相对接口）。 */
    suspend fun fetchExplorePage(targetPage: Int): List<MediaCardItem> = when {
        isPluginRecommendSource -> repository.fetchRecommendByApiPath(pluginRecommendApiPath, page = targetPage)
        activeSource.startsWith("douban") -> {
            val queryParts = buildList {
                add("page=$targetPage")
                add("sort=$activeDoubanSort")
                if (activeDoubanTag.isNotBlank() && activeDoubanTag != "全部") {
                    add("tags=${java.net.URLEncoder.encode(activeDoubanTag, "UTF-8")}")
                }
            }.joinToString("&")
            repository.fetchRecommendByApiPath("/api/v1/discover/$activeSource?$queryParts", page = targetPage)
        }
        activeSource == "bangumi" -> {
            val mappedSort = MoviePilotRepository.bangumiSortParam(activeBangumiSort)
            val queryParts = buildList {
                add("page=$targetPage")
                add("type=2")
                add("count=30")
                add("sort=$mappedSort")
                if (activeBangumiCat.isNotBlank()) add("cat=$activeBangumiCat")
                if (activeBangumiYear.isNotBlank()) add("year=$activeBangumiYear")
            }.joinToString("&")
            repository.fetchRecommendByApiPath("/api/v1/discover/bangumi?$queryParts", page = targetPage)
        }
        else -> repository.fetchExplore(
            source = activeSource,
            page = targetPage,
            genre = effectiveGenre,
            sort = activeSort,
            language = activeLang,
            doubanTag = activeDoubanTag,
        )
    }

    suspend fun reloadCurrent(showMainLoader: Boolean = true) {
        if (!repository.musicEnabled.value && activeSource == "music") { activeSource = "tmdb_movies"; return }
        if (showMainLoader) isLoading = true
        page = 1
        canLoadMore = true
        if (activeSource == "music") {
            val fetchedMusic = repository.fetchMusicFeed(activeMusicFeed, 1)
            musicAlbums = fetchedMusic
            canLoadMore = fetchedMusic.size >= 15
            repository.cachedExplore[cacheKey] = ExploreSessionSnapshot(
                musicAlbums = fetchedMusic,
                page = 1,
                hasMore = canLoadMore,
            )
        } else {
            val fetched = fetchExplorePage(1)
            items = fetched
            canLoadMore = if (isPluginRecommendSource) fetched.isNotEmpty() else fetched.size >= 15
            repository.cachedExplore[cacheKey] = ExploreSessionSnapshot(
                items = fetched,
                page = 1,
                hasMore = canLoadMore,
            )
        }
        isLoading = false
        isRefreshing = false
    }

    val refreshExplore: () -> Unit = {
        if (!isRefreshing && !isLoading) {
            isRefreshing = true
            scope.launch {
                try {
                    reloadCurrent(showMainLoader = false)
                } finally {
                    isRefreshing = false
                }
            }
        }
    }

    LaunchedEffect(musicFeatureEnabled) {
        if (!musicFeatureEnabled) {
            if (activeSource == "music") activeSource = "tmdb_movies"
            musicAlbums = emptyList()
            selectedAlbum = null
        }
    }

    LaunchedEffect(cacheKey) {
        val existing = repository.cachedExplore[cacheKey]
        val alreadyLoaded = if (activeSource == "music") existing?.musicAlbums?.isNotEmpty() == true
        else existing?.items?.isNotEmpty() == true
        if (!alreadyLoaded) {
            reloadCurrent(showMainLoader = true)
        } else {
            isLoading = false
        }
    }

    val activeSourceIdx = sources.indexOfFirst { it.id == activeSource }.coerceAtLeast(0)
    ExpressiveTintedScaffold(
        title = if (isPluginRecommendSource) pluginRecommendTitle else "分类探索",
        onBack = onBack,
        headerExtra = if (isPluginRecommendSource) null else {
            {
                ExpressivePillTabRow(
                    tabs = sources.map { if (it.id == "music") "音乐" else "${it.brand} ${it.sub}" },
                    selectedIndex = activeSourceIdx,
                    onSelect = { idx -> activeSource = sources[idx].id },
                    scrollable = true,
                    onTintedHeader = true,
                    tabIcons = sources.map { src ->
                        {
                            NativeEntityLogo(
                                kind = "datasource",
                                value = src.id,
                                size = 18.dp,
                                cornerRadius = 5.dp,
                            )
                        }
                    },
                )
            }
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Spacer(Modifier.height(if (compactHeight) 6.dp else 12.dp))

        if (musicFeatureEnabled && activeSource == "music") {
            LazyRow(
                contentPadding = PaddingValues(horizontal = margin),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(musicFeeds) { (key, label) ->
                    NativeAdaptivePill(
                        title = label,
                        leadingContent = {
                            NativeEntityLogo(
                                kind = "datasource",
                                value = if (key == "douban") "douban" else "musicbrainz",
                                size = 16.dp,
                                cornerRadius = 4.dp,
                            )
                        },
                        selected = key == activeMusicFeed,
                        onClick = { activeMusicFeed = key },
                    )
                }
            }
            Spacer(Modifier.height(if (compactHeight) 6.dp else 10.dp))
            if (isLoading && musicAlbums.isEmpty()) {
                NativePosterGridSkeleton(
                    columns = musicColumns,
                    aspectRatio = 1f,
                    inPanel = true,
                    contentPadding = PaddingValues(start = margin, end = margin, top = 4.dp, bottom = bottomOverlayInset + 20.dp),
                    headerContent = {
                        ExpressiveMixCollageHeaderSkeleton(
                            modifier = Modifier.padding(top = 6.dp, bottom = 10.dp),
                        )
                    },
                    modifier = Modifier.weight(1f),
                )
            } else {
                LazyVerticalGrid(
                    state = musicGridState,
                    columns = GridCells.Fixed(musicColumns),
                    contentPadding = PaddingValues(start = margin, end = margin, top = 4.dp, bottom = bottomOverlayInset + 20.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    if (musicAlbums.isNotEmpty()) {
                        item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) {
                            ExpressiveMixCollageHeader(
                                headline = "精选音乐",
                                subtitle = "今日热门榜单与无损专辑推荐",
                                artworkUrls = musicAlbums.take(3).map { it.coverUrl },
                                onPlayClick = {
                                    val first = musicAlbums.first()
                                    if (onOpenMusicAlbum != null) onOpenMusicAlbum(first) else selectedAlbum = first
                                },
                                modifier = Modifier.padding(top = 6.dp, bottom = 10.dp),
                            )
                        }
                    }
                    itemsIndexed(musicAlbumItems, key = { _, it -> it.key }) { idx, entry ->
                        val album = entry.album
                        if (idx >= musicAlbumItems.size - 4 && canLoadMore && !isLoading) {
                            LaunchedEffect(page, activeMusicFeed) {
                                isLoading = true
                                val nextPage = page + 1
                                val more = runCatching {
                                    repository.fetchMusicFeed(activeMusicFeed, nextPage)
                                }.getOrDefault(emptyList())
                                val seen = musicAlbums.map { "${it.id}|${it.albumId}|${it.title}" }.toHashSet()
                                val uniqueMore = more.filter { seen.add("${it.id}|${it.albumId}|${it.title}") }
                                if (uniqueMore.isNotEmpty()) {
                                    val merged = musicAlbums + uniqueMore
                                    musicAlbums = merged
                                    page = nextPage
                                    canLoadMore = more.size >= 15
                                    repository.cachedExplore[cacheKey] = ExploreSessionSnapshot(
                                        musicAlbums = merged,
                                        page = nextPage,
                                        hasMore = canLoadMore,
                                    )
                                } else {
                                    canLoadMore = false
                                    repository.cachedExplore[cacheKey] = ExploreSessionSnapshot(
                                        musicAlbums = musicAlbums,
                                        page = page,
                                        hasMore = false,
                                    )
                                }
                                isLoading = false
                            }
                        }
                        CinematicPanel(
                            padding = 10.dp,
                            cornerRadius = 20.dp,
                            modifier = Modifier.clickable {
                                if (onOpenMusicAlbum != null) onOpenMusicAlbum(album) else selectedAlbum = album
                            },
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .aspectRatio(1f)
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(Brush.linearGradient(listOf(colors.accent.copy(alpha = 0.55f), Color(0xFF281F3D)))),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(Icons.Rounded.MusicNote, contentDescription = album.title, tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(38.dp))
                                    if (!album.coverUrl.isNullOrBlank()) {
                                        AsyncImage(
                                            model = album.coverUrl,
                                            contentDescription = album.title,
                                            contentScale = ContentScale.Crop,
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                    }
                                }
                                Text(
                                    text = album.title,
                                    color = colors.textPrimary,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Text(
                                        text = album.artist.ifBlank { "精选专辑" },
                                        color = colors.textSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    if (album.year.isNotBlank()) {
                                        Text(album.year, color = colors.textMuted, fontSize = 12.sp)
                                    }
                                }
                            }
                        }
                    }
                    if (isLoading && musicAlbums.isNotEmpty()) {
                        item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) {
                            Box(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                CircularProgressIndicator(color = colors.accent, modifier = Modifier.size(24.dp))
                            }
                        }
                    }
                }
            }
        } else {
            // 影视筛选胶囊栏（TMDB / 豆瓣 / Bangumi 各自适配）
            if (!isPluginRecommendSource) {
                if (activeSource.startsWith("douban")) {
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(doubanSorts) { (code, label) ->
                            NativeAdaptivePill(label, selected = code == activeDoubanSort, onClick = { activeDoubanSort = code })
                        }
                    }
                    Spacer(Modifier.height(if (compactHeight) 5.dp else 8.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(doubanTags) { tag -> NativeAdaptivePill(tag, selected = tag == activeDoubanTag, onClick = { activeDoubanTag = tag }) }
                    }
                } else if (activeSource.startsWith("tmdb")) {
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(tmdbSorts) { s -> NativeAdaptivePill(s, selected = s == activeSort, onClick = { activeSort = s }) }
                    }
                    Spacer(Modifier.height(if (compactHeight) 5.dp else 8.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(activeTmdbGenres) { g -> NativeAdaptivePill(g, selected = g == effectiveGenre, onClick = { activeGenre = g }) }
                    }
                    Spacer(Modifier.height(if (compactHeight) 5.dp else 8.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(tmdbLangs) { l -> NativeAdaptivePill(l, selected = l == activeLang, onClick = { activeLang = l }) }
                    }
                } else if (activeSource == "bangumi") {
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(bangumiSorts) { (code, label) ->
                            NativeAdaptivePill(label, selected = code == activeBangumiSort, onClick = { activeBangumiSort = code })
                        }
                    }
                    Spacer(Modifier.height(if (compactHeight) 5.dp else 8.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(bangumiCats) { (code, label) ->
                            NativeAdaptivePill(label, selected = code == activeBangumiCat, onClick = { activeBangumiCat = code })
                        }
                    }
                    Spacer(Modifier.height(if (compactHeight) 5.dp else 8.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(bangumiYears) { (code, label) ->
                            NativeAdaptivePill(label, selected = code == activeBangumiYear, onClick = { activeBangumiYear = code })
                        }
                    }
                }
            }

            Spacer(Modifier.height(if (compactHeight) 6.dp else 12.dp))

            // 响应式 3~6 列自动分页海报网格 + 原生下拉刷新
            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = refreshExplore,
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                ProvideSkeletonShimmer {
                    LazyVerticalGrid(
                        state = posterGridState,
                        columns = GridCells.Fixed(columns),
                        contentPadding = PaddingValues(start = margin, end = margin, top = 4.dp, bottom = bottomOverlayInset + 20.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        if (isLoading && items.isEmpty()) {
                            nativePosterGridSkeletonItems(
                                columns = columns,
                                count = columns * 3,
                            )
                        } else if (!isLoading && items.isEmpty()) {
                            item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) {
                                CinematicPanel(padding = 24.dp, showsShadow = false) {
                                    Text("当前筛选条件下暂无片库内容", color = colors.textSecondary, fontSize = 14.sp)
                                }
                            }
                        } else {
                        itemsIndexed(items, key = { idx, item -> "${item.resolvedId}-$idx" }) { idx, item ->
                            if (idx >= items.size - 4 && canLoadMore && !isLoading) {
                                LaunchedEffect(page) {
                                    isLoading = true
                                    val nextPage = page + 1
                                    val more = fetchExplorePage(nextPage)
                                    val seen = items.map { it.resolvedId }.toHashSet()
                                    val uniqueMore = more.filter { seen.add(it.resolvedId) }
                                    if (uniqueMore.isNotEmpty()) {
                                        val merged = items + uniqueMore
                                        items = merged
                                        page = nextPage
                                        repository.cachedExplore[cacheKey] = ExploreSessionSnapshot(
                                            items = merged,
                                            page = nextPage,
                                            hasMore = canLoadMore,
                                        )
                                    } else {
                                        canLoadMore = false
                                        repository.cachedExplore[cacheKey] = ExploreSessionSnapshot(
                                            items = items,
                                            page = page,
                                            hasMore = false,
                                        )
                                    }
                                    isLoading = false
                                }
                            }
                            NativePosterCard(
                                title = item.title,
                                year = item.year,
                                posterUrl = item.posterPath,
                                voteAverage = item.voteAverage,
                                inLibrary = item.inLibrary,
                                onClick = { onOpenMedia(item) },
                                contextMenuContent = { dismiss ->
                                    DropdownMenuItem(
                                        text = { Text("快捷添加订阅") },
                                        leadingIcon = { Icon(Icons.Rounded.BookmarkAdd, contentDescription = null) },
                                        onClick = {
                                            dismiss()
                                            scope.launch {
                                                val (ok, msg, subId) = repository.quickSubscribeMediaCardFull(item)
                                                snackbar?.showSnackbar(msg)
                                                if (ok && subId != null && subId > 0 && repository.shouldShowEditDialogOnSubscribe(item.type)) {
                                                    activeQuickSubscribeEditor = repository.fetchSubscriptionDetail(subId)
                                                    if (activeQuickSubscribeEditor == null) snackbar?.showSnackbar("已订阅，规则读取失败，请到我的订阅中编辑")
                                                }
                                            }
                                        },
                                    )
                                },
                            )
                        }
                        }
                    }
                }
            }
        }
        }
    }

    // 音乐专辑详情与订阅/试听弹窗
    selectedAlbum?.let { album ->
        var adding by remember(album) { mutableStateOf(false) }
        var added by remember(album) { mutableStateOf(false) }
        var subMsg by remember(album.id) { mutableStateOf<String?>(null) }
        var isResolvingStream by remember(album.id) { mutableStateOf(false) }
        val coverSize = if (compactHeight) 124.dp else 188.dp
        NativeGlassSheet(onDismissRequest = { selectedAlbum = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(if (compactHeight) 10.dp else 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(
                    modifier = Modifier
                        .size(coverSize)
                        .clip(RoundedCornerShape(22.dp))
                        .background(Brush.linearGradient(listOf(colors.accent.copy(alpha = 0.55f), Color(0xFF281F3D)))),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = Color.White, modifier = Modifier.size(56.dp))
                    if (!album.coverUrl.isNullOrBlank()) {
                        AsyncImage(model = album.coverUrl, contentDescription = album.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                    }
                }
                Text(album.title, color = colors.textPrimary, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold, textAlign = TextAlign.Center)
                Text(
                    listOfNotNull(album.artist.ifBlank { null }, album.year.ifBlank { null }).joinToString(" · "),
                    color = colors.textSecondary,
                    fontSize = 14.sp,
                )
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Button(
                        enabled = !adding && !added && album.hasServerIdentity,
                        onClick = {
                            if (adding || added) return@Button
                            adding = true
                            scope.launch {
                                try {
                                    val (ok, msg, subId) = repository.subscribeMusicAlbumFull(
                                        album.title, album.source, album.lookupAlbumId, album.year, album.totalTracks,
                                    )
                                    added = ok
                                    subMsg = if (ok) "已添加音乐专辑订阅" else msg
                                    if (ok && subId != null && subId > 0 && repository.shouldShowEditDialogOnSubscribe("音乐")) {
                                        val detail = repository.fetchSubscriptionDetail(subId)
                                        if (selectedAlbum != album) return@launch
                                        if (detail != null) {
                                            selectedAlbum = null
                                            activeQuickSubscribeEditor = detail
                                        } else {
                                            subMsg = "已订阅，规则读取失败，请到我的订阅中编辑"
                                        }
                                    }
                                } finally {
                                    adding = false
                                }
                            }
                        },
                        colors = ButtonDefaults.buttonColors(
                            containerColor = colors.surfaceContainerHigh,
                            contentColor = colors.textPrimary,
                        ),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f).height(46.dp),
                    ) {
                        Icon(Icons.Rounded.BookmarkAdd, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(if (added) "已订阅" else if (adding) "订阅中…" else "订阅专辑", fontWeight = FontWeight.Bold)
                    }
                    Button(
                        enabled = !isResolvingStream,
                        onClick = {
                            scope.launch {
                                isResolvingStream = true
                                subMsg = null
                                val manifest = repository.fetchMusicStreamInfo(
                                    title = album.title,
                                    artist = album.artist.ifBlank { null },
                                    album = album.title,
                                )
                                if (manifest != null) {
                                    val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                    isResolvingStream = false
                                    selectedAlbum = null
                                    onPlayAudio(
                                        MediaPlaybackRequest(
                                            url = manifest.contentUrl,
                                            title = manifest.title.ifBlank { album.title },
                                            subtitle = album.artist,
                                            artworkUrl = album.coverUrl,
                                            isAudio = true,
                                            lyricsLrc = lrc,
                                            headers = manifest.headers,
                                            sameOriginHeaders = manifest.sameOriginHeaders,
                                            streamHeaders = manifest.streamHeaders,
                                            proxyFallbackUrl = manifest.proxyFallbackUrl,
                                            activeRouteKind = manifest.activeRouteKind,
                                            fallbackRoutes = manifest.fallbackRoutes,
                                            originUrl = manifest.originUrl,
                                            itemId = manifest.itemId,
                                            server = manifest.server,
                                        ),
                                    )
                                } else {
                                    isResolvingStream = false
                                    subMsg = "当前媒体服务器未匹配到该专辑可播放音轨"
                                }
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f).height(46.dp),
                    ) {
                        Icon(Icons.Rounded.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(if (isResolvingStream) "匹配音轨中…" else "媒体库直放", fontWeight = FontWeight.Bold)
                    }
                }
                subMsg?.let { Text(it, color = colors.success, fontSize = 13.sp) }
                if (album.overview.isNotBlank()) {
                    CinematicPanel(padding = 14.dp, showsShadow = false) {
                        Text(album.overview, color = colors.textSecondary, fontSize = 13.sp, lineHeight = 20.sp)
                    }
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }

    activeQuickSubscribeEditor?.let { editing ->
        SubscribeEditorSheet(
            item = editing,
            repository = repository,
            isSaving = isSavingQuickEditor,
            onDismiss = { if (!isSavingQuickEditor) activeQuickSubscribeEditor = null },
            onDelete = if (editing.id > 0) {
                {
                    scope.launch {
                        isSavingQuickEditor = true
                        val ok = repository.deleteSubscription(editing.id)
                        isSavingQuickEditor = false
                        if (ok) {
                            activeQuickSubscribeEditor = null
                            snackbar?.showSnackbar("已取消订阅「${editing.name}」")
                        } else {
                            snackbar?.showSnackbar("取消订阅失败，请稍后重试")
                        }
                    }
                }
            } else null,
            onSave = { updated ->
                scope.launch {
                    isSavingQuickEditor = true
                    val (ok, msg) = repository.createOrUpdateSubscriptionWithMessage(updated, isUpdate = true)
                    isSavingQuickEditor = false
                    if (ok) {
                        activeQuickSubscribeEditor = null
                        snackbar?.showSnackbar("订阅规则已更新")
                    } else {
                        snackbar?.showSnackbar(msg)
                    }
                }
            },
        )
    }
}

/** 按实例与账号隔离的全局搜索历史本地存储（上限 16 条）。 */
internal object GlobalSearchHistoryStore {
    private const val PREF_NAME = "mp_global_search_history_v1"
    private const val MAX_ITEMS = 16

    /** 按实例和账号定位历史记录。 */
    private fun prefKey(scopeKey: String): String = "history_${scopeKey.hashCode()}"

    /** 读取当前实例与账号的最近搜索词列表（最新在前）。 */
    fun load(context: Context, scopeKey: String): List<String> {
        val raw = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .getString(prefKey(scopeKey), null)
            .orEmpty()
        if (raw.isBlank()) return emptyList()
        return runCatching {
            val arr = JSONArray(raw)
            buildList(arr.length()) {
                for (i in 0 until arr.length()) {
                    val item = arr.optString(i).trim()
                    if (item.isNotEmpty()) add(item)
                }
            }.take(MAX_ITEMS)
        }.getOrDefault(emptyList())
    }

    /** 记录一条搜索关键词并置顶去重，最多保留 16 条。 */
    fun record(context: Context, scopeKey: String, keyword: String): List<String> {
        val clean = keyword.trim().take(120)
        if (clean.isEmpty()) return load(context, scopeKey)
        val updated = (listOf(clean) + load(context, scopeKey).filterNot { it.equals(clean, ignoreCase = true) })
            .take(MAX_ITEMS)
        save(context, scopeKey, updated)
        return updated
    }

    /** 删除单条搜索历史记录。 */
    fun remove(context: Context, scopeKey: String, keyword: String): List<String> {
        val updated = load(context, scopeKey).filterNot { it.equals(keyword, ignoreCase = true) }
        save(context, scopeKey, updated)
        return updated
    }

    /** 清空当前实例与账号的全部搜索历史。 */
    fun clear(context: Context, scopeKey: String): List<String> {
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(prefKey(scopeKey))
            .apply()
        return emptyList()
    }

    /** 写入去重并限制长度后的最近检索词。 */
    private fun save(context: Context, scopeKey: String, items: List<String>) {
        val arr = JSONArray()
        items.forEach { arr.put(it) }
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(prefKey(scopeKey), arr.toString())
            .apply()
    }
}

/**
 * 全局搜索页（Material 3 Expressive 染色顶栏 + 分类胶囊页签 + 28dp 圆角内容区）：
 * 支持输入防抖、软键盘搜索提交、错误态与重试、触底分页去重、按实例+账号隔离的搜索历史与原生合集作品浏览。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun GlobalSearchScreen(
    repository: MoviePilotRepository,
    searchState: GlobalSearchState,
    onBack: () -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenPerson: (com.moviepilot.rustbridge.MediaPersonDto) -> Unit = {},
    onOpenMusicAlbum: ((MusicAlbumDto) -> Unit)? = null,
    onOpenMusicArtist: ((artistId: String, artistName: String, source: String) -> Unit)? = null,
    onPlayLibraryItem: (MediaPlaybackRequest) -> Unit,
    onOpenResourceSearch: ((String) -> Unit)? = null,
) {
    val context = LocalContext.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val sessionState by repository.session.collectAsState()
    val searchSessionOwner by repository.globalSearchSession.collectAsState()
    searchState.bindSession(searchSessionOwner) { repository.isGlobalSearchSessionCurrent(searchSessionOwner) }
    val historyScopeKey = remember(sessionState) {
        val authed = sessionState as? SessionState.Authenticated
        if (authed != null) {
            "${authed.serverUrl.trim().lowercase()}|${authed.identity.name.trim().lowercase()}"
        } else {
            "anonymous"
        }
    }
    val colors = LocalMoviePilotColors.current
    val snackbar = LocalSnackbarHostState.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val columns = AdaptiveDeviceLayout.posterGridColumns()
    val musicCols = AdaptiveDeviceLayout.squareGridColumns()
    val scope = rememberCoroutineScope()

    var query by searchState.query
    var kind by searchState.kind
    val results by searchState.results
    val isSearching by searchState.isSearching
    val searchError by searchState.searchError
    val hasMore by searchState.hasMore
    val isLoadingMore by searchState.isLoadingMore
    var playError by remember { mutableStateOf<String?>(null) }
    var seriesPickerTarget by remember { mutableStateOf<MediaCardItem?>(null) }
    var collectionSheetTarget by remember { mutableStateOf<MediaCardItem?>(null) }
    var resolvingMusicId by remember { mutableStateOf<String?>(null) }
    var submitTriggerNonce by remember { mutableIntStateOf(0) }
    var lastHandledSubmitNonce by remember { mutableIntStateOf(0) }
    var searchHistory by remember(historyScopeKey) {
        mutableStateOf(GlobalSearchHistoryStore.load(context, historyScopeKey))
    }

    val mediaSources by searchState.mediaSources
    val isLoadingSources by searchState.isLoadingSources
    var selectedSourcesByKind by searchState.selectedSourcesByKind
    var libraryTypeFilter by searchState.libraryTypeFilter
    var showSourceMenu by remember { mutableStateOf(false) }
    var showLibraryTypeMenu by remember { mutableStateOf(false) }

    val kinds = remember(musicFeatureEnabled, mediaSources) {
        val base = listOf(
            "media" to "媒体",
            "library" to "媒体库",
            "person" to "人物",
            "music" to "音乐",
            "collection" to "合集",
        )
        base.filter { (id, _) ->
            when (id) {
                "media" -> true
                "library" -> (repository.session.value as? com.moviepilot.rustbridge.SessionState.Authenticated)?.permissions?.library == true
                "music" -> musicFeatureEnabled && (mediaSources.isEmpty() || mediaSources.any { it.supports("music") && repository.allowsMediaSource(it.id) })
                "person" -> mediaSources.isEmpty() || mediaSources.any { it.supports("person") && repository.allowsMediaSource(it.id) }
                "collection" -> mediaSources.isEmpty() || mediaSources.any { it.supports("collection") && repository.allowsMediaSource(it.id) }
                else -> true
            }
        }
    }
    val libraryFilterOptions = listOf("全部", "电影", "电视剧", "音乐").filter { repository.allowsMediaType(it) }
    val quickTags = listOf("奥德赛", "钢铁侠", "超感神探", "庆余年", "星际穿越", "沙丘", "三体")

    val availableSourcesForKind = remember(mediaSources, kind, musicFeatureEnabled) {
        mediaSources.filter { it.supports(kind) && repository.allowsMediaSource(it.id) }
    }
    val activeSelectedSources = remember(selectedSourcesByKind, kind, availableSourcesForKind) {
        val raw = selectedSourcesByKind[kind].orEmpty()
        if (availableSourcesForKind.isEmpty()) raw else raw.intersect(availableSourcesForKind.map { it.id }.toSet())
    }

    val activeRequest = remember(query, kind, activeSelectedSources, libraryTypeFilter, musicFeatureEnabled) {
        GlobalSearchRequest(query.trim(), kind, activeSelectedSources, libraryTypeFilter, musicFeatureEnabled)
    }
    val activeLibTypes = remember(kind, libraryTypeFilter, musicFeatureEnabled) {
        if (kind == "library" && libraryTypeFilter != "全部") {
            listOf(libraryTypeFilter)
        } else {
            if (!musicFeatureEnabled && kind == "library") listOf("电影", "电视剧") else emptyList()
        }
    }

    LaunchedEffect(kinds) {
        if (kinds.none { it.first == kind }) {
            kind = "media"
            searchState.clearResults()
        }
    }

    LaunchedEffect(searchState, searchSessionOwner) {
        searchState.loadSources { repository.fetchMediaSearchSources() }
    }

    LaunchedEffect(searchState, searchSessionOwner, query, kind, activeSelectedSources, libraryTypeFilter, musicFeatureEnabled, submitTriggerNonce) {
        if (!musicFeatureEnabled && kind == "music") { kind = "media"; searchState.clearResults(); return@LaunchedEffect }
        if (!musicFeatureEnabled && libraryTypeFilter == "音乐") { libraryTypeFilter = "全部"; return@LaunchedEffect }
        playError = null
        val trimmed = query.trim()
        if (trimmed.isNotEmpty()) {
            val isExplicitSubmit = submitTriggerNonce != lastHandledSubmitNonce
            lastHandledSubmitNonce = submitTriggerNonce
            if (!isExplicitSubmit) {
                delay(350)
            }
            val request = GlobalSearchRequest(trimmed, kind, activeSelectedSources, libraryTypeFilter, musicFeatureEnabled)
            searchState.searchResult(request, force = isExplicitSubmit) {
                repository.searchMediaResult(
                    keyword = request.query,
                    kind = request.kind,
                    page = 1,
                    sources = request.sources,
                    libraryTypes = activeLibTypes,
                ).map { list -> list.filter { repository.allowsMediaType(it.type) } }
            }
            if (searchState.searchError.value == null) {
                searchHistory = GlobalSearchHistoryStore.record(context, historyScopeKey, trimmed)
            }
        } else {
            searchState.clearResults()
        }
    }

    // 触底分页加载（覆盖人物/音乐/通用影视三种网格）
    val activeGridState = when (kind) {
        "person" -> searchState.personGridState
        "music" -> searchState.musicGridState
        else -> searchState.posterGridState
    }
    val nearBottom by remember(activeGridState, results.size, hasMore, isLoadingMore, isSearching) {
        derivedStateOf {
            if (!hasMore || isLoadingMore || isSearching || results.isEmpty()) return@derivedStateOf false
            val lastVisible = activeGridState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1
            lastVisible >= (results.size - 4).coerceAtLeast(0)
        }
    }
    LaunchedEffect(nearBottom, activeRequest) {
        if (nearBottom && activeRequest.query.isNotBlank()) {
            searchState.loadNextPage(activeRequest) { nextPage ->
                repository.searchMediaResult(
                    keyword = activeRequest.query,
                    kind = activeRequest.kind,
                    page = nextPage,
                    sources = activeRequest.sources,
                    libraryTypes = activeLibTypes,
                ).map { list -> list.filter { repository.allowsMediaType(it.type) } }
            }
        }
    }

    /** 播放队列取自当前条目保留的结果，详情返回后仍对应同一搜索上下文。 */
    fun buildMusicSearchQueue(): List<MediaPlaybackRequest> =
        results.mapIndexed { idx, entry ->
            MediaPlaybackRequest(
                url = "",
                title = entry.title,
                subtitle = entry.subtitle.orEmpty(),
                albumTitle = entry.title,
                artworkUrl = entry.posterPath,
                isAudio = true,
                queueIndex = idx,
                lazySpec = QueueTrackSpec.MusicQuery(
                    title = entry.title,
                    artist = entry.subtitle?.takeIf { it.isNotBlank() },
                    album = null,
                ),
            )
        }

    /** 只为用户选中的当前音乐结果解析播放地址。 */
    fun playMusicResultAt(index: Int) {
        val item = results.getOrNull(index) ?: return
        if (resolvingMusicId != null) return
        scope.launch {
            resolvingMusicId = item.resolvedId
            playError = null
            val manifest = repository.fetchMusicStreamInfo(
                title = item.title,
                artist = item.subtitle?.takeIf { it.isNotBlank() },
                album = null,
            )
            resolvingMusicId = null
            if (manifest != null) {
                val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                val queue = buildMusicSearchQueue()
                onPlayLibraryItem(
                    MediaPlaybackRequest(
                        url = manifest.contentUrl,
                        title = manifest.title.ifBlank { item.title },
                        subtitle = item.subtitle.orEmpty(),
                        artworkUrl = item.posterPath,
                        isAudio = true,
                        lyricsLrc = lrc,
                        headers = manifest.headers,
                        itemId = manifest.itemId,
                        server = manifest.server,
                        mediaSourceId = manifest.mediaSourceId.orEmpty(),
                        queue = queue,
                        queueIndex = index,
                    ),
                )
            } else {
                playError = "媒体服务器暂未匹配到「${item.title}」的可播放音频"
            }
        }
    }

    val kindIdx = kinds.indexOfFirst { it.first == kind }.coerceAtLeast(0)

    ExpressiveTintedScaffold(
        title = "全局搜索",
        onBack = onBack,
        headerExtra = {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(modifier = Modifier.weight(1f)) {
                    ExpressivePillTabRow(
                        tabs = kinds.map { it.second },
                        selectedIndex = kindIdx,
                        onSelect = { idx -> kind = kinds[idx].first },
                        scrollable = true,
                        onTintedHeader = true,
                    )
                }
                if (onOpenResourceSearch != null) {
                    Row(
                        modifier = Modifier
                            .padding(end = margin)
                            .clip(CircleShape)
                            .background(colors.accent.copy(alpha = if (colors.isDark) 0.22f else 0.14f))
                            .border(0.7.dp, colors.accent.copy(alpha = 0.42f), CircleShape)
                            .clickable {
                                keyboardController?.hide()
                                onOpenResourceSearch(query.trim())
                            }
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.accent, modifier = Modifier.size(14.dp))
                        Text(
                            text = moviePilotText("站点资源"),
                            color = colors.accent,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                        )
                    }
                }
            }
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Spacer(Modifier.height(14.dp))
            CinematicPanel(padding = 10.dp, cornerRadius = 24.dp, modifier = Modifier.padding(horizontal = margin)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.padding(start = 4.dp),
                ) {
                    Icon(Icons.Rounded.Search, contentDescription = moviePilotText("搜索"), tint = colors.textSecondary)
                    Box(modifier = Modifier.weight(1f)) {
                        if (query.isEmpty()) {
                            Text(
                                "搜索媒体、媒体库、人物或合集...",
                                color = colors.textMuted,
                                fontSize = 15.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        BasicTextField(
                            value = query,
                            onValueChange = { query = it },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                            keyboardActions = KeyboardActions(
                                onSearch = {
                                    keyboardController?.hide()
                                    if (query.isNotBlank()) {
                                        submitTriggerNonce++
                                    }
                                },
                            ),
                            textStyle = TextStyle(color = colors.textPrimary, fontSize = 15.sp),
                            cursorBrush = SolidColor(colors.accent),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (query.isNotEmpty()) {
                        IconButton(onClick = { query = "" }) {
                            Icon(Icons.Rounded.Close, contentDescription = "清除", tint = colors.textMuted, modifier = Modifier.size(18.dp))
                        }
                    }
                    if (kind == "library") {
                        val hasLibFilter = libraryTypeFilter != "全部"
                        Box {
                            Row(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(if (hasLibFilter) colors.activeIndicator else colors.chipFill)
                                    .border(0.7.dp, if (hasLibFilter) colors.accent else colors.chipBorder, CircleShape)
                                    .clickable { showLibraryTypeMenu = true }
                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                Text(
                                    text = if (hasLibFilter) libraryTypeFilter else "类型",
                                    color = colors.textPrimary,
                                    fontSize = 12.sp,
                                    fontWeight = if (hasLibFilter) FontWeight.SemiBold else FontWeight.Medium,
                                    maxLines = 1,
                                )
                                Icon(Icons.Rounded.KeyboardArrowDown, contentDescription = "媒体库类型筛选", tint = colors.textSecondary, modifier = Modifier.size(15.dp))
                            }
                            DropdownMenu(
                                expanded = showLibraryTypeMenu,
                                onDismissRequest = { showLibraryTypeMenu = false },
                            ) {
                                libraryFilterOptions.forEach { opt ->
                                    val chosen = libraryTypeFilter == opt
                                    DropdownMenuItem(
                                        text = {
                                            Text(
                                                opt,
                                                fontWeight = if (chosen) FontWeight.Bold else FontWeight.Normal,
                                            )
                                        },
                                        trailingIcon = if (chosen) {
                                            { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                                        } else null,
                                        onClick = {
                                            libraryTypeFilter = opt
                                            showLibraryTypeMenu = false
                                        },
                                    )
                                }
                            }
                        }
                    } else {
                        val selectedCount = activeSelectedSources.size
                        Box {
                            Row(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(if (selectedCount > 0) colors.activeIndicator else colors.chipFill)
                                    .border(0.7.dp, if (selectedCount > 0) colors.accent else colors.chipBorder, CircleShape)
                                    .clickable { showSourceMenu = true }
                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                Text(
                                    text = if (selectedCount == 0) "来源" else "来源 $selectedCount",
                                    color = colors.textPrimary,
                                    fontSize = 12.sp,
                                    fontWeight = if (selectedCount > 0) FontWeight.SemiBold else FontWeight.Medium,
                                    maxLines = 1,
                                )
                                Icon(Icons.Rounded.KeyboardArrowDown, contentDescription = "选择搜索来源", tint = colors.textSecondary, modifier = Modifier.size(15.dp))
                            }
                            DropdownMenu(
                                expanded = showSourceMenu,
                                onDismissRequest = { showSourceMenu = false },
                                modifier = Modifier.heightIn(max = 360.dp),
                            ) {
                                // 互斥默认项：点击重置系统默认并收起菜单
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            "默认（系统设置）",
                                            fontWeight = if (selectedCount == 0) FontWeight.Bold else FontWeight.Normal,
                                        )
                                    },
                                    trailingIcon = if (selectedCount == 0) {
                                        { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                                    } else null,
                                    onClick = {
                                        selectedSourcesByKind = selectedSourcesByKind - kind
                                        showSourceMenu = false
                                    },
                                )
                                if (availableSourcesForKind.isEmpty()) {
                                    DropdownMenuItem(
                                        text = {
                                            Text(
                                                if (isLoadingSources) "正在加载来源…" else "暂无可用来源",
                                                color = colors.textMuted,
                                                fontSize = 13.sp,
                                            )
                                        },
                                        enabled = false,
                                        onClick = {},
                                    )
                                } else {
                                    HorizontalDivider()
                                    // 多选具体来源：勾选后保持菜单展开，支持连续多选（对齐 #67）
                                    availableSourcesForKind.forEach { src ->
                                        val picked = src.id in activeSelectedSources
                                        DropdownMenuItem(
                                            leadingIcon = {
                                                NativeEntityLogo(
                                                    kind = "media_source",
                                                    value = src.id,
                                                    size = 18.dp,
                                                    cornerRadius = 4.dp,
                                                )
                                            },
                                            text = {
                                                Text(
                                                    src.displayName,
                                                    fontWeight = if (picked) FontWeight.SemiBold else FontWeight.Normal,
                                                )
                                            },
                                            trailingIcon = if (picked) {
                                                { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                                            } else null,
                                            onClick = {
                                                val current = activeSelectedSources
                                                val updated = if (picked) current - src.id else current + src.id
                                                selectedSourcesByKind = if (updated.isEmpty()) {
                                                    selectedSourcesByKind - kind
                                                } else {
                                                    selectedSourcesByKind + (kind to updated)
                                                }
                                            },
                                        )
                                    }
                                    if (selectedCount > 0) {
                                        HorizontalDivider()
                                        DropdownMenuItem(
                                            text = { Text("清除来源筛选", color = colors.danger) },
                                            onClick = {
                                                selectedSourcesByKind = selectedSourcesByKind - kind
                                                showSourceMenu = false
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            playError?.let { err ->
                Text(
                    text = err,
                    color = colors.warning,
                    fontSize = 12.sp,
                    modifier = Modifier.padding(horizontal = margin, vertical = 6.dp),
                )
            }

            Spacer(Modifier.height(10.dp))
            if (isSearching) {
                if (kind == "person") {
                    NativePersonGridSkeleton(
                        columns = columns,
                        contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                        modifier = Modifier.weight(1f),
                    )
                } else {
                    NativePosterGridSkeleton(
                        columns = if (kind == "music") musicCols else columns,
                        aspectRatio = if (kind == "music") 1f else 2f / 3f,
                        inPanel = kind == "music",
                        contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                        modifier = Modifier.weight(1f),
                    )
                }
            } else if (query.isBlank()) {
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = margin)
                        .padding(bottom = bottomOverlayInset + 20.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (searchHistory.isNotEmpty()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Icon(Icons.Rounded.History, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(18.dp))
                                Text("搜索历史", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                            }
                            TextButton(
                                onClick = {
                                    searchHistory = GlobalSearchHistoryStore.clear(context, historyScopeKey)
                                },
                            ) {
                                Text("清空", color = colors.textMuted, fontSize = 13.sp)
                            }
                        }
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            searchHistory.forEach { kw ->
                                Row(
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(colors.chipFill)
                                        .border(0.7.dp, colors.chipBorder, CircleShape)
                                        .clickable {
                                            query = kw
                                            keyboardController?.hide()
                                            submitTriggerNonce++
                                        }
                                        .padding(start = 12.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    Text(
                                        text = kw,
                                        color = colors.textPrimary,
                                        fontSize = 13.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Box(
                                        modifier = Modifier
                                            .size(22.dp)
                                            .clip(CircleShape)
                                            .clickable {
                                                searchHistory = GlobalSearchHistoryStore.remove(context, historyScopeKey, kw)
                                            },
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(
                                            Icons.Rounded.Close,
                                            contentDescription = "删除历史 $kw",
                                            tint = colors.textMuted,
                                            modifier = Modifier.size(13.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Icon(Icons.Rounded.LocalFireDepartment, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                        Text("热门搜索", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                    }
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        quickTags.forEach { kw ->
                            NativeAdaptivePill(
                                kw,
                                selected = false,
                                onClick = {
                                    query = kw
                                    keyboardController?.hide()
                                    submitTriggerNonce++
                                },
                            )
                        }
                    }
                    Text(
                        text = "切换上方分类胶囊可精准检索各类内容",
                        color = colors.textMuted,
                        fontSize = 12.sp,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            } else if (searchError != null) {
                Column(
                    modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = margin),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Icon(Icons.Rounded.ErrorOutline, contentDescription = null, tint = colors.warning, modifier = Modifier.size(44.dp))
                    Spacer(Modifier.height(10.dp))
                    Text(
                        text = searchError ?: "搜索失败，请检查网络连接",
                        color = colors.textSecondary,
                        fontSize = 14.sp,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(14.dp))
                    Button(
                        onClick = { submitTriggerNonce++ },
                        colors = ButtonDefaults.buttonColors(
                            containerColor = colors.accent,
                            contentColor = colors.primaryButtonFg,
                        ),
                        shape = CircleShape,
                    ) {
                        Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("重试", fontWeight = FontWeight.Bold)
                    }
                }
            } else if (results.isEmpty()) {
                Column(
                    modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = margin),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted.copy(alpha = 0.55f), modifier = Modifier.size(44.dp))
                    Spacer(Modifier.height(10.dp))
                    Text(
                        text = "未找到与「$query」匹配的内容",
                        color = colors.textMuted,
                        fontSize = 14.sp,
                    )
                    if (onOpenResourceSearch != null) {
                        Spacer(Modifier.height(14.dp))
                        Button(
                            onClick = {
                                keyboardController?.hide()
                                onOpenResourceSearch(query.trim())
                            },
                            colors = ButtonDefaults.buttonColors(
                                containerColor = colors.accent,
                                contentColor = colors.primaryButtonFg,
                            ),
                            shape = CircleShape,
                        ) {
                            Icon(Icons.Rounded.Search, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(moviePilotText("去站点搜资源"), fontWeight = FontWeight.Bold)
                        }
                    }
                }
            } else if (kind == "person") {
                LazyVerticalGrid(
                    state = searchState.personGridState,
                    columns = GridCells.Fixed(columns),
                    contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    itemsIndexed(results, key = { idx, it -> "${it.source}:${it.resolvedId}_$idx" }) { _, item ->
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            modifier = Modifier.clickable {
                                val targetId = item.mediaId ?: item.tmdbId?.toString() ?: item.resolvedId
                                if (onOpenMusicArtist != null && (item.source.equals("musicbrainz", ignoreCase = true) || item.musicType.equals("artist", ignoreCase = true))) {
                                    onOpenMusicArtist(targetId, item.title, item.source.ifBlank { "musicbrainz" })
                                } else {
                                    onOpenPerson(
                                        com.moviepilot.rustbridge.MediaPersonDto(
                                            id = targetId,
                                            name = item.title,
                                            profilePath = item.posterPath,
                                            source = item.source,
                                        ),
                                    )
                                }
                            },
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(86.dp)
                                    .clip(CircleShape)
                                    .background(colors.chipFill)
                                    .border(0.8.dp, colors.chipBorder, CircleShape),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(Icons.Rounded.Person, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(34.dp))
                                if (!item.posterPath.isNullOrBlank()) {
                                    AsyncImage(model = item.posterPath, contentDescription = item.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                }
                            }
                            Spacer(Modifier.height(6.dp))
                            Text(item.title, color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    if (isLoadingMore) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "person_loading_more") {
                            Box(modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = colors.accent)
                            }
                        }
                    }
                }
            } else if (kind == "music") {
                LazyVerticalGrid(
                    state = searchState.musicGridState,
                    columns = GridCells.Fixed(musicCols),
                    contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    itemsIndexed(results, key = { idx, it -> "${it.source}:${it.resolvedId}_$idx" }) { idx, item ->
                        val isMusicArtist = item.musicType.equals("artist", ignoreCase = true)
                        val resolvedAlbumId = item.albumId ?: item.mediaId ?: item.resolvedId
                        val albumSeed = MusicAlbumDto(
                            id = resolvedAlbumId,
                            albumId = resolvedAlbumId,
                            title = item.title,
                            artist = item.subtitle.orEmpty(),
                            year = item.year,
                            coverUrl = item.posterPath,
                            source = item.source.ifBlank { "musicbrainz" },
                            voteAverage = item.voteAverage,
                            overview = item.overview,
                        )
                        CinematicPanel(
                            padding = 10.dp,
                            cornerRadius = 18.dp,
                            modifier = Modifier.clickable {
                                if (isMusicArtist && onOpenMusicArtist != null) {
                                    onOpenMusicArtist(
                                        item.mediaId ?: item.resolvedId,
                                        item.title,
                                        item.source.ifBlank { "musicbrainz" },
                                    )
                                } else if (onOpenMusicAlbum != null && (!item.albumId.isNullOrBlank() || !item.mediaId.isNullOrBlank())) {
                                    onOpenMusicAlbum(albumSeed)
                                } else {
                                    playMusicResultAt(idx)
                                }
                            },
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .aspectRatio(1f)
                                        .clip(RoundedCornerShape(13.dp))
                                        .background(Brush.linearGradient(listOf(colors.accent.copy(alpha = 0.55f), Color(0xFF281F3D)))),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        if (isMusicArtist) Icons.Rounded.Person else Icons.Rounded.MusicNote,
                                        contentDescription = null,
                                        tint = Color.White.copy(alpha = 0.72f),
                                        modifier = Modifier.size(38.dp),
                                    )
                                    if (!item.posterPath.isNullOrBlank()) {
                                        AsyncImage(model = item.posterPath, contentDescription = item.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                    }
                                    if (!isMusicArtist) {
                                        Box(
                                            modifier = Modifier
                                                .align(Alignment.BottomEnd)
                                                .padding(7.dp)
                                                .size(32.dp)
                                                .clip(CircleShape)
                                                .background(Color.Black.copy(alpha = 0.65f))
                                                .clickable { playMusicResultAt(idx) },
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Icon(
                                                Icons.Rounded.PlayArrow,
                                                contentDescription = "播放 ${item.title}",
                                                tint = Color.White,
                                                modifier = Modifier.size(18.dp),
                                            )
                                        }
                                    }
                                }
                                Text(item.title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                val sub = listOfNotNull(
                                    if (isMusicArtist) "艺人" else null,
                                    item.subtitle?.takeIf { it.isNotBlank() },
                                    item.year.takeIf { it.isNotBlank() },
                                ).joinToString(" · ")
                                if (sub.isNotBlank()) {
                                    Text(
                                        text = if (resolvingMusicId == item.resolvedId) "正在匹配音轨…" else sub,
                                        color = if (resolvingMusicId == item.resolvedId) colors.accent else colors.textSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                    if (isLoadingMore) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "music_loading_more") {
                            Box(modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = colors.accent)
                            }
                        }
                    }
                }
            } else {
                val audioLibItems = remember(results, kind) {
                    if (kind == "library") results.filter { it.type == "音乐" } else emptyList()
                }
                LazyVerticalGrid(
                    state = searchState.posterGridState,
                    columns = GridCells.Fixed(columns),
                    contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    itemsIndexed(results, key = { idx, it -> "${it.source}:${it.resolvedId}_$idx" }) { _, item ->
                        val isCollectionItem = kind == "collection" || item.type == "合集" || !item.collectionId.isNullOrBlank()
                        NativePosterCard(
                            title = item.title,
                            year = item.year,
                            posterUrl = item.posterPath,
                            voteAverage = item.voteAverage,
                            inLibrary = item.inLibrary || kind == "library",
                            onClick = {
                                val hasServerTarget = !item.serverItemId.isNullOrBlank() && !item.serverName.isNullOrBlank()
                                if (isCollectionItem) {
                                    collectionSheetTarget = item
                                } else if (kind == "library" && MoviePilotRepository.isTvType(item.type) && (hasServerTarget || !item.mediaId.isNullOrBlank())) {
                                    seriesPickerTarget = item.copy(
                                        serverItemId = item.serverItemId ?: item.mediaId,
                                    )
                                } else if (kind == "library" && item.type == "音乐") {
                                    scope.launch {
                                        playError = null
                                        val itemId = item.serverItemId ?: item.mediaId.orEmpty()
                                        val srv = item.serverName
                                        val manifest = if (itemId.isNotBlank()) repository.fetchVideoStreamInfo(itemId, srv) else null
                                        if (manifest != null) {
                                            val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                            val audioQueue = audioLibItems.mapIndexed { qIdx, aItem ->
                                                val aId = aItem.serverItemId ?: aItem.mediaId.orEmpty()
                                                val aSrv = aItem.serverName ?: manifest.server
                                                MediaPlaybackRequest(
                                                    url = "",
                                                    title = aItem.title,
                                                    subtitle = aItem.subtitle ?: aSrv,
                                                    artworkUrl = aItem.posterPath,
                                                    isAudio = true,
                                                    itemId = aId,
                                                    server = aSrv,
                                                    queueIndex = qIdx,
                                                    lazySpec = QueueTrackSpec.MediaServerItem(aId, aSrv),
                                                )
                                            }
                                            val curQIdx = audioLibItems.indexOfFirst { it.resolvedId == item.resolvedId }.coerceAtLeast(0)
                                            onPlayLibraryItem(
                                                MediaPlaybackRequest(
                                                    url = manifest.contentUrl,
                                                    title = manifest.title.ifBlank { item.title },
                                                    subtitle = item.subtitle ?: manifest.server,
                                                    artworkUrl = item.posterPath,
                                                    isAudio = true,
                                                    lyricsLrc = lrc,
                                                    headers = manifest.headers,
                                                    itemId = manifest.itemId,
                                                    server = manifest.server,
                                                    mediaSourceId = manifest.mediaSourceId.orEmpty(),
                                                    queue = audioQueue,
                                                    queueIndex = curQIdx,
                                                ),
                                            )
                                        } else {
                                            onOpenMedia(item)
                                        }
                                    }
                                } else if (kind == "library" && hasServerTarget) {
                                    onOpenMedia(item)
                                } else if (kind == "library") {
                                    scope.launch {
                                        playError = null
                                        val itemId = item.mediaId ?: item.tmdbId?.toString().orEmpty()
                                        val manifest = if (itemId.isNotBlank()) repository.fetchVideoStreamInfo(itemId, null) else null
                                        if (manifest != null) {
                                            val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                            onPlayLibraryItem(
                                                MediaPlaybackRequest(
                                                    url = manifest.contentUrl,
                                                    title = manifest.title.ifBlank { item.title },
                                                    artworkUrl = item.posterPath,
                                                    isAudio = manifest.mediaType == "audio",
                                                    lyricsLrc = lrc,
                                                    headers = manifest.headers,
                                                    sameOriginHeaders = manifest.sameOriginHeaders,
                                                    streamHeaders = manifest.streamHeaders,
                                                    proxyFallbackUrl = manifest.proxyFallbackUrl,
                                                    activeRouteKind = manifest.activeRouteKind,
                                                    fallbackRoutes = manifest.fallbackRoutes,
                                                    originUrl = manifest.originUrl,
                                                    itemId = manifest.itemId,
                                                    server = manifest.server,
                                                    serverType = manifest.serverType,
                                                    mediaSourceId = manifest.mediaSourceId.orEmpty(),
                                                    playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease,
                                                    progressSyncMode = manifest.progressSyncMode,
                                                    resumePositionMs = manifest.resumePositionMs,
                                                    chapters = manifest.chapters,
                                                    subtitles = manifest.subtitles.map {
                                                        SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                                                    },
                                                ),
                                            )
                                        } else {
                                            onOpenMedia(item)
                                        }
                                    }
                                } else {
                                    onOpenMedia(item)
                                }
                            },
                        )
                    }
                    if (isLoadingMore) {
                        item(span = { GridItemSpan(maxLineSpan) }, key = "poster_loading_more") {
                            Box(modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = colors.accent)
                            }
                        }
                    }
                }
            }
        }
    }

    seriesPickerTarget?.let { target ->
        QuickSeriesEpisodePickerSheet(
            cardItem = target,
            repository = repository,
            onDismiss = { seriesPickerTarget = null },
            onOpenDetail = { onOpenMedia(target) },
            onPlayEpisode = onPlayLibraryItem,
        )
    }

    collectionSheetTarget?.let { colItem ->
        CollectionDetailSheet(
            collection = colItem,
            repository = repository,
            onDismiss = { collectionSheetTarget = null },
            onOpenMedia = { work ->
                collectionSheetTarget = null
                onOpenMedia(work)
            },
        )
    }
}

/** 原生合集作品展示半屏页（调用 `GET /api/v1/tmdb/collection/{collection_id}` 加载合集内全部作品）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CollectionDetailSheet(
    collection: MediaCardItem,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val columns = AdaptiveDeviceLayout.posterGridColumns().coerceAtMost(4)
    val collectionId = collection.collectionId ?: collection.mediaId ?: collection.tmdbId?.toString().orEmpty()
    var works by remember(collectionId) { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var isLoading by remember(collectionId) { mutableStateOf(true) }

    LaunchedEffect(collectionId) {
        isLoading = true
        works = if (collectionId.isNotBlank()) repository.fetchTmdbCollection(collectionId, page = 1, count = 24) else emptyList()
        isLoading = false
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 580.dp)
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = collection.title.ifBlank { "影视合集" },
                color = colors.textPrimary,
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (collection.overview.isNotBlank()) {
                Text(
                    text = collection.overview,
                    color = colors.textSecondary,
                    fontSize = 13.sp,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            when {
                isLoading -> {
                    Box(
                        modifier = Modifier.fillMaxWidth().height(180.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        CircularProgressIndicator(color = colors.accent, strokeWidth = 2.5.dp)
                    }
                }
                works.isEmpty() -> {
                    Box(
                        modifier = Modifier.fillMaxWidth().height(160.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("暂无可展示的合集作品", color = colors.textMuted, fontSize = 14.sp)
                    }
                }
                else -> {
                    LazyVerticalGrid(
                        columns = GridCells.Fixed(columns),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                        contentPadding = PaddingValues(bottom = 18.dp),
                        modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    ) {
                        itemsIndexed(works, key = { idx, it -> "${it.source}:${it.resolvedId}_$idx" }) { _, work ->
                            NativePosterCard(
                                title = work.title,
                                year = work.year,
                                posterUrl = work.posterPath,
                                voteAverage = work.voteAverage,
                                inLibrary = work.inLibrary,
                                onClick = { onOpenMedia(work) },
                            )
                        }
                    }
                }
            }
        }
    }
}

/**
 * 独立音乐探索页（对应 `moviepilot://music`，完整支持豆瓣音乐 / 本周榜单 / 热门专辑 / 近期新发四大榜单与专辑详情直达）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MusicDiscoveryScreen(
    onBack: () -> Unit,
    onPlayAudio: (MediaPlaybackRequest) -> Unit,
    onOpenAlbum: ((MusicAlbumDto) -> Unit)? = null,
    repository: MoviePilotRepository? = null,
) {
    val musicFeatureEnabled = repository?.musicEnabled?.collectAsState()?.value ?: true
    val colors = LocalMoviePilotColors.current
    val snackbar = LocalSnackbarHostState.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val cols = AdaptiveDeviceLayout.squareGridColumns()
    val scope = rememberCoroutineScope()

    val feeds = remember {
        listOf(
            "douban" to "豆瓣音乐",
            "weekly" to "本周榜单",
            "popular" to "热门专辑",
            "latest" to "近期新发",
        )
    }
    var selectedFeedKey by rememberSaveable { mutableStateOf("douban") }
    var filterKeyword by rememberSaveable { mutableStateOf("") }
    var albums by remember(selectedFeedKey) {
        mutableStateOf(repository?.cachedExplore?.get("music|$selectedFeedKey")?.musicAlbums.orEmpty())
    }
    var isLoading by remember(repository, selectedFeedKey) {
        mutableStateOf(repository != null && albums.isEmpty())
    }
    var isRefreshing by remember { mutableStateOf(false) }
    var resolvingAlbumId by remember { mutableStateOf<String?>(null) }
    var tip by remember { mutableStateOf<String?>(null) }

    suspend fun loadFeed(force: Boolean) {
        if (repository == null) {
            isLoading = false
            isRefreshing = false
            return
        }
        val cacheKey = "music|$selectedFeedKey"
        if (!force) {
            val cached = repository.cachedExplore[cacheKey]?.musicAlbums
            if (!cached.isNullOrEmpty()) {
                albums = cached
                isLoading = false
                isRefreshing = false
                return
            }
        }
        if (albums.isEmpty()) isLoading = true
        val fetched = repository.fetchMusicFeed(selectedFeedKey, 1)
        albums = fetched
        repository.cachedExplore[cacheKey] = ExploreSessionSnapshot(
            musicAlbums = fetched,
            page = 1,
            hasMore = false,
        )
        isLoading = false
        isRefreshing = false
    }

    val refreshMusic: () -> Unit = {
        if (!isRefreshing && !isLoading) {
            isRefreshing = true
            scope.launch {
                try {
                    loadFeed(force = true)
                } finally {
                    isRefreshing = false
                }
            }
        }
    }

    LaunchedEffect(repository, selectedFeedKey) {
        loadFeed(force = false)
    }

    val albumItems = remember(albums) { buildMusicAlbumLazyItems(albums) }
    val filteredAlbums = remember(albumItems, filterKeyword) {
        val kw = filterKeyword.trim().lowercase()
        if (kw.isEmpty()) {
            albumItems
        } else {
            albumItems.filter { entry ->
                entry.album.title.lowercase().contains(kw) || entry.album.artist.lowercase().contains(kw)
            }
        }
    }
    val feedIdx = feeds.indexOfFirst { it.first == selectedFeedKey }.coerceAtLeast(0)

    ExpressiveTintedScaffold(
        title = "音乐探索",
        onBack = onBack,
        headerExtra = {
            ExpressivePillTabRow(
                tabs = feeds.map { it.second },
                selectedIndex = feedIdx,
                onSelect = { idx -> selectedFeedKey = feeds[idx].first },
                scrollable = true,
                onTintedHeader = true,
            )
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Spacer(Modifier.height(12.dp))
            CinematicPanel(padding = 11.dp, cornerRadius = 22.dp, showsShadow = false, modifier = Modifier.padding(horizontal = margin)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                    Box(modifier = Modifier.weight(1f)) {
                        if (filterKeyword.isEmpty()) Text("筛选专辑或艺人名称", color = colors.textMuted, fontSize = 14.sp)
                        BasicTextField(
                            value = filterKeyword,
                            onValueChange = { filterKeyword = it },
                            singleLine = true,
                            textStyle = TextStyle(color = colors.textPrimary, fontSize = 14.sp),
                            cursorBrush = SolidColor(colors.accent),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (filterKeyword.isNotEmpty()) {
                        IconButton(onClick = { filterKeyword = "" }) {
                            Icon(Icons.Rounded.Close, contentDescription = "清除", tint = colors.textMuted, modifier = Modifier.size(16.dp))
                        }
                    }
                }
            }

            tip?.let { msg ->
                Text(msg, color = colors.warning, fontSize = 12.sp, modifier = Modifier.padding(horizontal = margin, vertical = 6.dp))
            }

            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = refreshMusic,
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                if (isLoading && filteredAlbums.isEmpty()) {
                    NativePosterGridSkeleton(
                        columns = cols,
                        aspectRatio = 1f,
                        inPanel = true,
                        contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = bottomOverlayInset + 24.dp),
                        modifier = Modifier.fillMaxSize(),
                    )
                } else if (!isLoading && filteredAlbums.isEmpty()) {
                    Box(modifier = Modifier.fillMaxSize().padding(horizontal = margin, vertical = 20.dp), contentAlignment = Alignment.TopCenter) {
                        CinematicPanel(padding = 24.dp, showsShadow = false) {
                            Text("暂无匹配的音乐专辑，可切换上方榜单或下拉刷新。", color = colors.textSecondary, fontSize = 14.sp)
                        }
                    }
                } else {
                    LazyVerticalGrid(
                        columns = GridCells.Fixed(cols),
                        contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = bottomOverlayInset + 24.dp),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        items(filteredAlbums, key = { it.key }) { entry ->
                            val album = entry.album
                            val isResolvingThis = resolvingAlbumId == album.id
                            CinematicPanel(
                                padding = 11.dp,
                                cornerRadius = 18.dp,
                                modifier = Modifier.clickable(enabled = resolvingAlbumId == null) {
                                    if (onOpenAlbum != null) {
                                        onOpenAlbum(album)
                                    } else {
                                        scope.launch {
                                            resolvingAlbumId = album.id
                                            tip = null
                                            val manifest = repository?.fetchMusicStreamInfo(album.title, album.artist.ifBlank { null }, album.title)
                                            resolvingAlbumId = null
                                            if (manifest != null) {
                                                val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                                onPlayAudio(
                                                    MediaPlaybackRequest(
                                                        url = manifest.contentUrl,
                                                        title = manifest.title.ifBlank { album.title },
                                                        subtitle = album.artist,
                                                        albumTitle = album.title,
                                                        artworkUrl = album.coverUrl,
                                                        isAudio = true,
                                                        lyricsLrc = lrc,
                                                        headers = manifest.headers,
                                                        sameOriginHeaders = manifest.sameOriginHeaders,
                                                        streamHeaders = manifest.streamHeaders,
                                                        proxyFallbackUrl = manifest.proxyFallbackUrl,
                                                        activeRouteKind = manifest.activeRouteKind,
                                                        fallbackRoutes = manifest.fallbackRoutes,
                                                        originUrl = manifest.originUrl,
                                                        itemId = manifest.itemId,
                                                        server = manifest.server,
                                                        mediaSourceId = manifest.mediaSourceId.orEmpty(),
                                                    ),
                                                )
                                            } else {
                                                tip = "未在媒体服务器中匹配到「${album.title}」的音频文件"
                                            }
                                        }
                                    }
                                },
                            ) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Box(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .aspectRatio(1f)
                                            .clip(RoundedCornerShape(14.dp))
                                            .background(Brush.linearGradient(listOf(colors.accent, colors.pink.copy(alpha = 0.7f)))),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = Color.White, modifier = Modifier.size(44.dp))
                                        if (!album.coverUrl.isNullOrBlank()) {
                                            AsyncImage(model = album.coverUrl, contentDescription = album.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                        }
                                        if (album.voteAverage > 0.0) {
                                            Box(
                                                modifier = Modifier
                                                    .align(Alignment.TopEnd)
                                                    .padding(6.dp)
                                                    .clip(CircleShape)
                                                    .background(Color.Black.copy(alpha = 0.64f))
                                                    .padding(horizontal = 6.dp, vertical = 2.dp),
                                            ) {
                                                Text("%.1f".format(album.voteAverage), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                                            }
                                        }
                                    }
                                    Text(album.title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(
                                        if (isResolvingThis) "正在匹配媒体库音轨…" else listOfNotNull(album.artist.ifBlank { null }, album.year.ifBlank { null }).joinToString(" · "),
                                        color = if (isResolvingThis) colors.accent else colors.textSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 1,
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
}
