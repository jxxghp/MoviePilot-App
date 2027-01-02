package com.moviepilot.feature.discover

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.MenuBook
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material.icons.rounded.VisibilityOff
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
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativePosterCard
import com.moviepilot.designsystem.NativeSectionHeader
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.NativeUnplayedCountBadge
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.petCardEdge
import com.moviepilot.designsystem.rememberForegroundRevision
import com.moviepilot.designsystem.rememberIsResumed
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.designsystem.rememberReduceMotionEnabled
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.media.bluray.BlurayNative
import com.moviepilot.media.bluray.BlurayProbe
import com.moviepilot.media.bluray.BlurayProbeResult
import com.moviepilot.rustbridge.ContinueWatchingItem
import com.moviepilot.rustbridge.InvalidatedContentKind
import com.moviepilot.rustbridge.LOCAL_LIBRARY
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaPlaybackManifestDto
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerClientDto
import com.moviepilot.rustbridge.MediaServerItemDetailDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.PlaybackChapterDto
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** 单个分库的最新入库横栏数据结构。 */
private data class LibraryLatestShelf(
    val library: MediaServerLibraryDto,
    val items: List<MediaServerBrowseItemDto>,
    val isMusic: Boolean,
)

/** 蓝光卡片点击后待确认的续播上下文。 */
private data class LibraryPendingBlurayContinue(
    val item: ContinueWatchingItem,
    val manifest: MediaPlaybackManifestDto,
    val siblingBundle: Triple<MediaServerItemDetailDto, List<MediaServerBrowseItemDto>, Int>?,
    val presence: BlurayProbeResult,
    val posterUrl: String?,
)

private const val LIBRARY_HOME_CONSUMER = "library_home"
private const val LIBRARY_HOME_STALE_MS = 5 * 60_000L
private val LIBRARY_HOME_INVALIDATIONS = setOf(InvalidatedContentKind.Library)

private val MUSIC_LIBRARY_NAME_KEYWORDS = listOf(
    "音乐", "music", "无损", "歌曲", "唱片", "专辑", "flac", "hi-res", "hires", "audio", "ost",
)

private fun isUntypedOrMixedLibraryType(rawType: String): Boolean {
    val t = rawType.trim().lowercase()
    return t.isEmpty() || t in setOf("mixed", "未知", "unknown", "other", "folder")
}

private fun isMusicLibraryDto(lib: MediaServerLibraryDto): Boolean {
    val t = lib.type.trim().lowercase()
    if (t in setOf("music", "音乐", "audio", "musicalbum", "music_album", "musicvideos", "音频", "音乐专辑") ||
        lib.serverType.equals("navidrome", ignoreCase = true)
    ) {
        return true
    }
    if (isUntypedOrMixedLibraryType(lib.type)) {
        val lowerName = lib.name.trim().lowercase()
        return MUSIC_LIBRARY_NAME_KEYWORDS.any { lowerName.contains(it) }
    }
    return false
}

/** 根据分库条目类型与媒体类型判断是否为音乐专辑、曲目或艺人，避免未知类型音乐库回退为电影竖卡。 */
private fun isMusicBrowseItemDto(entry: MediaServerBrowseItemDto): Boolean {
    val itemType = entry.type.trim().lowercase()
    val mediaType = entry.mediaType.trim().lowercase()
    return itemType in setOf(
        "musicalbum", "music_album", "album", "audio", "track", "song",
        "musicartist", "artist", "musicvideo", "playlist", "music", "音乐", "音频", "音乐专辑",
    ) ||
        mediaType in setOf("music", "音乐", "audio", "音频", "音乐专辑") ||
        entry.serverType.equals("navidrome", ignoreCase = true)
}

/** 判断条目是否明确属于电影或剧集，防止混杂名称的影视库被误判为音乐库。 */
private fun isVideoBrowseItemDto(entry: MediaServerBrowseItemDto): Boolean {
    val itemType = entry.type.trim().lowercase()
    return itemType in setOf("movie", "series", "season", "episode", "电影", "电视剧")
}

/** 与媒体库浏览页一致：按分库类型限定首屏查询范围，避免普通分库混入合集。 */
private fun libraryBrowseItemType(rawType: String): String = when (rawType.trim().lowercase()) {
    "movie", "movies", "电影" -> "Movie"
    "tv", "tvshows", "series", "show", "电视剧" -> "Series"
    "music", "audio", "musicalbum", "music_album", "musicvideos", "音乐", "音频", "音乐专辑" -> "MusicAlbum"
    "boxset", "boxsets", "collection", "collections", "合集", "系列" -> "BoxSet"
    else -> "Movie,Series,MusicAlbum"
}

