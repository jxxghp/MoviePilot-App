package com.moviepilot.tv

import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.media3.common.Player
import com.moviepilot.designsystem.moviePilotText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.key
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.designsystem.rememberForegroundRevision
import com.moviepilot.media.LocalForceTvPlayback
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.isBlurayFolder
import com.moviepilot.media.isBurnedSubtitleVariant
import com.moviepilot.media.manualPlaybackOnly
import com.moviepilot.media.playbackVersionName
import com.moviepilot.media.PlaybackVariant
import com.moviepilot.media.expandMultipartPlayback
import com.moviepilot.media.playbackVariants
import com.moviepilot.media.resolveEpisodeVariant
import com.moviepilot.media.withAccountTracks
import com.moviepilot.media.withVariant
import com.moviepilot.media.bluray.resolveRemoteDisc
import com.moviepilot.media.NativeMediaPlayerOverlay
import com.moviepilot.media.QueueTrackSpec
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import com.moviepilot.rustbridge.CalendarEntryDto
import com.moviepilot.rustbridge.ContinueWatchingItem
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.MusicAlbumDto
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.launch

/** Android TV 发现页内存快照，避免 Tab 切换或详情返回时整页重拉与白屏转圈。 */
class TvDiscoverCacheSnapshot(
    val trending: List<MediaCardItem>,
    val movies: List<MediaCardItem>,
    val tvs: List<MediaCardItem>,
    val doubanShowing: List<MediaCardItem>,
    val doubanTop250: List<MediaCardItem>,
    val hotMusic: List<MusicAlbumDto>,
    val heroMedia: MediaCardItem?,
)

/** Android TV 片库中枢内存快照（按服务器缓存合集与分库最新货架）。 */
data class TvLibraryHubCacheSnapshot(
    val servers: List<String>,
    val activeServer: String,
    val allLibraries: List<MediaServerLibraryDto>,
    val continueWatching: List<ContinueWatchingItem>,
    val favorites: List<MediaCardItem>,
    val fallbackLatest: List<MediaCardItem>,
    val collectionsByServer: Map<String, List<MediaServerBrowseItemDto>>,
    val shelvesByServer: Map<String, List<TvLibraryLatestShelf>>,
    val heroItem: TvLibraryHeroItem?,
)

/** Android TV 音乐页内存快照。 */
class TvMusicCacheSnapshot(
    val mode: String,
    val libraryItems: List<MediaServerBrowseItemDto>,
    val discoverAlbums: List<MusicAlbumDto>,
)

/** 绑定当前 TV 登录会话的 Tab 级内存缓存；登出或切换实例/令牌后自动重建并清空。 */
class TvSessionTabCache {
    var discover: TvDiscoverCacheSnapshot? = null
    var libraryHub: TvLibraryHubCacheSnapshot? = null
    var subscriptions: List<SubscribeItemDto>? = null
    var subscribeFilter: String = "全部"
    var subscribeLoadedNonce: Int = -1
    val calendarByWeek: MutableMap<Int, List<CalendarEntryDto>> = mutableMapOf()
    var music: TvMusicCacheSnapshot? = null
    val libraryPinyinIndex: TvLibraryPinyinIndex = TvLibraryPinyinIndex()
}

/** Android TV 独立主入口 Activity（横屏沉浸客厅影院体验）。 */
class TvMainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, window.decorView).apply {
            hide(WindowInsetsCompat.Type.systemBars())
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }

        val initialTab = intent?.getStringExtra("tv_tab")
        val initialSearchQuery = intent?.getStringExtra("tv_search_query")
        val initialOpenProfile = intent?.getBooleanExtra("tv_open_profile", false) == true
        val autoServer = intent?.getStringExtra("tv_server")
        val autoUser = intent?.getStringExtra("tv_username")
        val autoPass = intent?.getStringExtra("tv_password")
        val autoShowConnect = intent?.getBooleanExtra("tv_show_connect", false) == true

        setContent {
            val appearanceStore = remember { NativeAppearanceStore(applicationContext) }
            MoviePilotTheme(appearanceStore = appearanceStore) {
                CompositionLocalProvider(LocalForceTvPlayback provides true) {
                    TvMainShell(
                        initialTabName = initialTab,
                        initialSearchQuery = initialSearchQuery,
                        initialOpenProfile = initialOpenProfile,
                        autoServer = autoServer,
                        autoUser = autoUser,
                        autoPass = autoPass,
                        forceConnectOverlay = autoShowConnect,
                    )
                }
            }
        }
    }
}

private sealed interface TvRoute {
    data class MediaDetail(
        val itemId: String? = null,
        val server: String = "",
        val fallbackMedia: MediaCardItem? = null,
    ) : TvRoute

    data object ProfileSettings : TvRoute
}

