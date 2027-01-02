package com.moviepilot.feature.discover

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Tv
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
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicGlassSurface
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeUnplayedCountBadge
import com.moviepilot.designsystem.rememberForegroundRevision
import com.moviepilot.designsystem.rememberIsResumed
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.rustbridge.InvalidatedContentKind
import com.moviepilot.designsystem.NativeInlineChipRowSkeleton
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.designsystem.nativePosterGridSkeletonItems
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.rustbridge.MEDIA_SERVER_LIBRARY_PAGE_SIZE
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaServerBrowseIndexEntry
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerBrowsePager
import com.moviepilot.rustbridge.MediaServerClientDto
import com.moviepilot.rustbridge.MediaServerFilterOptionsDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MediaServerLibraryQuery
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

/** `media-library` 页面在内容失效登记表中的消费方标识。 */
private const val MEDIA_LIBRARY_CONTENT_CONSUMER = "media-library"

/** 媒体库内容超过该时长未成功读取，回到前台时静默补拉。 */
private const val MEDIA_LIBRARY_STALE_MS = 5 * 60_000L

/**
 * 原生媒体服务器浏览页（1:1 对齐 iOS `NativeMediaServerLibraryPage.swift`）：
 * - 支持多媒体服务器与同服务器多媒体库横向切换
 * - 支持防抖关键词搜索、排序（入库时间/发行日期/评分/标题）、风格、年份与观看状态（全部/未看/已看）筛选
 * - 响应式多列海报网格 + 触底分页 + 下拉刷新 + 顶部状态栏渐进模糊
 * - 点击已入库影片或音乐直连 `/api/v1/mediaserver/stream-info` 启动原生认证播放，剧集/详情条目推入原生详情页
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun MediaServerLibraryScreen(
    repository: MoviePilotRepository,
    initialLibrary: MediaServerLibraryDto,
    onBack: (() -> Unit)?,
    onOpenMedia: (MediaCardItem) -> Unit,
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
    onOpenServerDetail: ((itemId: String, server: String, title: String, poster: String?) -> Unit)? = null,
    onIndexVisibilityChange: (Boolean) -> Unit = {},
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val gridState = rememberLazyGridState()
    val foregroundRevision = rememberForegroundRevision()
    val isResumed = rememberIsResumed()
    var isAutoReloading by remember { mutableStateOf(false) }
    var lastReloadAtMs by remember { mutableLongStateOf(0L) }

    var activeServer by remember(initialLibrary) { mutableStateOf(initialLibrary.server) }
    var activeServerType by remember(initialLibrary) { mutableStateOf(initialLibrary.serverType) }
    var activeLibraryId by remember(initialLibrary) { mutableStateOf(initialLibrary.id) }
    var activeLibraryName by remember(initialLibrary) { mutableStateOf(initialLibrary.name.ifBlank { "媒体库" }) }
    var activeLibraryType by remember(initialLibrary) { mutableStateOf(initialLibrary.type) }

    var clients by remember { mutableStateOf<List<MediaServerClientDto>>(emptyList()) }
    var libraries by remember { mutableStateOf<List<MediaServerLibraryDto>>(emptyList()) }
    var filterOptions by remember { mutableStateOf(MediaServerFilterOptionsDto()) }

    val auth by repository.session.collectAsState()
    val account = remember(repository, auth) {
        (auth as? SessionState.Authenticated)?.let(repository::playbackStorageKey)
    }
    val context = LocalContext.current
    val prefsStore = remember(context) { MediaServerLibraryPreferenceStore(context.applicationContext) }
    val prefKey = remember(account, activeServer, activeLibraryId) {
        prefsStore.key(account, activeServer, activeLibraryId)
    }
    var prefs by remember(prefKey) { mutableStateOf(prefsStore.restore(prefKey)) }
    var searchText by remember(activeServer, activeLibraryId) { mutableStateOf("") }
    var committedSearch by remember(activeServer, activeLibraryId) { mutableStateOf("") }
    val strings = rememberMoviePilotStrings()

    /** 保存排序或筛选修改，搜索仍限于当前媒体库访问。 */
    fun updatePreferences(value: MediaServerLibraryPreferences) {
        prefs = value
        prefsStore.save(prefKey, value)
    }

    val query = MediaServerLibraryQuery(
        server = activeServer,
        libraryId = activeLibraryId.ifBlank { null },
        libraryType = activeLibraryType,
        sortBy = prefs.sortBy,
        genre = prefs.genre,
        year = prefs.year,
        playedFilter = prefs.played,
        keyword = committedSearch,
    )
    val localLibrary = query.server == "MoviePilot Local"
    val pager = remember(repository, query, prefs.sortOrder) {
        MediaServerBrowsePager(boundLocalLibrary = localLibrary) { startIndex ->
            repository.fetchMediaServerBrowse(
                server = query.server,
                libraryId = query.libraryId,
                sortBy = query.sortBy,
                sortOrder = prefs.sortOrder,
                genre = query.genre,
                year = query.year,
                playedFilter = query.playedFilter,
                keyword = query.keyword,
                startIndex = startIndex,
                limit = MEDIA_SERVER_LIBRARY_PAGE_SIZE,
                itemType = query.itemType,
            )
        }
    }
    val browseState by pager.state.collectAsState()
    val items = remember(browseState.items, musicFeatureEnabled) {
        browseState.items.filter { repository.allowsMediaType(it.type) }
    }
    val totalCount = browseState.totalCount
    val isLoading = browseState.isLoading
    val isLoadingMore = browseState.isLoadingMore
    var serverSwitchGeneration by remember { mutableStateOf(0) }
    val hasInitialTarget = initialLibrary.server.isNotBlank() && initialLibrary.id.isNotBlank()
    var isLoadingLibraries by remember(initialLibrary) { mutableStateOf(!hasInitialTarget) }
    var isRefreshing by remember(pager) { mutableStateOf(false) }
    var statusTip by remember { mutableStateOf<String?>(null) }
    val haptic = LocalHapticFeedback.current
    var favoriteKeys by remember { mutableStateOf<Set<String>>(emptySet()) }
    var busyActionItemId by remember { mutableStateOf<String?>(null) }
    var pendingDeleteEntry by remember { mutableStateOf<MediaServerBrowseItemDto?>(null) }

    fun favKey(server: String, itemId: String): String = "$server::$itemId"

    fun isEntryFavorited(entry: MediaServerBrowseItemDto): Boolean {
        val srv = entry.server.ifBlank { activeServer }
        val key = favKey(srv, entry.itemId)
        return key in favoriteKeys || entry.favorite == true
    }

    suspend fun refreshFavoriteKeys() {
        val favs = runCatching { repository.fetchMediaServerFavorites(count = 100) }.getOrDefault(emptyList())
        favoriteKeys = favs.mapNotNull { card ->
            val id = card.serverItemId ?: card.mediaId
            val srv = card.serverName.orEmpty().ifBlank { activeServer }
            if (id.isNullOrBlank() || srv.isBlank()) null else favKey(srv, id)
        }.toSet()
    }
    var alphabet by remember(pager, musicFeatureEnabled) {
        mutableStateOf<List<MediaServerBrowseIndexEntry>>(emptyList())
    }
    var selectedLetter by remember(pager, musicFeatureEnabled) { mutableStateOf<String?>(null) }
    var jumpJob by remember(pager, musicFeatureEnabled) { mutableStateOf<Job?>(null) }
    var jumpTarget by remember(pager, musicFeatureEnabled) { mutableStateOf<String?>(null) }
    // 服务器切换位于顶栏，网格只包含搜索、筛选、统计和可选的向前补页入口。
    val showPrevious = !localLibrary && browseState.firstStartIndex > 0
    val headerItemCount = if (showPrevious) 4 else 3

    val isMusicLib = !repository.allowsMediaType(activeLibraryType) || activeLibraryType.equals("音乐", ignoreCase = true) ||
        activeLibraryType.equals("music", ignoreCase = true) || activeServerType.equals("navidrome", ignoreCase = true)
    val columns = if (isMusicLib) AdaptiveDeviceLayout.squareGridColumns() else AdaptiveDeviceLayout.posterGridColumns()

    /** 刷新时替换整页条目，重新读取当前服务器用户的观看状态。 */
    suspend fun reload(showSpinner: Boolean = true) {
        try {
            if (!musicFeatureEnabled && isMusicLib) return
            jumpJob?.cancel()
            jumpTarget = null
            selectedLetter = null
            pager.reload(showSpinner)
            lastReloadAtMs = System.currentTimeMillis()
        } finally {
            isRefreshing = false
        }
    }

    LaunchedEffect(repository, pager) {
        kotlinx.coroutines.flow.merge(repository.playbackProgressReporter.playbackStoppedEvents, repository.watchStateChanges).collect {
            reload(showSpinner = false)
        }
    }

    LaunchedEffect(repository) {
        refreshFavoriteKeys()
        repository.favoriteChanges.collect { refreshFavoriteKeys() }
    }

    LaunchedEffect(repository, pager) {
        repository.deletedMediaServerItems.collect { (srv, itemId) ->
            pager.removeItem(srv, itemId)
            favoriteKeys = favoriteKeys - favKey(srv.ifBlank { activeServer }, itemId)
        }
    }

    LaunchedEffect(items) {
        if (items.isEmpty()) return@LaunchedEffect
        val next = favoriteKeys.toMutableSet()
        var changed = false
        items.forEach { entry ->
            val key = favKey(entry.server.ifBlank { activeServer }, entry.itemId)
            when (entry.favorite) {
                true -> if (next.add(key)) changed = true
                false -> if (next.remove(key)) changed = true
                null -> Unit
            }
        }
        if (changed) favoriteKeys = next
    }

    /** 通知事件或回前台后的一次性媒体库补拉；游标按页面独立推进，不影响其他页面接收同一信号。 */
    suspend fun reloadIfContentInvalidated() {
        if (!isResumed || isAutoReloading) return
        val invalidated = repository
            .consumeContentInvalidations(MEDIA_LIBRARY_CONTENT_CONSUMER, setOf(InvalidatedContentKind.Library))
            .isNotEmpty()
        val stale = System.currentTimeMillis() - lastReloadAtMs > MEDIA_LIBRARY_STALE_MS
        if (!invalidated && !stale) return
        isAutoReloading = true
        try {
            reload(showSpinner = false)
        } finally {
            isAutoReloading = false
        }
    }

    LaunchedEffect(repository, isResumed) {
        if (!isResumed) return@LaunchedEffect
        repository.contentInvalidationEvents.collect { reloadIfContentInvalidated() }
    }

    LaunchedEffect(foregroundRevision) {
        if (foregroundRevision > 0) reloadIfContentInvalidated()
    }

    LaunchedEffect(repository, musicFeatureEnabled) {
        if (!musicFeatureEnabled && isMusicLib) { onBack?.invoke(); return@LaunchedEffect }
        coroutineScope {
            if (activeServer.isBlank() || activeLibraryId.isBlank()) {
                isLoadingLibraries = true
            }
            val clientsDef = async {
                repository.fetchMediaServerClients().filter { musicFeatureEnabled || it.type.lowercase() != "navidrome" }
            }
            val initialLibrariesDef = if (activeServer.isNotBlank()) {
                async { repository.fetchMediaServerLibraries(activeServer).filter { repository.allowsMediaType(it.type) } }
            } else null

            val loadedClients = clientsDef.await()
            clients = loadedClients
            val serverBeforeResolve = activeServer
            if (loadedClients.isNotEmpty() && loadedClients.none { it.name == activeServer }) {
                val matched = loadedClients.firstOrNull { it.name.equals(activeServer, ignoreCase = true) }
                    ?: loadedClients.firstOrNull { it.type.equals(activeServer, ignoreCase = true) }
                    ?: loadedClients.first()
                activeServer = matched.name
                activeServerType = matched.type
            } else {
                loadedClients.firstOrNull { it.name == activeServer }?.let { activeServerType = it.type }
            }
            libraries = if (initialLibrariesDef != null && activeServer == serverBeforeResolve) {
                initialLibrariesDef.await()
            } else {
                repository.fetchMediaServerLibraries(activeServer.ifBlank { null }).filter { repository.allowsMediaType(it.type) }
            }
            isLoadingLibraries = false
            val matchingLibrary = libraries.firstOrNull { it.id == activeLibraryId }
            if (matchingLibrary != null) {
                activeLibraryType = matchingLibrary.type
                activeLibraryName = matchingLibrary.name
                prefsStore.saveSelection(prefsStore.key(account, activeServer, ""), matchingLibrary.id)
            } else if (libraries.isNotEmpty()) {
                val first = libraries.first()
                activeLibraryId = first.id
                activeLibraryName = first.name
                activeLibraryType = first.type
            }
        }
    }

    // 搜索防抖
    LaunchedEffect(searchText) {
        val trimmed = searchText.trim()
        if (trimmed == committedSearch) return@LaunchedEffect
        delay(350)
        committedSearch = trimmed
    }

    LaunchedEffect(pager, isLoadingLibraries, musicFeatureEnabled) {
        if (!isLoadingLibraries && (musicFeatureEnabled || !isMusicLib)) {
            gridState.scrollToItem(0)
            reload()
        }
    }

    LaunchedEffect(repository, query.server, query.libraryId, isLoadingLibraries) {
        if (!isLoadingLibraries) {
            filterOptions = repository.fetchMediaServerFilters(query.server, query.libraryId)
        }
    }

    LaunchedEffect(pager, isLoadingLibraries, musicFeatureEnabled) {
        if (!isLoadingLibraries && query.sortBy == "name" && (musicFeatureEnabled || !isMusicLib)) {
            alphabet = repository.fetchMediaServerBrowseIndex(query)
        }
    }

    DisposableEffect(pager, musicFeatureEnabled) {
        onDispose { jumpJob?.cancel() }
    }

    LaunchedEffect(pager, jumpTarget, items, browseState.firstStartIndex) {
        val itemId = jumpTarget ?: return@LaunchedEffect
        // 目标原本就在旧窗口中时，等 Compose 收到裁切后的首项再滚动。
        if (browseState.firstStartIndex != pager.state.value.firstStartIndex) return@LaunchedEffect
        val index = items.indexOfFirst { it.itemId == itemId }
        if (index >= 0) {
            gridState.scrollToItem(headerItemCount + index)
            jumpTarget = null
        }
    }

    /** 点按本地库字母立即定位，快速划动合并请求，过期位置只刷新一次。 */
    fun jumpToLetter(letter: String, dragging: Boolean) {
        jumpJob?.cancel()
        jumpTarget = null
        selectedLetter = letter
        jumpJob = scope.launch {
            val entry = alphabet.firstOrNull { it.letter == letter } ?: return@launch
            if ((dragging || !localLibrary) && items.none { it.itemId == entry.itemId }) delay(110)
            if (pager.jumpTo(entry)) {
                jumpTarget = entry.itemId
                return@launch
            }
            alphabet = repository.fetchMediaServerBrowseIndex(query, refresh = true)
            val refreshed = alphabet.firstOrNull { it.letter == letter }
            if (refreshed != null && pager.jumpTo(refreshed)) {
                jumpTarget = refreshed.itemId
            } else {
                val message = strings.text("无法定位到此字母")
                statusTip = message
                delay(2000)
                if (statusTip == message) statusTip = null
            }
        }
    }

    // 在页面作用域观察触底与未满屏状态，数据充足时自动续载直至铺满视口。
    LaunchedEffect(pager, gridState, musicFeatureEnabled) {
        if (!musicFeatureEnabled && isMusicLib) return@LaunchedEffect
        combine(pager.state, snapshotFlow {
            val layout = gridState.layoutInfo
            Triple(
                layout.visibleItemsInfo.lastOrNull()?.index ?: -1,
                layout.totalItemsCount,
                gridState.canScrollForward,
            )
        }) { state, (lastVisible, totalVisible, canScrollForward) ->
            state.nextStartIndex.takeIf {
                !state.isLoading && !state.isLoadingMore && state.hasMore &&
                    state.items.isNotEmpty() && totalVisible >= state.items.size &&
                    (!canScrollForward || lastVisible >= totalVisible - 6)
            }
        }.distinctUntilChanged().collect { nextIndex ->
            if (nextIndex != null) pager.loadMore()
        }
    }

    val refreshLibrary: () -> Unit = {
        if (!isRefreshing && !isLoading && !isLoadingLibraries) {
            isRefreshing = true
            scope.launch {
                coroutineScope {
                    if (query.sortBy == "name") {
                        launch { alphabet = repository.fetchMediaServerBrowseIndex(query, refresh = true) }
                    }
                    reload(showSpinner = false)
                }
            }
        }
    }

    val activeLibIdx = libraries.indexOfFirst { it.id == activeLibraryId }.coerceAtLeast(0)
    var serverMenuExpanded by remember { mutableStateOf(false) }
    val resolvedServerType = activeServerType.ifBlank {
        clients.firstOrNull { it.name == activeServer }?.type.orEmpty()
    }.ifBlank { activeServer }

    val switchServer: (MediaServerClientDto) -> Unit = { cli ->
        if (cli.name != activeServer) {
            val generation = ++serverSwitchGeneration
            activeServer = cli.name
            activeServerType = cli.type
            activeLibraryId = ""
            activeLibraryName = mediaLibraryServerLabel(cli.name, strings.text("本地"))
            activeLibraryType = ""
            libraries = emptyList()
            isLoadingLibraries = true
            scope.launch {
                val selectedLibraries = repository.fetchMediaServerLibraries(cli.name)
                if (serverSwitchGeneration != generation) return@launch
                libraries = selectedLibraries.filter { repository.allowsMediaType(it.type) }
                isLoadingLibraries = false
                val saved = prefsStore.selection(prefsStore.key(account, cli.name, ""))
                (libraries.firstOrNull { it.id == saved } ?: libraries.firstOrNull())?.let { first ->
                    activeLibraryId = first.id
                    activeLibraryName = first.name
                    activeLibraryType = first.type
                }
            }
        }
    }

    ExpressiveTintedScaffold(
        title = activeLibraryName,
        subtitle = activeServer.takeIf { it.isNotBlank() }?.let { mediaLibraryServerLabel(it, strings.text("本地")) },
        onBack = onBack,
        actions = {
            Box {
                IconButton(
                    onClick = { serverMenuExpanded = true },
                    modifier = Modifier.testTag("native-mediaserver-server-switcher"),
                ) {
                    NativeEntityLogo(
                        kind = "mediaserver",
                        value = resolvedServerType,
                        size = 24.dp,
                        cornerRadius = 6.dp,
                    )
                }
                DropdownMenu(
                    expanded = serverMenuExpanded,
                    onDismissRequest = { serverMenuExpanded = false },
                ) {
                    if (clients.isEmpty()) {
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = mediaLibraryServerLabel(activeServer, strings.text("本地")),
                                    fontWeight = FontWeight.SemiBold,
                                )
                            },
                            leadingIcon = {
                                NativeEntityLogo(
                                    kind = "mediaserver",
                                    value = resolvedServerType,
                                    size = 20.dp,
                                    cornerRadius = 5.dp,
                                )
                            },
                            trailingIcon = {
                                Icon(
                                    imageVector = Icons.Rounded.Check,
                                    contentDescription = null,
                                    tint = colors.accent,
                                    modifier = Modifier.size(18.dp),
                                )
                            },
                            onClick = { serverMenuExpanded = false },
                        )
                    } else {
                        clients.forEach { cli ->
                            val selected = cli.name == activeServer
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
                                        value = cli.type.ifBlank { cli.name },
                                        size = 20.dp,
                                        cornerRadius = 5.dp,
                                    )
                                },
                                trailingIcon = if (selected) {
                                    {
                                        Icon(
                                            imageVector = Icons.Rounded.Check,
                                            contentDescription = null,
                                            tint = colors.accent,
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                } else null,
                                onClick = {
                                    serverMenuExpanded = false
                                    switchServer(cli)
                                },
                            )
                        }
                    }
                }
            }
        },
        headerExtra = if (libraries.size > 1 || isLoadingLibraries) {
            {
                if (libraries.size > 1) {
                    ExpressivePillTabRow(
                        tabs = libraries.map { it.name },
                        selectedIndex = activeLibIdx,
                        onSelect = { idx ->
                            val lib = libraries.getOrNull(idx) ?: return@ExpressivePillTabRow
                            if (lib.id != activeLibraryId) {
                                activeLibraryId = lib.id
                                activeLibraryName = lib.name
                                activeLibraryType = lib.type
                                prefsStore.saveSelection(prefsStore.key(account, activeServer, ""), lib.id)
                            }
                        },
                        scrollable = true,
                        onTintedHeader = true,
                    )
                } else if (isLoadingLibraries) {
                    NativeInlineChipRowSkeleton(
                        widths = listOf(84.dp, 92.dp, 76.dp, 88.dp),
                        contentPadding = PaddingValues(horizontal = 16.dp),
                        role = SkeletonSurfaceRole.Tile,
                    )
                }
            }
        } else {
            null
        },
    ) {
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = refreshLibrary,
            modifier = Modifier.fillMaxSize(),
        ) {
            ProvideSkeletonShimmer {
            LazyVerticalGrid(
                state = gridState,
                columns = GridCells.Fixed(columns),
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = if (compactHeight) 10.dp else 16.dp,
                    bottom = 24.dp + bottomOverlayInset,
                ),
                horizontalArrangement = Arrangement.spacedBy(11.dp),
                verticalArrangement = Arrangement.spacedBy(if (compactHeight) 11.dp else 15.dp),
            ) {
                // 1. 库内搜索框
                item(span = { GridItemSpan(maxLineSpan) }) {
                    CinematicGlassSurface(
                        shape = RoundedCornerShape(18.dp),
                        useLiveBackdropBlur = false,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = if (compactHeight) 7.dp else 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                            Box(modifier = Modifier.weight(1f)) {
                                if (searchText.isEmpty()) {
                                    Text("搜索「$activeLibraryName」…", color = colors.textMuted, fontSize = 14.sp)
                                }
                                BasicTextField(
                                    value = searchText,
                                    onValueChange = { searchText = it },
                                    singleLine = true,
                                    textStyle = TextStyle(color = colors.textPrimary, fontSize = 14.sp),
                                    cursorBrush = SolidColor(colors.accent),
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                            if (searchText.isNotEmpty()) {
                                IconButton(onClick = { searchText = "" }) {
                                    Icon(Icons.Rounded.Close, contentDescription = "清除", tint = colors.textMuted, modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    }
                }

                // 3. 排序 / 观看状态 / 风格 / 年份筛选胶囊
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (!prefs.isDefault || committedSearch.isNotBlank()) {
                                item(key = "filter_reset") {
                                    NativeAdaptivePill(
                                        title = strings.text("重置"),
                                        selected = false,
                                        icon = Icons.Rounded.Refresh,
                                        tint = colors.warning,
                                        onClick = {
                                            updatePreferences(MediaServerLibraryPreferences())
                                            searchText = ""
                                            committedSearch = ""
                                        },
                                    )
                                }
                            }
                            val sorts = listOf(
                                "date_created" to "最近入库",
                                "premiere_date" to "发行日期",
                                "rating" to "评分最高",
                                "name" to "名称排序",
                            )
                            items(sorts) { (key, label) ->
                                val isSelected = prefs.sortBy == key
                                NativeAdaptivePill(
                                    title = label,
                                    selected = isSelected,
                                    icon = if (isSelected) {
                                        if (prefs.sortOrder == "asc") Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward
                                    } else {
                                        null
                                    },
                                    onClick = {
                                        if (isSelected) {
                                            val toggled = if (prefs.sortOrder == "asc") "desc" else "asc"
                                            updatePreferences(prefs.copy(sortOrder = toggled))
                                        } else {
                                            updatePreferences(
                                                prefs.copy(
                                                    sortBy = key,
                                                    sortOrder = defaultMediaLibrarySortOrder(key),
                                                ),
                                            )
                                        }
                                    },
                                )
                            }
                            items(listOf("all" to "全部状态", "unplayed" to "未观看", "played" to "已观看")) { (key, label) ->
                                NativeAdaptivePill(
                                    title = label,
                                    selected = prefs.played == key,
                                    onClick = { updatePreferences(prefs.copy(played = key)) },
                                )
                            }
                        }
                        if (filterOptions.genres.isNotEmpty() || filterOptions.years.isNotEmpty()) {
                            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                item {
                                    NativeAdaptivePill(
                                        title = "全部类型",
                                        selected = prefs.genre.isEmpty(),
                                        onClick = { updatePreferences(prefs.copy(genre = "")) },
                                    )
                                }
                                items(filterOptions.genres.take(12)) { g ->
                                    NativeAdaptivePill(
                                        title = g,
                                        selected = prefs.genre == g,
                                        onClick = { updatePreferences(prefs.copy(genre = if (prefs.genre == g) "" else g)) },
                                    )
                                }
                                items(filterOptions.years.take(8)) { y ->
                                    NativeAdaptivePill(
                                        title = y.toString(),
                                        selected = prefs.year == y,
                                        onClick = { updatePreferences(prefs.copy(year = y.takeUnless { prefs.year == y })) },
                                    )
                                }
                            }
                        }
                    }
                }

                // 4. 统计汇总与状态反馈（带服务器品牌图标）
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            if (activeServer.isNotBlank()) {
                                NativeEntityLogo(
                                    kind = "mediaserver",
                                    value = activeServerType.ifBlank { activeServer },
                                    size = 18.dp,
                                    cornerRadius = 5.dp,
                                )
                            }
                            if (isLoading && totalCount == 0) {
                                NativeSkeletonBlock(
                                    cornerRadius = 5.dp,
                                    role = SkeletonSurfaceRole.Bar,
                                    modifier = Modifier.size(width = 108.dp, height = 13.dp),
                                )
                            } else {
                                val serverDisplay = mediaLibraryServerLabel(activeServer, strings.text("本地"))
                                Text(
                                    text = if (totalCount > 0) "共 $totalCount 项 · $serverDisplay" else serverDisplay,
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                )
                            }
                        }
                        statusTip?.let { tip ->
                            NativeAdaptiveBadge(tip, tint = colors.warning)
                        }
                    }
                }

                // 5. 内容网格
                if (showPrevious) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Button(
                            enabled = !isLoading && !isLoadingMore,
                            onClick = {
                                jumpJob?.cancel()
                                jumpJob = scope.launch { jumpTarget = pager.loadPrevious() }
                            },
                        ) {
                            Text(strings.text("加载上一页"))
                        }
                    }
                }
                if ((isLoading || isLoadingLibraries) && items.isEmpty()) {
                    nativePosterGridSkeletonItems(
                        columns = columns,
                        aspectRatio = if (isMusicLib) 1f else 2f / 3f,
                        inPanel = isMusicLib,
                    )
                } else if (items.isEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        CinematicPanel(padding = 24.dp) {
                            Text("当前筛选条件下暂无媒体内容", color = colors.textSecondary, fontSize = 14.sp)
                        }
                    }
                } else {
                    itemsIndexed(items, key = { idx, it -> "${it.itemId}_$idx" }) { _, entry ->
                        val isMusicEntry = isMusicLib || entry.isMusicItem
                        val ratio = if (isMusicEntry) 1f else (2f / 3f)
                        var menuExpanded by remember(entry.itemId) { mutableStateOf(false) }
                        var imageFailed by remember(entry.imageUrl) { mutableStateOf(false) }
                        val resolvedSrv = entry.server.ifBlank { activeServer }
                        val entryFavorited = isEntryFavorited(entry)
                        val entryWatched = entry.showsWatchedBadge || entry.played
                        val placeholderIcon = when {
                            entry.isMusicAlbum -> Icons.Rounded.Album
                            entry.isAudioTrack -> Icons.Rounded.MusicNote
                            isMusicLib -> Icons.Rounded.Album
                            entry.type.equals("Series", ignoreCase = true) || entry.type.equals("Season", ignoreCase = true) -> Icons.Rounded.Tv
                            entry.type.equals("Folder", ignoreCase = true) -> Icons.Rounded.Folder
                            else -> Icons.Rounded.Movie
                        }
                        Box(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .combinedClickable(
                                    onClick = {
                                    val isDirectAudioTrack = entry.isAudioTrack
                                    val isMusicAlbumEntry = entry.isMusicAlbum ||
                                        (isMusicLib && !isDirectAudioTrack)
                                    if (!isDirectAudioTrack && onOpenServerDetail != null && entry.itemId.isNotBlank()) {
                                        onOpenServerDetail(entry.itemId, resolvedSrv, entry.title, entry.imageUrl)
                                    } else {
                                        scope.launch {
                                            statusTip = null
                                            val manifest = repository.fetchVideoStreamInfo(entry.itemId, resolvedSrv)
                                            if (manifest != null) {
                                                val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                                val siblingAudio = if (isDirectAudioTrack || isMusicLib) {
                                                    items.filter { it.isAudioTrack || (!isMusicAlbumEntry && isMusicLib) }
                                                } else {
                                                    emptyList()
                                                }
                                                val audioQueue = siblingAudio.mapIndexed { qIdx, a ->
                                                    val aSrv = a.server.ifBlank { resolvedSrv }
                                                    MediaPlaybackRequest(
                                                        url = "",
                                                        title = a.title,
                                                        subtitle = listOfNotNull(
                                                            a.resolvedArtist.takeIf { it.isNotBlank() } ?: aSrv.ifBlank { null },
                                                            a.year.ifBlank { null },
                                                        ).joinToString(" · "),
                                                        artworkUrl = a.imageUrl,
                                                        isAudio = true,
                                                        itemId = a.itemId,
                                                        server = aSrv,
                                                        queueIndex = qIdx,
                                                        lazySpec = QueueTrackSpec.MediaServerItem(a.itemId, aSrv),
                                                    )
                                                }
                                                val curQIdx = siblingAudio.indexOfFirst { it.itemId == entry.itemId }.coerceAtLeast(0)
                                                onPlayMedia(
                                                    MediaPlaybackRequest(
                                                        url = manifest.contentUrl,
                                                        title = manifest.title.ifBlank { entry.title },
                                                        subtitle = listOfNotNull(
                                                            entry.resolvedArtist.takeIf { it.isNotBlank() } ?: resolvedSrv.ifBlank { null },
                                                            entry.year.ifBlank { null },
                                                        ).joinToString(" · "),
                                                        artworkUrl = entry.imageUrl,
                                                        isAudio = manifest.mediaType == "audio" || isMusicEntry,
                                                        lyricsLrc = lrc,
                                                        headers = manifest.headers,
                                                        sameOriginHeaders = manifest.sameOriginHeaders,
                                                        streamHeaders = manifest.streamHeaders,
                                                        proxyFallbackUrl = manifest.proxyFallbackUrl,
                                                        activeRouteKind = manifest.activeRouteKind,
                                                        fallbackRoutes = manifest.fallbackRoutes,
                                                        originUrl = manifest.originUrl,
                                                        itemId = manifest.itemId,
                                                        server = manifest.server.ifBlank { resolvedSrv },
                                                        serverType = manifest.serverType,
                                                        mediaSourceId = manifest.mediaSourceId.orEmpty(),
                                                        playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease,
                                                        progressSyncMode = manifest.progressSyncMode,
                                                        resumePositionMs = manifest.resumePositionMs,
                                                        chapters = manifest.chapters,
                                                        subtitles = manifest.subtitles.map {
                                                            SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                                                        },
                                                        queue = audioQueue,
                                                        queueIndex = curQIdx,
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
                                            } else if (onOpenServerDetail != null && entry.itemId.isNotBlank()) {
                                                onOpenServerDetail(entry.itemId, resolvedSrv, entry.title, entry.imageUrl)
                                            } else {
                                                onOpenMedia(
                                                    MediaCardItem(
                                                        tmdbId = entry.tmdbId,
                                                        mediaId = entry.mediaId ?: entry.itemId,
                                                        serverItemId = entry.itemId,
                                                        serverName = resolvedSrv,
                                                        serverType = entry.serverType.ifBlank { activeServerType },
                                                        title = entry.title,
                                                        year = entry.year,
                                                        type = if (MoviePilotRepository.isTvType(entry.type)) "电视剧" else "电影",
                                                        posterPath = entry.imageUrl,
                                                        inLibrary = true,
                                                    ),
                                                )
                                            }
                                        }
                                    }
                                    },
                                    onLongClick = {
                                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                        menuExpanded = true
                                    },
                                ),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .aspectRatio(ratio)
                                    .clip(RoundedCornerShape(13.dp))
                                    .background(Brush.linearGradient(listOf(colors.accent.copy(alpha = 0.22f), Color(0xFF28203A))))
                                    .border(0.6.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(13.dp)),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (!entry.imageUrl.isNullOrBlank() && !imageFailed) {
                                    AsyncImage(
                                        model = entry.imageUrl,
                                        contentDescription = entry.title,
                                        contentScale = ContentScale.Crop,
                                        onError = { imageFailed = true },
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                } else {
                                    Icon(
                                        imageVector = placeholderIcon,
                                        contentDescription = null,
                                        tint = colors.textMuted.copy(alpha = 0.68f),
                                        modifier = Modifier.size(34.dp),
                                    )
                                }
                                if (!isMusicEntry && (entry.unplayedEpisodeCount ?: 0) > 0) {
                                    NativeUnplayedCountBadge(
                                        unplayedCount = entry.unplayedEpisodeCount ?: 0,
                                        modifier = Modifier.align(Alignment.TopEnd).padding(6.dp),
                                    )
                                } else if (!isMusicEntry && entry.showsWatchedBadge) {
                                    Box(
                                        modifier = Modifier
                                            .align(Alignment.TopEnd)
                                            .padding(6.dp)
                                            .size(20.dp)
                                            .clip(CircleShape)
                                            .background(Color(0xFF2CC856)),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(Icons.Rounded.Check, contentDescription = "已观看", tint = Color.White, modifier = Modifier.size(12.dp))
                                    }
                                }
                            }
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = entry.title,
                                color = colors.textPrimary,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val sub = when {
                                entry.isMusicAlbum -> listOfNotNull(
                                    entry.resolvedArtist.takeIf { it.isNotBlank() },
                                    entry.childCount?.takeIf { it > 0 }?.let { "共 $it 首" }
                                        ?: entry.year.takeIf { it.isNotBlank() },
                                ).joinToString(" · ")
                                entry.isAudioTrack -> listOfNotNull(
                                    entry.resolvedArtist.takeIf { it.isNotBlank() },
                                    MoviePilotRepository.formatTrackDurationMs(entry.durationMs)
                                        ?: entry.year.takeIf { it.isNotBlank() },
                                ).joinToString(" · ")
                                else -> entry.subtitle.ifBlank { entry.year }
                            }
                            if (sub.isNotBlank()) {
                                Text(sub, color = colors.textMuted, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        DropdownMenu(
                            expanded = menuExpanded,
                            onDismissRequest = { menuExpanded = false },
                        ) {
                            DropdownMenuItem(
                                text = { Text(strings.text(if (entryFavorited) "取消收藏" else "添加收藏")) },
                                leadingIcon = {
                                    Icon(
                                        if (entryFavorited) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                                        contentDescription = null,
                                        tint = if (entryFavorited) Color(0xFFFF3B30) else colors.textPrimary,
                                    )
                                },
                                enabled = busyActionItemId == null,
                                onClick = {
                                    menuExpanded = false
                                    if (resolvedSrv.isBlank()) return@DropdownMenuItem
                                    val targetFav = !entryFavorited
                                    val key = favKey(resolvedSrv, entry.itemId)
                                    busyActionItemId = entry.itemId
                                    favoriteKeys = if (targetFav) favoriteKeys + key else favoriteKeys - key
                                    scope.launch {
                                        val res = repository.setMediaServerFavorite(
                                            server = resolvedSrv,
                                            itemId = entry.itemId,
                                            favorite = targetFav,
                                            title = entry.title,
                                            serverType = entry.serverType.ifBlank { activeServerType }.ifBlank { null },
                                            itemType = entry.type.ifBlank { null },
                                            mediaType = entry.mediaType.ifBlank { null },
                                            year = entry.year.ifBlank { null },
                                        )
                                        res.onSuccess { confirmed ->
                                            favoriteKeys = if (confirmed) favoriteKeys + key else favoriteKeys - key
                                            pager.updateItem(entry.itemId) { it.copy(favorite = confirmed) }
                                            statusTip = strings.text(if (confirmed) "已收藏" else "已取消收藏")
                                        }.onFailure { err ->
                                            favoriteKeys = if (entryFavorited) favoriteKeys + key else favoriteKeys - key
                                            statusTip = err.message ?: strings.text("收藏操作失败")
                                        }
                                        busyActionItemId = null
                                    }
                                },
                            )
                            if (!isMusicEntry) {
                                DropdownMenuItem(
                                    text = { Text(strings.text(if (entryWatched) "标记为未观看" else "标记为已观看")) },
                                    leadingIcon = {
                                        Icon(
                                            if (entryWatched) Icons.Rounded.VisibilityOff else Icons.Rounded.CheckCircle,
                                            contentDescription = null,
                                        )
                                    },
                                    enabled = busyActionItemId == null,
                                    onClick = {
                                        menuExpanded = false
                                        if (resolvedSrv.isBlank()) return@DropdownMenuItem
                                        val targetPlayed = !entryWatched
                                        busyActionItemId = entry.itemId
                                        scope.launch {
                                            val res = repository.setMediaServerPlayed(resolvedSrv, entry.itemId, targetPlayed)
                                            res.onSuccess {
                                                pager.updateItem(entry.itemId) {
                                                    it.copy(
                                                        played = targetPlayed,
                                                        playedKnown = true,
                                                        unplayedCount = if (targetPlayed) 0 else it.unplayedCount,
                                                    )
                                                }
                                                statusTip = strings.text(if (targetPlayed) "已标记为已观看" else "已标记为未观看")
                                            }.onFailure { err ->
                                                statusTip = err.message ?: strings.text("修改观看状态失败")
                                            }
                                            busyActionItemId = null
                                        }
                                    },
                                )
                            }
                            if (!activeServerType.equals("local", ignoreCase = true) && !activeServer.equals("MoviePilot Local", ignoreCase = true)) {
                                HorizontalDivider()
                                DropdownMenuItem(
                                    text = { Text(strings.text("删除"), color = colors.danger) },
                                    leadingIcon = {
                                        Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger)
                                    },
                                    enabled = busyActionItemId == null,
                                    onClick = {
                                        menuExpanded = false
                                        pendingDeleteEntry = entry
                                    },
                                )
                            }
                        }
                        }
                    }
                }
                if (isLoadingMore) {
                        nativePosterGridSkeletonItems(
                            columns = columns,
                            count = columns,
                            aspectRatio = if (isMusicLib) 1f else 2f / 3f,
                        inPanel = isMusicLib,
                    )
                }
            }
            }
            if (alphabet.isNotEmpty()) {
                // 仅索引实际显示期间让贴边助手避让，页面退出或切换排序后自动恢复。
                DisposableEffect(Unit) {
                    onIndexVisibilityChange(true)
                    onDispose { onIndexVisibilityChange(false) }
                }
                MediaLibraryAlphabet(
                    available = alphabet.map { it.letter }.toSet(),
                    selected = selectedLetter,
                    onSelect = ::jumpToLetter,
                    modifier = Modifier.align(Alignment.CenterEnd).padding(end = 1.dp),
                )
            }
            pendingDeleteEntry?.let { target ->
                val targetSrv = target.server.ifBlank { activeServer }
                AlertDialog(
                    onDismissRequest = { pendingDeleteEntry = null },
                    title = { Text(strings.text("删除媒体")) },
                    text = {
                        Text(
                            strings.text(
                                "确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。",
                                target.title,
                            ),
                        )
                    },
                    confirmButton = {
                        TextButton(
                            colors = ButtonDefaults.textButtonColors(contentColor = colors.danger),
                            onClick = {
                                pendingDeleteEntry = null
                                if (targetSrv.isBlank() || busyActionItemId != null) return@TextButton
                                busyActionItemId = target.itemId
                                scope.launch {
                                    val res = repository.deleteMediaServerItem(targetSrv, target.itemId)
                                    res.onSuccess {
                                        pager.removeItem(targetSrv, target.itemId)
                                        statusTip = strings.text("已从媒体服务器删除")
                                    }.onFailure { err ->
                                        statusTip = err.message ?: strings.text("删除失败")
                                    }
                                    busyActionItemId = null
                                }
                            },
                        ) {
                            Text(strings.text("确认删除"))
                        }
                    },
                    dismissButton = {
                        TextButton(onClick = { pendingDeleteEntry = null }) {
                            Text(strings.text("取消"))
                        }
                    },
                )
            }
        }
    }
}