/**
 * 原生「片库」影院主页（1:1 对齐 iOS `NativeLibraryHomePage` 与鸿蒙 `HarmonyLibraryHomePage`）：
 * - 按「继续观看 → 我的收藏（紧凑横向卡）→ 我的媒体库 → 各分库最新入库（无分库返回时自动回退聚合最新入库）」排布；
 * - 多媒体服务器时顶栏提供无缝切换胶囊并持久化偏好，单服务器保持极简；
 * - 完整保留蓝光原盘续播探测、长按快速收藏/已看/删除及手机/平板响应式尺寸适配。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun LibraryHomeScreen(
    repository: MoviePilotRepository,
    isAdmin: Boolean = false,
    onOpenMedia: (MediaCardItem) -> Unit,
    onOpenMediaLibrary: (MediaServerLibraryDto) -> Unit,
    onOpenServerDetail: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onOpenFavoritesAll: () -> Unit,
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
    onOpenMediaServersSettings: (() -> Unit)? = null,
    probeBlurayReachable: suspend (embyPath: String) -> Boolean = { false },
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
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    val snackbar = LocalSnackbarHostState.current
    val haptic = LocalHapticFeedback.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val posterWidth = AdaptiveDeviceLayout.discoverPosterWidth()
    val landscapeCardWidth = AdaptiveDeviceLayout.discoverLandscapeCardWidth()
    val compactLandscapeCardWidth = AdaptiveDeviceLayout.discoverCompactLandscapeCardWidth()
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val session by repository.session.collectAsState()
    val foregroundRevision = rememberForegroundRevision()
    val isResumed = rememberIsResumed()
    val reduceMotion = rememberReduceMotionEnabled()

    LaunchedEffect(scrollToTopNonce) {
        if (scrollToTopNonce > 0) {
            if (reduceMotion) listState.scrollToItem(0) else listState.animateScrollToItem(0)
        }
    }

    val cached = remember { repository.cachedDiscover }
    var continueItems by remember {
        mutableStateOf(
            cached?.continueWatching.orEmpty().filterNot {
                MoviePilotRepository.isMusicContinueWatchingItem(type = it.type, serverType = it.serverType)
            },
        )
    }
    var mediaLibraries by remember { mutableStateOf(cached?.libraries.orEmpty()) }
    var serverClients by remember { mutableStateOf<List<MediaServerClientDto>>(emptyList()) }
    var perLibraryShelves by remember { mutableStateOf<List<LibraryLatestShelf>>(emptyList()) }
    var fallbackLatestItems by remember { mutableStateOf(cached?.latestItems.orEmpty()) }
    var favoriteItems by remember { mutableStateOf(cached?.favoriteItems.orEmpty()) }

    var isInitialLoading by remember { mutableStateOf(mediaLibraries.isEmpty() && continueItems.isEmpty() && fallbackLatestItems.isEmpty()) }
    var isRefreshing by remember { mutableStateOf(false) }
    var isLoadingShelves by remember { mutableStateOf(false) }
    var syncedAtMs by remember { mutableLongStateOf(0L) }
    var favoriteRevision by remember(repository) { mutableIntStateOf(0) }
    var shelfRevision by remember(repository) { mutableIntStateOf(0) }
    var pendingDeleteServerCard by remember { mutableStateOf<Triple<String, String, String>?>(null) }
    var pendingBlurayContinue by remember { mutableStateOf<LibraryPendingBlurayContinue?>(null) }
    val blurayPresence = remember { mutableStateMapOf<String, BlurayProbeResult>() }
    val blurayProbedKeys = remember { mutableSetOf<String>() }
    val discUnavailable = moviePilotText("原盘路径不可访问，已直接继续播放")

    val favoriteKeySet = remember(favoriteItems) {
        favoriteItems.mapNotNull { card ->
            val id = card.serverItemId ?: card.mediaId
            val srv = card.serverName.orEmpty()
            if (id.isNullOrBlank() || srv.isBlank()) null else "$srv::$id"
        }.toSet()
    }

    val visibleMediaLibraries = remember(mediaLibraries, musicFeatureEnabled) {
        mediaLibraries.filter {
            repository.allowsMediaType(it.type) && (musicFeatureEnabled || !isMusicLibraryDto(it))
        }
    }
    /** 汇总所有可切换媒体服务器（优先采用已绑定优先顺序的服务器，再补全客户端列表含本地媒体库）。 */
    val orderedServerClients = remember(serverClients, visibleMediaLibraries, continueItems, musicFeatureEnabled) {
        val visibleClients = serverClients.filter {
            it.name.isNotBlank() && (musicFeatureEnabled || !it.type.equals("navidrome", ignoreCase = true))
        }
        val byName = LinkedHashMap<String, MediaServerClientDto>()
        visibleMediaLibraries.forEach { lib ->
            if (lib.server.isNotBlank() && !byName.containsKey(lib.server)) {
                val clientType = visibleClients.firstOrNull { it.name == lib.server }?.type?.ifBlank { null }
                    ?: lib.serverType.ifBlank { if (lib.server == LOCAL_LIBRARY) "local" else lib.server }
                byName[lib.server] = MediaServerClientDto(name = lib.server, type = clientType)
            }
        }
        visibleClients.forEach { cli ->
            if (!byName.containsKey(cli.name)) {
                byName[cli.name] = cli
            }
        }
        continueItems.forEach { cw ->
            if (cw.server.isNotBlank() && !byName.containsKey(cw.server)) {
                byName[cw.server] = MediaServerClientDto(
                    name = cw.server,
                    type = cw.serverType.ifBlank { if (cw.server == LOCAL_LIBRARY) "local" else cw.server },
                )
            }
        }
        byName.values.toList()
    }
    val libraryPreferences = remember(context) { MediaServerLibraryPreferenceStore(context.applicationContext) }
    val librarySourceKey = remember(repository, session) {
        libraryPreferences.key((session as? SessionState.Authenticated)?.let(repository::playbackStorageKey), "", "")
    }
    var librarySource by remember(librarySourceKey) { mutableStateOf(libraryPreferences.selection(librarySourceKey)) }
    val activeServerClient = remember(orderedServerClients, librarySource) {
        orderedServerClients.firstOrNull { it.name == librarySource } ?: orderedServerClients.firstOrNull()
    }
    val activeLibrarySource = activeServerClient?.name.orEmpty()

    val filteredLibraries = remember(visibleMediaLibraries, activeLibrarySource) {
        visibleMediaLibraries.filter { activeLibrarySource.isEmpty() || it.server == activeLibrarySource }
    }
    val visibleContinueItems = remember(continueItems, activeLibrarySource, musicFeatureEnabled) {
        continueItems.filter {
            repository.allowsMediaType(it.type) &&
                !MoviePilotRepository.isMusicContinueWatchingItem(type = it.type, serverType = it.serverType) &&
                (activeLibrarySource.isEmpty() || it.server == activeLibrarySource)
        }
    }
    val visibleFallbackLatest = remember(fallbackLatestItems, activeLibrarySource, musicFeatureEnabled) {
        fallbackLatestItems.filter {
            repository.allowsMediaType(it.type) &&
                (activeLibrarySource.isEmpty() || it.serverName.orEmpty() == activeLibrarySource)
        }
    }
    val visibleFavoriteItems = remember(favoriteItems, activeLibrarySource, musicFeatureEnabled) {
        favoriteItems.filter {
            repository.allowsMediaType(it.type) &&
                (activeLibrarySource.isEmpty() || it.serverName.orEmpty() == activeLibrarySource)
        }
    }
    val visiblePerLibraryShelves = remember(perLibraryShelves, activeLibrarySource, musicFeatureEnabled) {
        perLibraryShelves.filter { shelf ->
            (activeLibrarySource.isEmpty() || shelf.library.server == activeLibrarySource) &&
                (musicFeatureEnabled || !shelf.isMusic) &&
                shelf.items.isNotEmpty()
        }
    }

    suspend fun refreshFavorites() {
        val rev = ++favoriteRevision
        val fresh = repository.fetchFavoritePage() ?: return
        if (rev == favoriteRevision) favoriteItems = fresh.items
    }

    /** 并发拉取前 4 个可见分库的最新入库条目（按 `date_created desc` 排序），用单调代次防止旧请求覆盖新刷新。 */
    suspend fun loadPerLibraryLatest(libraries: List<MediaServerLibraryDto>) {
        val rev = ++shelfRevision
        val candidates = libraries.filter {
            it.server.isNotBlank() && it.id.isNotBlank() &&
                repository.allowsMediaType(it.type) &&
                (musicFeatureEnabled || !isMusicLibraryDto(it))
        }.take(4)
        if (candidates.isEmpty()) {
            if (rev == shelfRevision) perLibraryShelves = emptyList()
            return
        }
        isLoadingShelves = true
        try {
            val shelves = coroutineScope {
                candidates.map { lib ->
                    async {
                        val page = runCatching {
                            repository.fetchMediaServerBrowse(
                                server = lib.server,
                                libraryId = lib.id,
                                sortBy = "date_created",
                                sortOrder = "desc",
                                startIndex = 0,
                                limit = 12,
                                itemType = libraryBrowseItemType(lib.type),
                            )
                        }.getOrNull()
                        val filtered = page?.items.orEmpty().filter { repository.allowsMediaType(it.type) }
                        if (filtered.isEmpty()) {
                            null
                        } else {
                            val musicCount = filtered.count(::isMusicBrowseItemDto)
                            val hasVideo = filtered.any(::isVideoBrowseItemDto)
                            LibraryLatestShelf(
                                library = lib,
                                items = filtered,
                                isMusic = (isMusicLibraryDto(lib) && (!isUntypedOrMixedLibraryType(lib.type) || !hasVideo)) ||
                                    (musicCount * 2 >= filtered.size),
                            )
                        }
                    }
                }.awaitAll().filterNotNull()
            }
            if (rev == shelfRevision) {
                perLibraryShelves = shelves
            }
        } finally {
            if (rev == shelfRevision) {
                isLoadingShelves = false
            }
        }
    }

    /** 完整加载片库首页：继续观看、媒体库清单、分库最新入库、回退最新入库与收藏。 */
    suspend fun loadAll(showSpinner: Boolean = false) {
        if (showSpinner) isRefreshing = true
        try {
            coroutineScope {
                val clientsDef = async { repository.fetchMediaServerClients() }
                val continueDef = async {
                    repository.fetchContinueWatching().filterNot {
                        MoviePilotRepository.isMusicContinueWatchingItem(type = it.type, serverType = it.serverType)
                    }
                }
                val libsDef = async { repository.fetchMediaServerLibraries() }
                val latestDef = async { repository.fetchMediaServerLatest() }
                val favDef = async { refreshFavorites() }

                val loadedClients = clientsDef.await()
                val loadedContinue = continueDef.await()
                val loadedLibs = libsDef.await()
                val loadedLatest = latestDef.await()
                favDef.await()

                serverClients = loadedClients
                mediaLibraries = loadedLibs
                continueItems = loadedContinue
                fallbackLatestItems = loadedLatest
                isInitialLoading = false
                syncedAtMs = System.currentTimeMillis()

                // 解析当前生效的媒体服务器（含本地媒体库），并按该服务器拉取前 4 个分库最新条目
                val availableNames = buildList {
                    loadedLibs.forEach { lib ->
                        if (lib.server.isNotBlank() && repository.allowsMediaType(lib.type) &&
                            (musicFeatureEnabled || !isMusicLibraryDto(lib)) && !contains(lib.server)
                        ) {
                            add(lib.server)
                        }
                    }
                    loadedClients.forEach { cli ->
                        if (cli.name.isNotBlank() &&
                            (musicFeatureEnabled || !cli.type.equals("navidrome", ignoreCase = true)) &&
                            !contains(cli.name)
                        ) {
                            add(cli.name)
                        }
                    }
                }
                val resolvedSource = librarySource.takeIf { it in availableNames } ?: availableNames.firstOrNull().orEmpty()
                val targetLibs = loadedLibs.filter {
                    resolvedSource.isEmpty() || it.server == resolvedSource
                }
                loadPerLibraryLatest(targetLibs)
            }
        } finally {
            isInitialLoading = false
            isRefreshing = false
        }
    }

    LaunchedEffect(Unit) {
        val invalidated = repository.consumeContentInvalidations(LIBRARY_HOME_CONSUMER, LIBRARY_HOME_INVALIDATIONS).isNotEmpty()
        if (mediaLibraries.isEmpty() || invalidated || System.currentTimeMillis() - syncedAtMs > LIBRARY_HOME_STALE_MS) {
            loadAll(showSpinner = false)
        } else if (perLibraryShelves.isEmpty() && filteredLibraries.isNotEmpty()) {
            loadPerLibraryLatest(filteredLibraries)
        }
    }

    // 切换顶部媒体服务器或分库清单身份变化时，刷新对应分库的最新入库横栏（跳过下拉刷新中的重复并发请求）
    val visibleLibrarySignature = remember(visibleMediaLibraries) {
        visibleMediaLibraries.map { "${it.server}|${it.id}" }
    }
    LaunchedEffect(activeLibrarySource, visibleLibrarySignature) {
        if (!isInitialLoading && !isRefreshing) {
            if (filteredLibraries.isNotEmpty()) {
                loadPerLibraryLatest(filteredLibraries)
            } else {
                perLibraryShelves = emptyList()
            }
        }
    }

    LaunchedEffect(repository) {
        kotlinx.coroutines.flow.merge(repository.playbackProgressReporter.playbackStoppedEvents, repository.watchStateChanges).collect {
            coroutineScope {
                val cwDef = async {
                    repository.fetchContinueWatching().filterNot {
                        MoviePilotRepository.isMusicContinueWatchingItem(type = it.type, serverType = it.serverType)
                    }
                }
                val latestDef = async { repository.fetchMediaServerLatest() }
                val favDef = async { refreshFavorites() }
                val shelvesDef = async {
                    if (filteredLibraries.isNotEmpty()) loadPerLibraryLatest(filteredLibraries)
                }
                continueItems = cwDef.await()
                fallbackLatestItems = latestDef.await()
                favDef.await()
                shelvesDef.await()
            }
        }
    }

    LaunchedEffect(repository) {
        repository.favoriteChanges.collect {
            refreshFavorites()
        }
    }

    LaunchedEffect(repository) {
        repository.deletedMediaServerItems.collect { (srv, deletedId) ->
            continueItems = continueItems.filterNot { it.id == deletedId && (srv.isBlank() || it.server == srv) }
            fallbackLatestItems = fallbackLatestItems.filterNot { (it.serverItemId ?: it.mediaId) == deletedId && (srv.isBlank() || it.serverName == srv) }
            favoriteItems = favoriteItems.filterNot { (it.serverItemId ?: it.mediaId) == deletedId && (srv.isBlank() || it.serverName == srv) }
            perLibraryShelves = perLibraryShelves.mapNotNull { shelf ->
                val remaining = shelf.items.filterNot { it.itemId == deletedId && (srv.isBlank() || it.server == srv || shelf.library.server == srv) }
                if (remaining.isEmpty()) null else shelf.copy(items = remaining)
            }
        }
    }

    LaunchedEffect(repository, isResumed) {
        if (!isResumed) return@LaunchedEffect
        repository.contentInvalidationEvents.collect {
            if (repository.consumeContentInvalidations(LIBRARY_HOME_CONSUMER, LIBRARY_HOME_INVALIDATIONS).isEmpty()) return@collect
            loadAll(showSpinner = false)
        }
    }

    LaunchedEffect(foregroundRevision) {
        if (foregroundRevision == 0) return@LaunchedEffect
        val invalidated = repository.consumeContentInvalidations(LIBRARY_HOME_CONSUMER, LIBRARY_HOME_INVALIDATIONS).isNotEmpty()
        if (invalidated || System.currentTimeMillis() - syncedAtMs > LIBRARY_HOME_STALE_MS) {
            loadAll(showSpinner = false)
        }
    }

    /** 构造续播请求并拉起播放器（支持分集连播队列与蓝光回退）。 */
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
                    lazySpec = QueueTrackSpec.MediaServerItem(itemId = ep.itemId, server = epSrv),
                    seriesName = seriesPrefix,
                    seasonNumber = ep.seasonNumber,
                    episodeNumber = epNum,
                )
            }
        } else {
            emptyList()
        }
        val episodeQueueIndex = if (episodeQueue.isNotEmpty() && siblingBundle != null) siblingBundle.third else 0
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
                playSessionId = manifest.playSessionId,
                playbackLease = manifest.playbackLease,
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

    /** 媒体服务器卡片通用长按操作菜单（收藏/观看状态/删除）。 */
    @Composable
    fun ServerCardMenu(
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
            text = { Text(strings.text(if (isFavorited) "取消收藏" else "添加收藏")) },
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
                        snackbar?.showSnackbar(strings.text(if (confirmed) "已收藏" else "已取消收藏"))
                    }.onFailure { err ->
                        snackbar?.showSnackbar(err.message ?: strings.text("收藏操作失败"))
                    }
                }
            },
        )
        DropdownMenuItem(
            text = { Text(strings.text(if (isWatched) "标记为未观看" else "标记为已观看")) },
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
                        snackbar?.showSnackbar(strings.text(if (targetPlayed) "已标记为已观看" else "已标记为未观看"))
                    }.onFailure { err ->
                        snackbar?.showSnackbar(err.message ?: strings.text("修改观看状态失败"))
                    }
                }
            },
        )
        if (server != LOCAL_LIBRARY) {
            HorizontalDivider()
            DropdownMenuItem(
                text = { Text(strings.text("删除"), color = colors.danger) },
                leadingIcon = { Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger) },
                onClick = {
                    dismiss()
                    if (server.isNotBlank() && itemId.isNotBlank()) {
                        pendingDeleteServerCard = Triple(server, itemId, title)
                    }
                },
            )
        }
    }

    var serverMenuExpanded by remember { mutableStateOf(false) }
    fun resolveClientType(client: MediaServerClientDto?): String {
        if (client == null) return "mediaserver"
        if (client.name == LOCAL_LIBRARY) return "local"
        return client.type.ifBlank {
            visibleMediaLibraries.firstOrNull { it.server == client.name }?.serverType?.ifBlank { client.name }
                ?: client.name
        }
    }

    ExpressiveTintedScaffold(
        title = strings.text("片库"),
        actions = {
            if (orderedServerClients.size > 1) {
                val activeType = resolveClientType(activeServerClient)
                Box {
                    IconButton(
                        onClick = { serverMenuExpanded = true },
                        modifier = Modifier.testTag("native-library-server-switcher"),
                    ) {
                        NativeEntityLogo(
                            kind = "mediaserver",
                            value = activeType,
                            size = 24.dp,
                            cornerRadius = 6.dp,
                        )
                    }
                    DropdownMenu(
                        expanded = serverMenuExpanded,
                        onDismissRequest = { serverMenuExpanded = false },
                    ) {
                        orderedServerClients.forEach { cli ->
                            val selected = cli.name == activeLibrarySource
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = mediaLibraryServerLabel(cli.name, strings.text("本地")),
                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                    )
                                },
                                leadingIcon = {
                                    NativeEntityLogo(
                                        kind = "mediaserver",
                                        value = resolveClientType(cli),
                                        size = 20.dp,
                                        cornerRadius = 5.dp,
                                    )
                                },
                                trailingIcon = if (selected) {
                                    { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp)) }
                                } else null,
                                onClick = {
                                    serverMenuExpanded = false
                                    if (cli.name != activeLibrarySource) {
                                        librarySource = cli.name
                                        libraryPreferences.saveSelection(librarySourceKey, cli.name)
                                    }
                                },
                            )
                        }
                    }
                }
            }
        },
    ) {
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = { scope.launch { loadAll(showSpinner = true) } },
            modifier = Modifier.fillMaxSize(),
        ) {
            val hasAnyContent = visibleContinueItems.isNotEmpty() ||
                filteredLibraries.isNotEmpty() ||
                visiblePerLibraryShelves.isNotEmpty() ||
                visibleFallbackLatest.isNotEmpty() ||
                visibleFavoriteItems.isNotEmpty()

            if (isInitialLoading && !hasAnyContent) {
                LibraryHomeSkeleton(margin = margin, landscapeCardWidth = landscapeCardWidth, posterWidth = posterWidth, bottomInset = bottomOverlayInset)
            } else if (!hasAnyContent) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = margin)
                        .padding(bottom = bottomOverlayInset + 24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CinematicPanel(padding = 24.dp, modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(
                                Icons.Outlined.VideoLibrary,
                                contentDescription = null,
                                tint = colors.accent,
                                modifier = Modifier.size(44.dp),
                            )
                            Text(
                                text = strings.text("暂无可用媒体库"),
                                color = colors.textPrimary,
                                fontSize = 17.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(
                                text = strings.text("请确认已连接媒体服务器并完成片库同步，或下拉重试。"),
                                color = colors.textSecondary,
                                fontSize = 13.sp,
                                textAlign = TextAlign.Center,
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                Button(
                                    onClick = { scope.launch { loadAll(showSpinner = true) } },
                                    shape = CircleShape,
                                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                                ) {
                                    Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
                                    Spacer(Modifier.width(6.dp))
                                    Text(strings.text("重新加载"), fontWeight = FontWeight.SemiBold)
                                }
                                if (isAdmin && onOpenMediaServersSettings != null) {
                                    OutlinedButton(
                                        onClick = onOpenMediaServersSettings,
                                        shape = CircleShape,
                                    ) {
                                        Icon(Icons.Outlined.Settings, contentDescription = null, modifier = Modifier.size(16.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text(strings.text("媒体服务器"))
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(top = 14.dp, bottom = bottomOverlayInset + 28.dp),
                    verticalArrangement = Arrangement.spacedBy(22.dp),
                ) {
                    // 顶部锚点，避免异步数据先后到达时 Compose LazyColumn 向下错位跳过首栏。
                    item(key = "lib_top_anchor") {
                        Spacer(Modifier.height(0.dp))
                    }

                    // 1. 继续观看（空时自动隐藏）
                    if (visibleContinueItems.isNotEmpty()) {
                        item(key = "lib_continue") {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeSectionHeader(
                                    title = strings.text("继续观看"),
                                    modifier = Modifier.padding(horizontal = margin),
                                )
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = margin),
                                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                                ) {
                                    items(visibleContinueItems, key = { "lcw_${it.server}_${it.id}_${it.title}" }) { cw ->
                                        val cwKey = "${cw.server}|${cw.id}"
                                        val isMovieCw = cw.type == "电影" || cw.type.equals("Movie", ignoreCase = true)
                                        LaunchedEffect(cwKey) {
                                            if (!BlurayNative.available) return@LaunchedEffect
                                            if (cwKey in blurayProbedKeys || blurayPresence.containsKey(cwKey)) return@LaunchedEffect
                                            if (!isMovieCw || cw.id.isBlank() || cw.server.isBlank()) return@LaunchedEffect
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
                                                            scope.launch {
                                                                val targetId = cw.id.takeIf { it.isNotBlank() }
                                                                val (manifest, siblingBundle) = if (targetId != null) {
                                                                    coroutineScope {
                                                                        val manifestDef = async { repository.fetchVideoStreamInfo(targetId, cw.server) }
                                                                        val siblingDef = async { runCatching { repository.fetchSiblingEpisodesForPlayback(targetId, cw.server) }.getOrNull() }
                                                                        manifestDef.await() to siblingDef.await()
                                                                    }
                                                                } else {
                                                                    null to null
                                                                }
                                                                if (manifest != null) {
                                                                    val probed = blurayPresence[cwKey] ?: if (BlurayNative.available && isMovieCw) {
                                                                        BlurayProbe.probe(manifest.itemId, manifest)?.also { res ->
                                                                            blurayProbedKeys += cwKey
                                                                            if (res.isBluray && BlurayNative.supportsMenu(res.isIso)) blurayPresence[cwKey] = res
                                                                        }
                                                                    } else null
                                                                    val reachable = if (probed?.isBluray == true && BlurayNative.supportsMenu(probed.isIso) && !probed.path.isNullOrBlank()) {
                                                                        runCatching { withTimeoutOrNull(5_000L) { probeBlurayReachable(probed.path.orEmpty()) } ?: false }.getOrDefault(false)
                                                                    } else false
                                                                    if (probed?.isBluray == true && reachable) {
                                                                        val posterUrl = runCatching {
                                                                            repository.fetchMediaServerItemDetail(cw.id, cw.server, enrichMetadata = false)?.poster
                                                                        }.getOrNull()?.takeIf { it.isNotBlank() }
                                                                        pendingBlurayContinue = LibraryPendingBlurayContinue(cw, manifest, siblingBundle, probed, posterUrl)
                                                                    } else {
                                                                        if (probed?.isBluray == true) snackbar?.showSnackbar(discUnavailable)
                                                                        playContinue(cw, manifest, siblingBundle)
                                                                    }
                                                                } else {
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
                                                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                                cwMenuExpanded = true
                                                            }
                                                        },
                                                    ),
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .aspectRatio(16f / 9f)
                                                        .clip(RoundedCornerShape(15.dp))
                                                        .background(Brush.linearGradient(listOf(Color(0xFF473766), Color(0xFF282038))))
                                                        .border(0.6.dp, colors.textPrimary.copy(alpha = 0.12f), RoundedCornerShape(15.dp)),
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
                                                    if (blurayPresence.containsKey(cwKey)) {
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.TopEnd)
                                                                .padding(8.dp)
                                                                .clip(CircleShape)
                                                                .background(Color.Black.copy(alpha = 0.56f))
                                                                .padding(5.dp),
                                                        ) {
                                                            Icon(Icons.Rounded.Album, contentDescription = strings.text("蓝光原盘"), tint = colors.accent, modifier = Modifier.size(13.dp))
                                                        }
                                                    }
                                                    Column(
                                                        modifier = Modifier
                                                            .align(Alignment.BottomStart)
                                                            .fillMaxWidth()
                                                            .padding(10.dp),
                                                    ) {
                                                        Row(
                                                            modifier = Modifier.fillMaxWidth(),
                                                            verticalAlignment = Alignment.CenterVertically,
                                                        ) {
                                                            Text(
                                                                text = if (cw.percent > 0) strings.text("看到 %d%%", cw.percent) else cw.subtitle.ifBlank { strings.text("继续观看") },
                                                                color = Color.White,
                                                                fontSize = 11.sp,
                                                                fontWeight = FontWeight.SemiBold,
                                                                maxLines = 1,
                                                                overflow = TextOverflow.Ellipsis,
                                                                modifier = Modifier.weight(1f),
                                                            )
                                                            Box(
                                                                modifier = Modifier
                                                                    .size(22.dp)
                                                                    .clip(CircleShape)
                                                                    .background(Color.Black.copy(alpha = 0.42f)),
                                                                contentAlignment = Alignment.Center,
                                                            ) {
                                                                Icon(
                                                                    Icons.Rounded.PlayArrow,
                                                                    contentDescription = null,
                                                                    tint = Color.White,
                                                                    modifier = Modifier.size(14.dp),
                                                                )
                                                            }
                                                        }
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
                                                                    .fillMaxWidth((cw.percent / 100f).coerceIn(0f, 1f))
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
                                            DropdownMenu(expanded = cwMenuExpanded, onDismissRequest = { cwMenuExpanded = false }) {
                                                DropdownMenuItem(
                                                    text = { Text(strings.text("查看详情")) },
                                                    onClick = {
                                                        cwMenuExpanded = false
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
                                                    },
                                                )
                                                ServerCardMenu(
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

                    // 2. 我的收藏（紧随继续观看之下，采用紧凑 16:9 横向卡片便于一眼扫览）
                    if (visibleFavoriteItems.isNotEmpty()) {
                        item(key = "lib_favorites") {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeSectionHeader(
                                    title = strings.text("我的收藏"),
                                    onClickMore = onOpenFavoritesAll,
                                    modifier = Modifier.padding(horizontal = margin),
                                )
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = margin),
                                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                                ) {
                                    items(visibleFavoriteItems, key = { "lfav_${it.serverName}_${it.serverItemId}_${it.resolvedId}_${it.title}" }) { item ->
                                        val itemSrv = item.serverName.orEmpty()
                                        val itemId = item.serverItemId ?: item.mediaId.orEmpty()
                                        var favMenuExpanded by remember(itemSrv, itemId, item.title) { mutableStateOf(false) }
                                        val artUrl = item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath
                                        val yearText = item.year.trim()
                                        val isMusicFav = item.type.equals("音乐", ignoreCase = true) ||
                                            item.type.equals("Music", ignoreCase = true) ||
                                            item.serverItemType.orEmpty().contains("music", ignoreCase = true) ||
                                            item.serverItemType.orEmpty().equals("audio", ignoreCase = true)
                                        val subDetail = item.subtitle?.trim().takeUnless { it.isNullOrEmpty() || it == yearText }
                                            ?: item.type.trim().takeIf { it.isNotEmpty() }
                                        val caption = listOfNotNull(
                                            yearText.takeIf { it.isNotEmpty() },
                                            subDetail,
                                        ).joinToString(" · ")
                                        Box(modifier = Modifier.width(compactLandscapeCardWidth)) {
                                            Column(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .combinedClickable(
                                                        onClick = { onOpenMedia(item) },
                                                        onLongClick = {
                                                            if (itemSrv.isNotBlank() && itemId.isNotBlank()) {
                                                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                                favMenuExpanded = true
                                                            }
                                                        },
                                                    ),
                                                verticalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .aspectRatio(16f / 9f)
                                                        .clip(RoundedCornerShape(12.dp))
                                                        .background(colors.surfaceContainerHigh)
                                                        .border(0.6.dp, colors.textPrimary.copy(alpha = 0.10f), RoundedCornerShape(12.dp)),
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    if (!artUrl.isNullOrBlank()) {
                                                        AsyncImage(
                                                            model = artUrl,
                                                            contentDescription = item.title,
                                                            contentScale = ContentScale.Crop,
                                                            modifier = Modifier.fillMaxSize(),
                                                        )
                                                    } else {
                                                        Icon(
                                                            if (isMusicFav) Icons.Rounded.MusicNote else Icons.Outlined.VideoLibrary,
                                                            contentDescription = null,
                                                            tint = colors.textMuted,
                                                            modifier = Modifier.size(24.dp),
                                                        )
                                                    }
                                                    val unplayedFav = item.unplayedEpisodeCount
                                                    if (unplayedFav != null && unplayedFav > 0) {
                                                        NativeUnplayedCountBadge(
                                                            unplayedCount = unplayedFav,
                                                            modifier = Modifier.align(Alignment.TopEnd).padding(6.dp),
                                                        )
                                                    } else if (item.showsWatchedBadge) {
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.TopEnd)
                                                                .padding(6.dp)
                                                                .size(21.dp)
                                                                .clip(CircleShape)
                                                                .background(Color(0xFF2CC856))
                                                                .border(1.4.dp, Color.White.copy(alpha = 0.92f), CircleShape),
                                                            contentAlignment = Alignment.Center,
                                                        ) {
                                                            Icon(
                                                                imageVector = Icons.Rounded.Check,
                                                                contentDescription = strings.text("已看完"),
                                                                tint = Color.White,
                                                                modifier = Modifier.size(13.dp),
                                                            )
                                                        }
                                                    }
                                                }
                                                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                    Text(
                                                        text = item.title,
                                                        color = colors.textPrimary,
                                                        fontSize = 13.5.sp,
                                                        fontWeight = FontWeight.Medium,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                    if (caption.isNotEmpty()) {
                                                        Text(
                                                            text = caption,
                                                            color = colors.textSecondary,
                                                            fontSize = 11.5.sp,
                                                            maxLines = 1,
                                                            overflow = TextOverflow.Ellipsis,
                                                        )
                                                    }
                                                }
                                            }
                                            if (itemSrv.isNotBlank() && itemId.isNotBlank()) {
                                                DropdownMenu(expanded = favMenuExpanded, onDismissRequest = { favMenuExpanded = false }) {
                                                    ServerCardMenu(
                                                        server = itemSrv,
                                                        itemId = itemId,
                                                        title = item.title,
                                                        isFavorited = true,
                                                        isWatched = item.showsWatchedBadge || item.played == true,
                                                        serverType = item.serverType,
                                                        itemType = item.serverItemType,
                                                        mediaType = item.type,
                                                        year = item.year,
                                                        dismiss = { favMenuExpanded = false },
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 3. 我的媒体库（16:9 横向分库入口，直达各分库完整筛选页）
                    if (filteredLibraries.isNotEmpty()) {
                        item(key = "lib_my_libraries") {
                            val firstLib = filteredLibraries.first()
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeSectionHeader(
                                    title = strings.text("我的媒体库"),
                                    onClickMore = { onOpenMediaLibrary(firstLib) },
                                    modifier = Modifier.padding(horizontal = margin),
                                )
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = margin),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    items(filteredLibraries, key = { "lib_${it.server}_${it.id}" }) { lib ->
                                        var coverLoaded by remember(lib.imageUrl) { mutableStateOf(false) }
                                        val isLocalLib = lib.serverType.equals("local", ignoreCase = true) || lib.server == LOCAL_LIBRARY
                                        val placeholderIcon = remember(lib.type, lib.name) {
                                            val rawType = lib.type.trim().lowercase()
                                            val rawName = lib.name.trim().lowercase()
                                            val combined = "$rawType $rawName"
                                            when {
                                                rawType in setOf("music", "audio", "musicvideos", "songs", "albums") ||
                                                    combined.contains("music") || combined.contains("audio") ||
                                                    combined.contains("音乐") || combined.contains("音频") ||
                                                    combined.contains("歌曲") || combined.contains("专辑") -> Icons.Rounded.MusicNote
                                                rawType in setOf("movie", "movies", "film") ||
                                                    combined.contains("movie") || combined.contains("电影") ||
                                                    combined.contains("影片") || combined.contains("院线") -> Icons.Rounded.Movie
                                                rawType in setOf("tv", "tvshows", "series", "show", "shows", "episode", "anime", "animation") ||
                                                    combined.contains("tvshow") || combined.contains("series") ||
                                                    combined.contains("电视剧") || combined.contains("剧集") ||
                                                    combined.contains("动漫") || combined.contains("动画") ||
                                                    combined.contains("番剧") || combined.contains("综艺") ||
                                                    combined.contains("纪录片") || rawName.endsWith("剧") -> Icons.Rounded.Tv
                                                rawType in setOf("photo", "photos", "homevideos", "picture") ||
                                                    combined.contains("photo") || combined.contains("照片") ||
                                                    combined.contains("相册") || combined.contains("摄影") -> Icons.Rounded.PhotoLibrary
                                                rawType in setOf("book", "books", "audiobook", "audiobooks") ||
                                                    combined.contains("book") || combined.contains("电子书") ||
                                                    combined.contains("图书") || combined.contains("有声书") -> Icons.Rounded.MenuBook
                                                else -> Icons.Rounded.VideoLibrary
                                            }
                                        }
                                        val placeholderGradient = if (colors.isDark) {
                                            Brush.linearGradient(listOf(Color(0xFF1E2434), Color(0xFF121520), Color(0xFF191F2E)))
                                        } else {
                                            Brush.linearGradient(listOf(Color(0xFFE8EDF5), Color(0xFFDCE3EE), Color(0xFFE4E9F2)))
                                        }
                                        val showOverlayTitle = isLocalLib || !coverLoaded
                                        Column(
                                            modifier = Modifier
                                                .width(landscapeCardWidth)
                                                .clickable { onOpenMediaLibrary(lib) },
                                            verticalArrangement = Arrangement.spacedBy(6.dp),
                                        ) {
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .aspectRatio(16f / 9f)
                                                    .petCardEdge()
                                                    .clip(RoundedCornerShape(15.dp))
                                                    .background(placeholderGradient)
                                                    .border(0.6.dp, colors.textPrimary.copy(alpha = 0.12f), RoundedCornerShape(15.dp)),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                if (!coverLoaded) {
                                                    Icon(
                                                        imageVector = placeholderIcon,
                                                        contentDescription = null,
                                                        tint = if (colors.isDark) Color.White.copy(alpha = 0.26f) else colors.textPrimary.copy(alpha = 0.28f),
                                                        modifier = Modifier.size(42.dp),
                                                    )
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
                                                if (showOverlayTitle) {
                                                    Box(
                                                        modifier = Modifier
                                                            .align(Alignment.BottomCenter)
                                                            .fillMaxWidth()
                                                            .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.72f))))
                                                            .padding(horizontal = 12.dp, vertical = 9.dp),
                                                    ) {
                                                        Text(lib.name, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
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
                                                        Text(String.format("%,d", count), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                                                    }
                                                }
                                            }
                                            if (!showOverlayTitle) {
                                                Text(
                                                    text = lib.name,
                                                    color = colors.textPrimary,
                                                    fontSize = 14.sp,
                                                    fontWeight = FontWeight.Medium,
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

                    // 4. 按分库拆分的「最新 · <分库名>」横栏（Emby 风格；未拉到分库条目时自动回退聚合最新入库）
                    if (visiblePerLibraryShelves.isNotEmpty()) {
                        visiblePerLibraryShelves.forEach { shelf ->
                            val lib = shelf.library
                            item(key = "lib_latest_${lib.server}_${lib.id}") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    NativeSectionHeader(
                                        title = strings.text("最新 · %@", lib.name),
                                        onClickMore = { onOpenMediaLibrary(lib) },
                                        modifier = Modifier.padding(horizontal = margin),
                                    )
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = margin),
                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    ) {
                                        items(shelf.items, key = { "sh_${lib.server}_${lib.id}_${it.itemId}" }) { entry ->
                                            val srv = entry.server.ifBlank { lib.server }
                                            val img = entry.poster ?: entry.imageUrl ?: entry.thumb ?: entry.backdrop
                                            val isFav = entry.favorite == true || "$srv::${entry.itemId}" in favoriteKeySet
                                            val isWatched = entry.played && entry.playedKnown
                                            if (shelf.isMusic || isMusicBrowseItemDto(entry)) {
                                                val side = (posterWidth + 14.dp).coerceAtLeast(122.dp)
                                                var menuOpen by remember(entry.itemId, srv) { mutableStateOf(false) }
                                                Box(modifier = Modifier.width(side)) {
                                                    Column(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .combinedClickable(
                                                                onClick = { onOpenServerDetail(entry.itemId, srv, entry.title, img) },
                                                                onLongClick = {
                                                                    if (entry.itemId.isNotBlank() && srv.isNotBlank()) {
                                                                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                                        menuOpen = true
                                                                    }
                                                                },
                                                            ),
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
                                                            if (!img.isNullOrBlank()) {
                                                                AsyncImage(model = img, contentDescription = entry.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                                            } else {
                                                                Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(28.dp))
                                                            }
                                                        }
                                                        Text(entry.title, color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                        val sub = listOfNotNull(
                                                            entry.artist.trim().takeIf { it.isNotBlank() },
                                                            entry.year.trim().takeIf { it.isNotBlank() },
                                                        ).distinct().joinToString(" · ")
                                                        if (sub.isNotBlank()) {
                                                            Text(sub, color = colors.textMuted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                        }
                                                    }
                                                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                                                        ServerCardMenu(
                                                            server = srv,
                                                            itemId = entry.itemId,
                                                            title = entry.title,
                                                            isFavorited = isFav,
                                                            isWatched = isWatched,
                                                            serverType = entry.serverType.ifBlank { lib.serverType },
                                                            itemType = entry.type,
                                                            mediaType = entry.mediaType.ifBlank { entry.type },
                                                            year = entry.year,
                                                            dismiss = { menuOpen = false },
                                                        )
                                                    }
                                                }
                                            } else {
                                                NativePosterCard(
                                                    title = entry.title,
                                                    year = entry.year,
                                                    posterUrl = img,
                                                    voteAverage = 0.0,
                                                    unplayedCount = entry.unplayedCount,
                                                    watched = isWatched,
                                                    onClick = { onOpenServerDetail(entry.itemId, srv, entry.title, img) },
                                                    contextMenuContent = if (srv.isNotBlank() && entry.itemId.isNotBlank()) {
                                                        { dismiss ->
                                                            ServerCardMenu(
                                                                server = srv,
                                                                itemId = entry.itemId,
                                                                title = entry.title,
                                                                isFavorited = isFav,
                                                                isWatched = isWatched,
                                                                serverType = entry.serverType.ifBlank { lib.serverType },
                                                                itemType = entry.type,
                                                                mediaType = entry.mediaType.ifBlank { entry.type },
                                                                year = entry.year,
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
                        }
                    } else if (!isLoadingShelves && visibleFallbackLatest.isNotEmpty()) {
                        item(key = "lib_latest_fallback") {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeSectionHeader(
                                    title = strings.text("最新入库"),
                                    onClickMore = filteredLibraries.firstOrNull()?.let { first -> { onOpenMediaLibrary(first) } },
                                    modifier = Modifier.padding(horizontal = margin),
                                )
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = margin),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    items(visibleFallbackLatest, key = { "flat_${it.serverName}_${it.serverItemId}_${it.resolvedId}_${it.title}" }) { item ->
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
                                                    ServerCardMenu(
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

                }
            }
        }
    }

    pendingDeleteServerCard?.let { (srv, itemId, title) ->
        AlertDialog(
            onDismissRequest = { pendingDeleteServerCard = null },
            title = { Text(strings.text("删除媒体")) },
            text = {
                Text(strings.text("确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。", title))
            },
            confirmButton = {
                TextButton(
                    colors = ButtonDefaults.textButtonColors(contentColor = colors.danger),
                    onClick = {
                        pendingDeleteServerCard = null
                        scope.launch {
                            val res = repository.deleteMediaServerItem(srv, itemId)
                            res.onSuccess { snackbar?.showSnackbar(strings.text("已从媒体服务器删除")) }
                                .onFailure { err -> snackbar?.showSnackbar(err.message ?: strings.text("删除失败")) }
                        }
                    },
                ) { Text(strings.text("确认删除")) }
            },
            dismissButton = {
                TextButton(onClick = { pendingDeleteServerCard = null }) { Text(strings.text("取消")) }
            },
        )
    }

    pendingBlurayContinue?.let { pending ->
        AlertDialog(
            onDismissRequest = { pendingBlurayContinue = null },
            title = { Text(strings.text("蓝光原盘")) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Box(
                            modifier = Modifier
                                .size(width = 54.dp, height = 76.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.surfaceContainerHigh),
                        ) {
                            if (!pending.posterUrl.isNullOrBlank()) {
                                AsyncImage(model = pending.posterUrl, contentDescription = pending.item.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                            }
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(pending.item.title, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(strings.text("看到 %d%%", pending.item.percent) + " · " + strings.text("蓝光原盘"), color = colors.textMuted, fontSize = 12.sp)
                        }
                    }
                    Text(
                        strings.text("可直接从 %d%% 继续播放正片，也可以进入完整蓝光菜单。", pending.item.percent),
                        color = colors.textMuted,
                        fontSize = 12.sp,
                    )
                }
            },
            confirmButton = {
                Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Surface(
                        onClick = {
                            pendingBlurayContinue = null
                            playContinue(pending.item, pending.manifest, pending.siblingBundle)
                        },
                        shape = RoundedCornerShape(12.dp),
                        color = colors.accent,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(strings.text("继续播放"), color = colors.primaryButtonFg, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                            Text(strings.text("从 %d%% 接着看正片", pending.item.percent), color = colors.primaryButtonFg.copy(alpha = 0.78f), fontSize = 11.sp)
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
                                    snackbar?.showSnackbar(strings.text("无法访问蓝光目录，已直接继续播放"))
                                    playContinue(pending.item, pending.manifest, pending.siblingBundle)
                                }
                            }
                        },
                        shape = RoundedCornerShape(12.dp),
                        color = Color.Transparent,
                        border = BorderStroke(1.dp, colors.textSecondary.copy(alpha = 0.35f)),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(strings.text("进入蓝光菜单"), color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                            Text(strings.text("浏览完整碟片菜单"), color = colors.textMuted, fontSize = 11.sp)
                        }
                    }
                }
            },
        )
    }
}

/** 片库首页加载态骨架。 */
@Composable
private fun LibraryHomeSkeleton(
    margin: androidx.compose.ui.unit.Dp,
    landscapeCardWidth: androidx.compose.ui.unit.Dp,
    posterWidth: androidx.compose.ui.unit.Dp,
    bottomInset: androidx.compose.ui.unit.Dp,
) {
    ProvideSkeletonShimmer {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 16.dp, bottom = bottomInset + 24.dp),
            verticalArrangement = Arrangement.spacedBy(22.dp),
        ) {
            item(key = "sk_cw") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    NativeSkeletonBlock(
                        modifier = Modifier.padding(horizontal = margin).size(width = 96.dp, height = 20.dp),
                        cornerRadius = 6.dp,
                    )
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        items(3) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                NativeSkeletonBlock(
                                    modifier = Modifier.size(width = landscapeCardWidth, height = landscapeCardWidth * 9f / 16f),
                                    cornerRadius = 16.dp,
                                )
                                NativeSkeletonBlock(
                                    modifier = Modifier.size(width = landscapeCardWidth * 0.7f, height = 14.dp),
                                    cornerRadius = 5.dp,
                                )
                            }
                        }
                    }
                }
            }
            item(key = "sk_libs") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    NativeSkeletonBlock(
                        modifier = Modifier.padding(horizontal = margin).size(width = 110.dp, height = 20.dp),
                        cornerRadius = 6.dp,
                    )
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        items(3) {
                            NativeSkeletonBlock(
                                modifier = Modifier.size(width = landscapeCardWidth, height = landscapeCardWidth * 9f / 16f),
                                cornerRadius = 18.dp,
                            )
                        }
                    }
                }
            }
            item(key = "sk_latest") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    NativeSkeletonBlock(
                        modifier = Modifier.padding(horizontal = margin).size(width = 128.dp, height = 20.dp),
                        cornerRadius = 6.dp,
                    )
                    LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        items(4) {
                            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                NativeSkeletonBlock(
                                    modifier = Modifier.size(width = posterWidth, height = posterWidth * 1.5f),
                                    cornerRadius = 14.dp,
                                )
                                NativeSkeletonBlock(
                                    modifier = Modifier.size(width = posterWidth * 0.78f, height = 13.dp),
                                    cornerRadius = 5.dp,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