/** 按当前实例与账号维护电视导航，切换账号或回到前台时重新校验可见媒体服务器。 */
@Composable
private fun TvMainShell(
    initialTabName: String?,
    initialSearchQuery: String?,
    initialOpenProfile: Boolean,
    autoServer: String?,
    autoUser: String?,
    autoPass: String?,
    forceConnectOverlay: Boolean,
) {
    val context = LocalContext.current
    val repository = remember(context) { MoviePilotRepository.shared(context) }
    val session by repository.session.collectAsState()
    val scope = rememberCoroutineScope()

    var pendingLibrarySubRoute by remember {
        mutableStateOf<TvLibrarySubRoute?>(
            when (initialTabName?.lowercase()) {
                "collections" -> TvLibrarySubRoute.Collections
                "favorites" -> TvLibrarySubRoute.Favorites
                "library-browser" -> TvLibrarySubRoute.Browser(null)
                else -> null
            },
        )
    }
    var librarySubViewActive by remember { mutableStateOf(false) }
    var selectedTab by remember {
        mutableStateOf(
            when (initialTabName?.lowercase()) {
                "discover", "发现" -> TvNavTab.Discover
                "subscribe" -> TvNavTab.Subscribe
                "calendar" -> TvNavTab.Calendar
                "music" -> TvNavTab.Music
                "search" -> TvNavTab.Search
                else -> TvNavTab.Library
            },
        )
    }
    val backStack = remember {
        mutableStateListOf<TvRoute>().apply {
            if (initialOpenProfile) add(TvRoute.ProfileSettings)
        }
    }
    val backdropState = remember { TvBackdropState() }
    var activePlayerRequest by remember { mutableStateOf<MediaPlaybackRequest?>(null) }
    var audioPlayerMinimized by remember { mutableStateOf(false) }
    var audioShuffleEnabled by remember { mutableStateOf(false) }
    var audioRepeatMode by remember { mutableIntStateOf(Player.REPEAT_MODE_OFF) }
    var openingPlayback by remember { mutableStateOf<Pair<String, String?>?>(null) }
    var searchPrefillQuery by remember { mutableStateOf(initialSearchQuery.orEmpty()) }
    var initialSearchDomain by remember { mutableStateOf("媒体库") }
    var pendingSubSheet by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var confirmUnsubscribeTarget by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var showConnectModal by remember { mutableStateOf(forceConnectOverlay) }
    var subscribeRefreshNonce by remember { mutableIntStateOf(0) }
    var playbackRefreshNonce by remember { mutableIntStateOf(0) }
    var libraryRestoreFocusNonce by remember { mutableIntStateOf(0) }

    // 支持本地调试/模拟器直连启动参数（绝不写入源码硬编码凭据）
    LaunchedEffect(autoServer, autoUser, autoPass) {
        if (!autoServer.isNullOrBlank() && !autoUser.isNullOrBlank() && !autoPass.isNullOrBlank()) {
            repository.secretStore.keepLogin = true
            repository.secretStore.allowSelfSignedTls = true
            repository.login(
                serverUrl = autoServer,
                username = autoUser,
                password = autoPass,
            )
            repository.hydrateAuthenticatedSession(skipFreshProfile = true)
        } else if (session is SessionState.Authenticated) {
            repository.hydrateAuthenticatedSession(skipFreshProfile = true)
        }
    }

    var pendingPlayback by remember { mutableStateOf<Job?>(null) }
    var versionDialog by remember(session) { mutableStateOf<Pair<MediaPlaybackRequest, List<PlaybackVariant>>?>(null) }

    val isPlayerFullscreen = activePlayerRequest != null && !audioPlayerMinimized
    BackHandler(enabled = isPlayerFullscreen || openingPlayback != null || confirmUnsubscribeTarget != null || backStack.isNotEmpty() || showConnectModal) {
        when {
            isPlayerFullscreen -> {
                if (activePlayerRequest?.isAudio == true) {
                    audioPlayerMinimized = true
                } else {
                    pendingPlayback?.cancel()
                    openingPlayback = null
                    activePlayerRequest = null
                }
            }
            openingPlayback != null -> {
                pendingPlayback?.cancel()
                openingPlayback = null
            }
            confirmUnsubscribeTarget != null -> confirmUnsubscribeTarget = null
            showConnectModal && session is SessionState.Authenticated -> showConnectModal = false
            backStack.isNotEmpty() -> backStack.removeAt(backStack.lastIndex)
        }
    }

    /** 首播与切换都必须先解析地址，点击后立即切入全屏播放缓冲页，忽略退出、换账号和连续点选前的旧请求。 */
    fun playTarget(target: MediaPlaybackRequest, preserveMinimized: Boolean = false) {
        val auth = session as? SessionState.Authenticated ?: return
        val previous = activePlayerRequest
        pendingPlayback?.cancel()
        if (!target.isAudio && previous == null) {
            openingPlayback = target.title to target.artworkUrl
        }
        pendingPlayback = scope.launch {
            val resolved = runCatching {
                val selected = target.resolveEpisodeVariant(repository, context)
                val expanded = expandMultipartPlayback(repository, selected) ?: return@runCatching null
                if (repository.session.value !== auth || !isActive) return@launch
                val manifest = when (val spec = expanded.lazySpec) {
                    is QueueTrackSpec.MediaServerItem -> repository.fetchVideoStreamInfo(
                        spec.itemId, spec.server, mediaSourceId = spec.mediaSourceId,
                    )
                    else -> null
                }
                manifest?.let { expanded.withTvManifest(it, auth.serverUrl, repository.secretStore.allowSelfSignedTls) }
                    ?.withAccountTracks(repository, auth)
                    ?.takeIf { isActive && repository.session.value === auth }
                    ?.resolveRemoteDisc(repository, context.cacheDir)
            }.getOrNull()
            if (!isActive || repository.session.value !== auth || previous?.url != activePlayerRequest?.url) {
                resolved?.blurayMainPlayback?.close()
                openingPlayback = null
                return@launch
            }
            if (resolved == null) {
                openingPlayback = null
                val message = if (target.isAudio) "没有可播放的音源，请重新选曲" else "未获取到播放地址，请检查连接后重试"
                Toast.makeText(context, message, Toast.LENGTH_LONG).show()
                return@launch
            }
            // 引擎初始化时会捕获队列，继续观看也需要先补齐，超时则正常单集播放。
            if (!resolved.isAudio && resolved.queue.isEmpty() && resolved.episodeNumber != null) {
                val siblings = kotlinx.coroutines.withTimeoutOrNull(2500) {
                    runCatching { repository.fetchSiblingEpisodesForPlayback(resolved.itemId, resolved.server) }.getOrNull()
                }
                if (!isActive || repository.session.value !== auth || previous?.url != activePlayerRequest?.url) {
                    resolved.blurayMainPlayback?.close()
                    openingPlayback = null
                    return@launch
                }
                if (siblings != null) {
                    openingPlayback = null
                    activePlayerRequest = resolved.copy(
                        queue = siblings.second.map { it.tvQueueItem(resolved.server) }, queueIndex = siblings.third,
                    )
                    return@launch
                }
            }
            openingPlayback = null
            if (!preserveMinimized || !resolved.isAudio) {
                audioPlayerMinimized = false
            }
            activePlayerRequest = resolved
        }
    }

    /** 从详情页传入整季/专辑及选中序号：音频直接拉起全屏 LRC 音频舞台，视频仅在多版本时弹出版本选择框。 */
    fun launchServerPlayback(
        itemId: String,
        server: String,
        title: String,
        poster: String?,
        episodeQueue: List<MediaServerBrowseItemDto> = emptyList(),
        queueIndex: Int = 0,
        isAudio: Boolean = false,
        subtitle: String = "",
        albumTitle: String = "",
        initialPositionMsOverride: Long? = null,
    ) {
        val resolvedAudio = isAudio || episodeQueue.getOrNull(queueIndex)?.isAudioTrack == true
        val queue = episodeQueue.mapIndexed { idx, item ->
            item.tvQueueItem(server, audio = resolvedAudio).let { req ->
                val withMeta = if (resolvedAudio && albumTitle.isNotBlank() && req.albumTitle.isBlank()) {
                    req.copy(albumTitle = albumTitle, artworkUrl = req.artworkUrl ?: poster)
                } else {
                    req
                }
                if (initialPositionMsOverride != null && idx == queueIndex) {
                    withMeta.copy(
                        resumePositionMs = initialPositionMsOverride,
                        initialPositionMsOverride = initialPositionMsOverride,
                    )
                } else {
                    withMeta
                }
            }
        }
        val auth = session as? SessionState.Authenticated ?: return
        val target = MediaPlaybackRequest(
            url = "",
            title = title,
            subtitle = subtitle,
            albumTitle = albumTitle,
            isAudio = resolvedAudio,
            artworkUrl = poster,
            itemId = itemId,
            server = server,
            resumePositionMs = initialPositionMsOverride ?: 0L,
            initialPositionMsOverride = initialPositionMsOverride,
            lazySpec = QueueTrackSpec.MediaServerItem(itemId, server),
            queue = queue,
            queueIndex = queueIndex,
        )
        if (resolvedAudio) {
            playTarget(target)
            return
        }
        pendingPlayback?.cancel()
        openingPlayback = title to poster
        pendingPlayback = scope.launch {
            val sources = kotlinx.coroutines.withTimeoutOrNull(2500) {
                runCatching { repository.fetchMediaServerItemDetail(itemId, server, enrichMetadata = false)?.mediaSources }.getOrNull()
            }.orEmpty()
            val variants = playbackVariants(context, sources)
                .filter { it.source.id.isNotBlank() }
                .distinctBy { it.source.id }
            if (!isActive || repository.session.value !== auth) {
                openingPlayback = null
                return@launch
            }
            val needsVersionPicker = variants.size > 1 ||
                variants.singleOrNull()?.source?.isBurnedSubtitleVariant == true
            if (needsVersionPicker) {
                openingPlayback = null
                versionDialog = target to variants
            } else {
                playTarget(variants.firstOrNull()?.let(target::withVariant) ?: target)
            }
        }
    }

    val auth = session as? SessionState.Authenticated
    if (auth == null || showConnectModal) {
        TvConnectScreen(
            repository = repository,
            onConnected = {
                showConnectModal = false
                scope.launch { repository.hydrateAuthenticatedSession(skipFreshProfile = true) }
            },
        )
        return
    }

    // 仅在实例地址或令牌真正变更时重建媒体服务器探测与 Tab 缓存，避免资料水合触发重复请求
    val authSessionKey = "${auth.serverUrl}|${auth.token}"
    val userAvatarUrl = remember(auth.identity.avatar, auth.serverUrl) {
        repository.resolveImageUrl(auth.identity.avatar)
    }
    val tabCache = remember(authSessionKey) { TvSessionTabCache() }
    var hasCheckedMediaServers by remember(authSessionKey) { mutableStateOf(false) }
    var hasMediaServer by remember(authSessionKey) { mutableStateOf(false) }
    val showsLibraryTab = !hasCheckedMediaServers || hasMediaServer
    val foreground = rememberForegroundRevision()
    LaunchedEffect(authSessionKey, foreground) {
        if (foreground > 0) {
            launch { runCatching { repository.hydrateAuthenticatedSession(skipFreshProfile = false) } }
        }
        val clients = repository.fetchMediaServerClients()
        val currentKey = (repository.session.value as? SessionState.Authenticated)?.let { "${it.serverUrl}|${it.token}" }
        if (!isActive || currentKey != authSessionKey) return@LaunchedEffect
        hasMediaServer = clients.any { it.name.isNotBlank() }
        hasCheckedMediaServers = true
        if (!hasMediaServer && selectedTab == TvNavTab.Library) {
            librarySubViewActive = false
            pendingLibrarySubRoute = null
            selectedTab = TvNavTab.Discover
        }
        if (hasMediaServer) {
            // 登录或回到前台后在后台静默预热 Emby 等媒体库拼音索引，进入搜索页时首字母检索零等待。
            launch { runCatching { tabCache.libraryPinyinIndex.ensureLoaded(repository) } }
        }
    }

    val currentOverlay = backStack.lastOrNull()
    val useSharpHero = (currentOverlay is TvRoute.MediaDetail) ||
        (currentOverlay == null && (selectedTab == TvNavTab.Discover || (selectedTab == TvNavTab.Library && !librarySubViewActive)))
    val hidesTopBar = selectedTab == TvNavTab.Library && librarySubViewActive
    val focusManager = LocalFocusManager.current
    val navSelectedFocus = remember { FocusRequester() }
    val searchInputFocus = remember { FocusRequester() }
    val tabFocusMemories = remember(authSessionKey) { mutableMapOf<TvNavTab, TvFocusMemory>() }
    val activeTabFocusMemory = tabFocusMemories.getOrPut(selectedTab) { TvFocusMemory() }
    val minimizedAudioRequest = activePlayerRequest?.takeIf { it.isAudio && audioPlayerMinimized }
    val hasModalOverlay = isPlayerFullscreen || openingPlayback != null || pendingSubSheet != null || confirmUnsubscribeTarget != null || versionDialog != null
    val hasOverlay = currentOverlay != null
    val mainShellFocusable = !hasOverlay && !hasModalOverlay
    val detailOverlayFocusable = hasOverlay && !hasModalOverlay
    var initialShellFocusDone by remember { mutableStateOf(false) }

    // 浮层或播放器覆盖期间通过 SideEffect 冻结非片库页签焦点记忆，避免组合阶段直接产生副作用。
    SideEffect {
        if (!mainShellFocusable) {
            activeTabFocusMemory.trackingEnabled = false
        }
    }

    // 仅在被浮层/播放器遮盖时清空底层焦点；返回主界面时优先恢复内容区（片库含二级页由 restoreFocusNonce 协同，其余页签由 TvFocusMemory 精准回焦）。
    LaunchedEffect(mainShellFocusable, detailOverlayFocusable, currentOverlay) {
        if (!mainShellFocusable) {
            activeTabFocusMemory.trackingEnabled = false
            focusManager.clearFocus(force = true)
            return@LaunchedEffect
        }
        activeTabFocusMemory.trackingEnabled = false
        androidx.compose.runtime.withFrameNanos { }
        when {
            hidesTopBar -> {
                // 片库二级页（分库浏览/合集/收藏）隐藏了顶栏，必须把焦点交还给当前二级子视图锚点。
                activeTabFocusMemory.trackingEnabled = true
                libraryRestoreFocusNonce++
            }
            selectedTab == TvNavTab.Search -> {
                activeTabFocusMemory.trackingEnabled = true
                androidx.compose.runtime.withFrameNanos { }
                if (runCatching { searchInputFocus.requestFocus() }.isFailure) {
                    runCatching { navSelectedFocus.requestFocus() }
                }
            }
            selectedTab == TvNavTab.Library && initialShellFocusDone -> {
                // 从详情/播放器返回片库一级中枢时由片库自身 hubItemFocusMap 恢复上次聚焦卡片。
                activeTabFocusMemory.trackingEnabled = true
                libraryRestoreFocusNonce++
            }
            initialShellFocusDone && activeTabFocusMemory.hasTarget() -> {
                var restored = activeTabFocusMemory.restore()
                if (!restored) {
                    androidx.compose.runtime.withFrameNanos { }
                    restored = activeTabFocusMemory.restore()
                }
                activeTabFocusMemory.trackingEnabled = true
                if (!restored) {
                    runCatching { navSelectedFocus.requestFocus() }
                }
            }
            !initialShellFocusDone -> {
                initialShellFocusDone = true
                activeTabFocusMemory.trackingEnabled = true
                runCatching { navSelectedFocus.requestFocus() }
            }
            else -> {
                activeTabFocusMemory.trackingEnabled = true
            }
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        // 全局 100% 全出血动态海报氛围背景（仅内部读取 backdropState，切换焦点不触发 Shell 整树重组）
        TvCinematicBackdrop(state = backdropState, sharpHero = useSharpHero)

        // 保持主 Tab 导航与内容存活于组合树中；打开详情、弹窗或播放器时隐藏并彻底阻断底层焦点进入，返回后零转圈、秒恢复
        CompositionLocalProvider(LocalTvFocusMemory provides activeTabFocusMemory) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = if (hasOverlay) 0f else 1f }
                .tvFocusLayer(active = mainShellFocusable),
        ) {
            if (!hidesTopBar) {
                TvTopNavigationBar(
                    selectedTab = selectedTab,
                    hasMediaServer = showsLibraryTab,
                    userName = auth.identity.name,
                    userAvatarUrl = userAvatarUrl,
                    onSelectTab = {
                        if (it != TvNavTab.Library) librarySubViewActive = false
                        selectedTab = it
                    },
                    onOpenSearch = {
                        librarySubViewActive = false
                        initialSearchDomain = "媒体库"
                        selectedTab = TvNavTab.Search
                    },
                    onOpenProfile = { backStack.add(TvRoute.ProfileSettings) },
                    selectedTabFocusRequester = navSelectedFocus,
                    minimizedAudio = minimizedAudioRequest,
                    onResumeMinimizedAudio = { audioPlayerMinimized = false },
                    onStopMinimizedAudio = {
                        pendingPlayback?.cancel()
                        audioPlayerMinimized = false
                        activePlayerRequest = null
                    },
                )
            }

            Box(modifier = Modifier.weight(1f)) {
                AnimatedContent(
                    targetState = selectedTab,
                    transitionSpec = {
                        (fadeIn(tween(180)) + scaleIn(initialScale = 0.988f, animationSpec = tween(180)))
                            .togetherWith(fadeOut(tween(120)))
                    },
                    label = "tv_tab_transition",
                ) { activeTab ->
                when (activeTab) {
                    TvNavTab.Library -> TvLibraryScreen(
                        repository = repository,
                        authSessionKey = authSessionKey,
                        playbackRefreshNonce = playbackRefreshNonce,
                        pendingSubRoute = pendingLibrarySubRoute,
                        onConsumePendingSubRoute = { pendingLibrarySubRoute = null },
                        onSubViewChanged = { librarySubViewActive = it },
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropState.url = it },
                        onOpenServerItem = { id, srv, title, poster ->
                            backStack.add(
                                TvRoute.MediaDetail(
                                    itemId = id,
                                    server = srv,
                                    fallbackMedia = MediaCardItem(title = title, posterPath = poster, serverItemId = id, serverName = srv),
                                ),
                            )
                        },
                        onQuickPlayServerItem = { id, srv, title, poster -> launchServerPlayback(id, srv, title, poster) },
                        restoreFocusNonce = libraryRestoreFocusNonce,
                    )
                    TvNavTab.Discover -> TvHomeScreen(
                        repository = repository,
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropState.url = it },
                        onOpenMedia = { card ->
                            backStack.add(
                                TvRoute.MediaDetail(
                                    itemId = card.serverItemId,
                                    server = card.serverName.orEmpty(),
                                    fallbackMedia = card,
                                ),
                            )
                        },
                        onOpenMusicTab = { selectedTab = TvNavTab.Music },
                    )
                    TvNavTab.Subscribe -> TvSubscribeScreen(
                        repository = repository,
                        cache = tabCache,
                        refreshNonce = subscribeRefreshNonce,
                        onDiscover = { initialSearchDomain = "影视"; selectedTab = TvNavTab.Search },
                        onBackdropChanged = { if (!hasOverlay) backdropState.url = it },
                        onSelectSubscription = { sub -> pendingSubSheet = sub },
                        onOpenMedia = { card ->
                            backStack.add(TvRoute.MediaDetail(fallbackMedia = card))
                        },
                    )
                    TvNavTab.Calendar -> TvCalendarScreen(
                        repository = repository,
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropState.url = it },
                        onOpenMedia = { card ->
                            backStack.add(TvRoute.MediaDetail(fallbackMedia = card))
                        },
                    )
                    TvNavTab.Music -> TvMusicScreen(
                        repository = repository,
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropState.url = it },
                        onPlayAudioTrack = { playTarget(it) },
                        minimizedAudio = minimizedAudioRequest,
                        onResumeMinimizedAudio = { audioPlayerMinimized = false },
                        onStopMinimizedAudio = {
                            pendingPlayback?.cancel()
                            audioPlayerMinimized = false
                            activePlayerRequest = null
                        },
                    )
                    TvNavTab.Search -> TvSearchScreen(
                        repository = repository,
                        initialQuery = searchPrefillQuery,
                        initialDomain = initialSearchDomain,
                        searchBoxFocusRequester = searchInputFocus,
                        libraryPinyinIndex = tabCache.libraryPinyinIndex,
                        onBackdropChanged = { if (!hasOverlay) backdropState.url = it },
                        onOpenMedia = { card ->
                            backStack.add(
                                TvRoute.MediaDetail(
                                    itemId = card.serverItemId,
                                    server = card.serverName.orEmpty(),
                                    fallbackMedia = card,
                                ),
                            )
                        },
                        onOpenServerItem = { id, srv, title, poster ->
                            backStack.add(
                                TvRoute.MediaDetail(
                                    itemId = id,
                                    server = srv,
                                    fallbackMedia = MediaCardItem(title = title, posterPath = poster, serverItemId = id, serverName = srv),
                                ),
                            )
                        },
                    )
                }
                }
            }
        }
        }

        AnimatedContent(
            targetState = currentOverlay,
            transitionSpec = {
                (fadeIn(tween(190)) + scaleIn(initialScale = 0.985f, animationSpec = tween(190)))
                    .togetherWith(fadeOut(tween(130)))
            },
            label = "tv_overlay_transition",
        ) { overlay ->
            if (overlay != null) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .tvFocusLayer(active = detailOverlayFocusable),
                ) {
                    when (overlay) {
                        is TvRoute.MediaDetail -> TvMediaDetailScreen(
                            repository = repository,
                            itemId = overlay.itemId,
                            server = overlay.server,
                            fallbackMedia = overlay.fallbackMedia,
                            isActiveLayer = detailOverlayFocusable,
                            onBackdropChanged = { backdropState.url = it },
                            onBack = { if (backStack.isNotEmpty()) backStack.removeAt(backStack.lastIndex) },
                            onOpenServerItem = { id, srv, title, poster ->
                                backStack.add(
                                    TvRoute.MediaDetail(
                                        itemId = id,
                                        server = srv,
                                        fallbackMedia = MediaCardItem(title = title, posterPath = poster, serverItemId = id, serverName = srv),
                                    ),
                                )
                            },
                            onOpenMedia = { card ->
                                backStack.add(
                                    TvRoute.MediaDetail(
                                        itemId = card.serverItemId,
                                        server = card.serverName.orEmpty(),
                                        fallbackMedia = card,
                                    ),
                                )
                            },
                            onPlayServerItem = { id, srv, title, poster, queue, queueIndex ->
                                launchServerPlayback(id, srv, title, poster, queue, queueIndex)
                            },
                            onRestartServerItem = { id, srv, title, poster, queue, queueIndex ->
                                launchServerPlayback(
                                    itemId = id,
                                    server = srv,
                                    title = title,
                                    poster = poster,
                                    episodeQueue = queue,
                                    queueIndex = queueIndex,
                                    initialPositionMsOverride = 0L,
                                )
                            },
                            onPlayAudioItem = { id, srv, title, subtitle, albumTitle, poster, queue, queueIndex ->
                                launchServerPlayback(
                                    itemId = id,
                                    server = srv,
                                    title = title,
                                    poster = poster,
                                    episodeQueue = queue,
                                    queueIndex = queueIndex,
                                    isAudio = true,
                                    subtitle = subtitle,
                                    albumTitle = albumTitle,
                                )
                            },
                            onSearchCast = { actorName ->
                                backStack.clear()
                                librarySubViewActive = false
                                searchPrefillQuery = actorName
                                initialSearchDomain = "影视"
                                selectedTab = TvNavTab.Search
                            },
                        )
                        TvRoute.ProfileSettings -> TvProfileSettingsScreen(
                            auth = auth,
                            repository = repository,
                            userAvatarUrl = userAvatarUrl,
                            onBack = { if (backStack.isNotEmpty()) backStack.removeAt(backStack.lastIndex) },
                            onSwitchAccount = { showConnectModal = true },
                            onServerSwitched = {
                                backStack.clear()
                                scope.launch { repository.hydrateAuthenticatedSession(skipFreshProfile = true) }
                            },
                            onSignOut = {
                                backStack.clear()
                                repository.logout()
                            },
                        )
                    }
                }
            }
        }

        // 遥控器订阅操作弹窗（查看详情 / 暂停或恢复订阅 / 取消订阅二次确认）
        val subModal = pendingSubSheet
        if (subModal != null) {
            val isPaused = subModal.state.equals("S", ignoreCase = true)
            val detailSubtitle = listOfNotNull(
                subModal.type.takeIf { it.isNotBlank() },
                subModal.season?.let { "第 $it 季" },
                subModal.year.takeIf { it.isNotBlank() },
                if (isPaused) "已暂停" else "追更中",
            ).joinToString(" · ")
            TvActionSheetDialog(
                title = subModal.name,
                subtitle = detailSubtitle,
                posterUrl = subModal.poster ?: subModal.backdrop,
                onDismiss = { pendingSubSheet = null },
                actions = listOf(
                    TvSheetAction(
                        label = "查看影片详情",
                        icon = Icons.Rounded.Info,
                        primary = true,
                        onClick = {
                            backStack.add(
                                TvRoute.MediaDetail(
                                    fallbackMedia = MediaCardItem(
                                        title = subModal.name,
                                        year = subModal.year,
                                        type = subModal.type,
                                        posterPath = subModal.poster,
                                        backdropPath = subModal.backdrop,
                                        source = subModal.mediaSource,
                                        tmdbId = subModal.mediaId.toIntOrNull().takeIf { subModal.mediaSource == "themoviedb" },
                                        doubanId = subModal.mediaId.takeIf { subModal.mediaSource == "douban" },
                                        mediaId = subModal.mediaId,
                                        season = subModal.season,
                                    ),
                                ),
                            )
                        },
                    ),
                    TvSheetAction(
                        label = if (isPaused) "恢复订阅" else "暂停订阅",
                        icon = if (isPaused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                        onClick = {
                            val targetState = if (isPaused) "R" else "S"
                            scope.launch {
                                val ok = runCatching { repository.toggleSubscriptionState(subModal.id, targetState) }.getOrDefault(false)
                                Toast.makeText(
                                    context,
                                    if (ok) {
                                        if (isPaused) "已恢复「${subModal.name}」订阅" else "已暂停「${subModal.name}」订阅"
                                    } else {
                                        "更新订阅状态失败"
                                    },
                                    Toast.LENGTH_SHORT,
                                ).show()
                                if (ok) subscribeRefreshNonce++
                            }
                        },
                    ),
                    TvSheetAction(
                        label = moviePilotText("取消订阅"),
                        icon = Icons.Rounded.DeleteOutline,
                        destructive = true,
                        onClick = { confirmUnsubscribeTarget = subModal },
                    ),
                ),
            )
        }

        // 取消订阅前的防误触二次确认浮层（同窗口焦点隔离，防止遥控器连按误删订阅）
        val confirmSub = confirmUnsubscribeTarget
        if (confirmSub != null) {
            TvActionSheetDialog(
                title = "确认取消订阅？",
                subtitle = "将取消「${confirmSub.name}」的追更订阅，已入库影片不会被删除。",
                posterUrl = confirmSub.poster ?: confirmSub.backdrop,
                onDismiss = { confirmUnsubscribeTarget = null },
                actions = listOf(
                    TvSheetAction(
                        label = "确认取消订阅",
                        icon = Icons.Rounded.DeleteOutline,
                        destructive = true,
                        onClick = {
                            scope.launch {
                                val card = MediaCardItem(
                                    title = confirmSub.name,
                                    year = confirmSub.year,
                                    type = confirmSub.type,
                                    source = confirmSub.mediaSource,
                                    tmdbId = confirmSub.mediaId.toIntOrNull().takeIf { confirmSub.mediaSource == "themoviedb" },
                                    doubanId = confirmSub.mediaId.takeIf { confirmSub.mediaSource == "douban" },
                                    mediaId = confirmSub.mediaId,
                                    season = confirmSub.season,
                                )
                                val (ok, msg) = repository.unsubscribeMediaWithMessage(card, confirmSub.season)
                                Toast.makeText(
                                    context,
                                    msg.ifBlank { if (ok) "已取消订阅" else "取消订阅失败" },
                                    Toast.LENGTH_SHORT,
                                ).show()
                                subscribeRefreshNonce++
                            }
                        },
                    ),
                ),
            )
        }

        // 全屏 MPV 4K 遥控器播放器 & 全屏音乐 LRC 歌词界面
        versionDialog?.let { (target, choices) ->
            TvActionSheetDialog(
                title = "选择版本",
                subtitle = target.title,
                onDismiss = { versionDialog = null },
                actions = choices.mapIndexed { index, variant ->
                    val name = variant.source.playbackVersionName().ifBlank { "版本 " + (index + 1) }
                    val hint = when {
                        variant.source.isBlurayFolder -> "蓝光原盘目录"
                        else -> variant.video?.summary().orEmpty()
                    }
                    TvSheetAction(
                        label = (if (index == 0 && !variant.source.manualPlaybackOnly) "推荐 · " else "") + listOf(name, hint).filter { it.isNotBlank() }.joinToString(" · "),
                        onClick = { playTarget(target.withVariant(variant)) },
                    )
                },
            )
        }

        val playerReq = activePlayerRequest
        val loadingPlayback = openingPlayback
        if (playerReq == null && loadingPlayback != null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black),
                contentAlignment = Alignment.Center,
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                    modifier = Modifier.padding(horizontal = 48.dp),
                ) {
                    CircularProgressIndicator(
                        color = Color.White,
                        strokeWidth = 3.dp,
                        modifier = Modifier.size(44.dp),
                    )
                    Text(
                        text = loadingPlayback.first.ifBlank { "正在准备播放" },
                        color = Color.White,
                        fontSize = 22.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "正在解析片源并缓冲，按返回键可取消",
                        color = Color.White.copy(alpha = 0.65f),
                        fontSize = 14.sp,
                    )
                }
            }
        }
        // 音频播放器实例独立于全屏显隐生命周期：按返回收起至迷你胶囊时继续在客厅后台播放。
        val activeAudioPlayer = if (playerReq != null && playerReq.isAudio) {
            rememberTvAudioPlayer(
                request = playerReq,
                repository = repository,
                onStopped = {
                    audioPlayerMinimized = false
                    activePlayerRequest = null
                },
                onEnded = {
                    val nextIdx = nextTvAudioTrackIndex(
                        queueSize = playerReq.queue.size,
                        currentIndex = playerReq.queueIndex,
                        repeatMode = audioRepeatMode,
                        shuffleEnabled = audioShuffleEnabled,
                    )
                    if (nextIdx != null) {
                        val nextItem = playerReq.queue.getOrNull(nextIdx)
                        if (nextItem != null) {
                            playTarget(
                                nextItem.copy(queue = playerReq.queue, queueIndex = nextIdx),
                                preserveMinimized = true,
                            )
                        }
                    }
                },
            )
        } else {
            null
        }
        if (playerReq != null && !audioPlayerMinimized) {
            NativeMediaPlayerOverlay(
                sharedPlayer = activeAudioPlayer,
                request = playerReq,
                instanceUrl = auth.serverUrl,
                repository = repository,
                audioShuffleEnabled = audioShuffleEnabled,
                audioRepeatMode = audioRepeatMode,
                onUpdateAudioShuffle = { audioShuffleEnabled = it },
                onUpdateAudioRepeatMode = { audioRepeatMode = it },
                onAudioSkipPrevious = if (playerReq.isAudio && playerReq.queue.size > 1) {
                    {
                        val prevIdx = (playerReq.queueIndex - 1 + playerReq.queue.size) % playerReq.queue.size
                        playerReq.queue.getOrNull(prevIdx)?.let {
                            playTarget(it.copy(queue = playerReq.queue, queueIndex = prevIdx))
                        }
                    }
                } else null,
                onAudioSkipNext = if (playerReq.isAudio && playerReq.queue.size > 1) {
                    {
                        val nextIdx = nextTvAudioTrackIndex(
                            queueSize = playerReq.queue.size,
                            currentIndex = playerReq.queueIndex,
                            repeatMode = Player.REPEAT_MODE_ALL,
                            shuffleEnabled = audioShuffleEnabled,
                        ) ?: ((playerReq.queueIndex + 1) % playerReq.queue.size)
                        playerReq.queue.getOrNull(nextIdx)?.let {
                            playTarget(it.copy(queue = playerReq.queue, queueIndex = nextIdx))
                        }
                    }
                } else null,
                onMinimizeToMiniBar = if (playerReq.isAudio) {
                    { audioPlayerMinimized = true }
                } else null,
                onClose = {
                    pendingPlayback?.cancel()
                    audioPlayerMinimized = false
                    activePlayerRequest = null
                    playbackRefreshNonce++
                },
                onSwitchRequest = { next ->
                    // 盘内菜单和点播标题已经由 VFS 完整打开，不再用主片清单覆盖。
                    if (next.blurayMenuSessionId.isNotBlank() && next.url.isNotBlank()) {
                        pendingPlayback?.cancel()
                        activePlayerRequest = next
                    } else playTarget(next)
                },
                onMetadataEnriched = { activePlayerRequest = it },
            )
        }
    }
}

/** 电视端多层浮层焦点隔离：容器自身永不夺焦，非激活层完全禁止方向键与自动搜索进入子元素。 */
@OptIn(ExperimentalComposeUiApi::class)
private fun Modifier.tvFocusLayer(active: Boolean): Modifier = this
    .focusProperties {
        canFocus = false
        enter = { if (active) FocusRequester.Default else FocusRequester.Cancel }
    }
    .focusTarget()