/** 媒体库右侧的名称索引，支持点按、拖动和电视焦点。 */
@Composable
private fun MediaLibraryAlphabet(
    available: Set<String>,
    selected: String?,
    onSelect: (String, Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val letters = remember { listOf("#") + ('A'..'Z').map(Char::toString) }
    val currentSelect by rememberUpdatedState(onSelect)
    val label = rememberMoviePilotStrings().text("媒体库首字母索引")
    BoxWithConstraints(
        modifier = modifier.width(40.dp).semantics { contentDescription = label },
        contentAlignment = Alignment.CenterEnd,
    ) {
        val rowHeight = minOf(maxHeight / letters.size, 13.dp)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .pointerInput(available, rowHeight) {
                    var previous: String? = null
                    detectVerticalDragGestures(
                        onDragEnd = { previous = null },
                        onDragCancel = { previous = null },
                    ) { change, _ ->
                        val row = (change.position.y / rowHeight.toPx()).toInt()
                        val letter = letters.getOrNull(row)
                        if (change.position.y >= 0f && letter != null && letter in available && letter != previous) {
                            previous = letter
                            currentSelect(letter, true)
                        }
                    }
                },
            horizontalAlignment = Alignment.End,
        ) {
            letters.forEach { letter ->
                val enabled = letter in available
                val active = letter == selected
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(rowHeight)
                        .clickable(enabled = enabled) { onSelect(letter, false) }
                        .semantics { contentDescription = letter }
                        .testTag("media-library-index-$letter"),
                    contentAlignment = Alignment.CenterEnd,
                ) {
                    Box(
                        modifier = Modifier.width(18.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = letter,
                            modifier = Modifier
                                .background(if (active) colors.accent else Color.Transparent, CircleShape)
                                .padding(horizontal = 2.dp),
                            style = TextStyle(shadow = Shadow(
                                color = if (colors.isDark) Color.Black else Color.White,
                                blurRadius = 2f,
                            )),
                            fontWeight = FontWeight.SemiBold,
                            color = when {
                                active -> Color.White
                                enabled -> colors.textPrimary
                                else -> colors.textMuted.copy(alpha = 0.5f)
                            },
                            fontSize = minOf(10f, (rowHeight.value - 2).coerceAtLeast(6f)).sp,
                        )
                    }
                }
            }
        }
    }
}
