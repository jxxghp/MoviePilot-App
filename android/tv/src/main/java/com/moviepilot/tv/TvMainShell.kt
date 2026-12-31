package com.moviepilot.tv

import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.designsystem.rememberForegroundRevision
import com.moviepilot.media.LocalForceTvPlayback
import com.moviepilot.media.MediaPlaybackRequest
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

/** Android TV 首页内存快照，避免 Tab 切换或详情返回时整页重拉与白屏转圈。 */
class TvHomeCacheSnapshot(
    val continueWatching: List<ContinueWatchingItem>,
    val latestItems: List<MediaCardItem>,
    val favoriteItems: List<MediaCardItem>,
    val subscriptions: List<SubscribeItemDto>,
    val heroMedia: MediaCardItem?,
)

/** Android TV 媒体库/合集分页快照。 */
class TvLibraryCacheSnapshot(
    val allLibraries: List<MediaServerLibraryDto>,
    val selectedServer: String,
    val selectedLib: MediaServerLibraryDto?,
    val items: List<MediaServerBrowseItemDto>,
    val totalCount: Int?,
    val sortIndex: Int,
    val playedIndex: Int,
    val offset: Int,
    val next: Int,
    val previous: List<Int>,
)

/** Android TV 音乐页内存快照。 */
class TvMusicCacheSnapshot(
    val mode: String,
    val libraryItems: List<MediaServerBrowseItemDto>,
    val discoverAlbums: List<MusicAlbumDto>,
)

/** 绑定当前 TV 登录会话的 Tab 级内存缓存；登出或切换实例/令牌后自动重建并清空。 */
class TvSessionTabCache {
    var home: TvHomeCacheSnapshot? = null
    var library: TvLibraryCacheSnapshot? = null
    var collections: TvLibraryCacheSnapshot? = null
    var subscriptions: List<SubscribeItemDto>? = null
    var subscribeFilter: String = "全部"
    var subscribeLoadedNonce: Int = -1
    val calendarByWeek: MutableMap<Int, List<CalendarEntryDto>> = mutableMapOf()
    var music: TvMusicCacheSnapshot? = null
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

    var selectedTab by remember {
        mutableStateOf(
            when (initialTabName?.lowercase()) {
                "library" -> TvNavTab.Library
                "subscribe" -> TvNavTab.Subscribe
                "calendar" -> TvNavTab.Calendar
                "collections" -> TvNavTab.Collections
                "music" -> TvNavTab.Music
                "search" -> TvNavTab.Search
                else -> TvNavTab.Home
            },
        )
    }
    val backStack = remember {
        mutableStateListOf<TvRoute>().apply {
            if (initialOpenProfile) add(TvRoute.ProfileSettings)
        }
    }
    var backdropUrl by remember { mutableStateOf<String?>(null) }
    var activePlayerRequest by remember { mutableStateOf<MediaPlaybackRequest?>(null) }
    var initialSearchDomain by remember { mutableStateOf("媒体库") }
    var pendingSubSheet by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var showConnectModal by remember { mutableStateOf(forceConnectOverlay) }
    var subscribeRefreshNonce by remember { mutableIntStateOf(0) }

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

    BackHandler(enabled = activePlayerRequest != null || backStack.isNotEmpty() || showConnectModal) {
        when {
            activePlayerRequest != null -> activePlayerRequest = null
            showConnectModal && session is SessionState.Authenticated -> showConnectModal = false
            backStack.isNotEmpty() -> backStack.removeAt(backStack.lastIndex)
        }
    }

    var pendingPlayback by remember { mutableStateOf<Job?>(null) }
    var versionDialog by remember(session) { mutableStateOf<Pair<MediaPlaybackRequest, List<PlaybackVariant>>?>(null) }

    /** 首播与切换都必须先解析地址，忽略退出、换账号和连续点选前的旧请求。 */
    fun playTarget(target: MediaPlaybackRequest) {
        val auth = session as? SessionState.Authenticated ?: return
        val previous = activePlayerRequest
        pendingPlayback?.cancel()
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
                    ?.takeIf { isActive && repository.session.value === auth }?.resolveRemoteDisc()
            }.getOrNull()
            if (!isActive || repository.session.value !== auth || previous?.url != activePlayerRequest?.url) {
                resolved?.blurayMainPlayback?.close()
                return@launch
            }
            if (resolved == null) {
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
                    return@launch
                }
                if (siblings != null) {
                    activePlayerRequest = resolved.copy(
                        queue = siblings.second.map { it.tvQueueItem(resolved.server) }, queueIndex = siblings.third,
                    )
                    return@launch
                }
            }
            activePlayerRequest = resolved
        }
    }

    /** 从详情页传入整季及选中序号，避免提前创建未播放集的会话。 */
    fun launchServerPlayback(
        itemId: String, server: String, title: String, poster: String?,
        episodeQueue: List<MediaServerBrowseItemDto> = emptyList(), queueIndex: Int = 0,
    ) {
        val queue = episodeQueue.map { it.tvQueueItem(server) }
        val auth = session as? SessionState.Authenticated ?: return
        val target = MediaPlaybackRequest(
            url = "", title = title, artworkUrl = poster, itemId = itemId, server = server,
            lazySpec = QueueTrackSpec.MediaServerItem(itemId, server), queue = queue, queueIndex = queueIndex,
        )
        pendingPlayback?.cancel()
        pendingPlayback = scope.launch {
            val sources = kotlinx.coroutines.withTimeoutOrNull(2500) {
                runCatching { repository.fetchMediaServerItemDetail(itemId, server, enrichMetadata = false)?.mediaSources }.getOrNull()
            }.orEmpty()
            val variants = playbackVariants(context, sources).filter { it.source.id.isNotBlank() }
            if (!isActive || repository.session.value !== auth) return@launch
            if (variants.size > 1 || variants.singleOrNull()?.source?.manualPlaybackOnly == true) {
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
    val tabCache = remember(authSessionKey) { TvSessionTabCache() }
    var hasMediaServer by remember(authSessionKey) { mutableStateOf(false) }
    val foreground = rememberForegroundRevision()
    LaunchedEffect(authSessionKey, foreground) {
        val clients = repository.fetchMediaServerClients()
        val currentKey = (repository.session.value as? SessionState.Authenticated)?.let { "${it.serverUrl}|${it.token}" }
        if (!isActive || currentKey != authSessionKey) return@LaunchedEffect
        hasMediaServer = clients.any { it.name.isNotBlank() }
        if (!hasMediaServer && selectedTab == TvNavTab.Library) selectedTab = TvNavTab.Home
    }

    val currentOverlay = backStack.lastOrNull()
    val useSharpHero = (currentOverlay is TvRoute.MediaDetail) || (currentOverlay == null && selectedTab == TvNavTab.Home)

    Box(modifier = Modifier.fillMaxSize()) {
        // 全局 100% 全出血动态海报氛围背景（首页/详情使用零模糊高清剧照 + 平滑羽化，浏览页使用柔和暗夜光晕）
        TvCinematicBackdrop(imageUrl = backdropUrl, sharpHero = useSharpHero)

        // 保持主 Tab 导航与内容存活于组合树中；打开详情或设置浮层时隐藏并禁用底层焦点，返回后零转圈、秒恢复
        val hasOverlay = currentOverlay != null
        Column(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = if (hasOverlay) 0f else 1f }
                .focusProperties { canFocus = !hasOverlay },
        ) {
            TvTopNavigationBar(
                selectedTab = selectedTab,
                hasMediaServer = hasMediaServer,
                userName = auth.identity.name,
                onSelectTab = { selectedTab = it },
                onOpenSearch = { initialSearchDomain = "媒体库"; selectedTab = TvNavTab.Search },
                onOpenProfile = { backStack.add(TvRoute.ProfileSettings) },
            )

            Box(modifier = Modifier.weight(1f)) {
                when (selectedTab) {
                    TvNavTab.Home -> TvHomeScreen(
                        repository = repository,
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropUrl = it },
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
                        onQuickPlayServerItem = ::launchServerPlayback,
                        onOpenSubscriptionAction = { sub -> pendingSubSheet = sub },
                    )
                    TvNavTab.Library, TvNavTab.Collections -> TvLibraryScreen(
                        collections = selectedTab == TvNavTab.Collections,
                        repository = repository,
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropUrl = it },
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
                    TvNavTab.Subscribe -> TvSubscribeScreen(
                        repository = repository,
                        cache = tabCache,
                        refreshNonce = subscribeRefreshNonce,
                        onDiscover = { initialSearchDomain = "影视"; selectedTab = TvNavTab.Search },
                        onBackdropChanged = { if (!hasOverlay) backdropUrl = it },
                        onSelectSubscription = { sub -> pendingSubSheet = sub },
                    )
                    TvNavTab.Calendar -> TvCalendarScreen(
                        repository = repository,
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropUrl = it },
                        onOpenMedia = { card ->
                            backStack.add(TvRoute.MediaDetail(fallbackMedia = card))
                        },
                    )
                    TvNavTab.Music -> TvMusicScreen(
                        repository = repository,
                        cache = tabCache,
                        onBackdropChanged = { if (!hasOverlay) backdropUrl = it },
                        onPlayAudioTrack = ::playTarget,
                    )
                    TvNavTab.Search -> TvSearchScreen(
                        repository = repository,
                        initialQuery = initialSearchQuery.orEmpty(),
                        initialDomain = initialSearchDomain,
                        onBackdropChanged = { if (!hasOverlay) backdropUrl = it },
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

        if (currentOverlay != null) {
            when (currentOverlay) {
                is TvRoute.MediaDetail -> TvMediaDetailScreen(
                    repository = repository,
                    itemId = currentOverlay.itemId,
                    server = currentOverlay.server,
                    fallbackMedia = currentOverlay.fallbackMedia,
                    onBackdropChanged = { backdropUrl = it },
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
                    onPlayServerItem = { id, srv, title, poster, queue, queueIndex -> launchServerPlayback(id, srv, title, poster, queue, queueIndex) },
                )
                TvRoute.ProfileSettings -> TvProfileSettingsScreen(
                    auth = auth,
                    onBack = { if (backStack.isNotEmpty()) backStack.removeAt(backStack.lastIndex) },
                    onSwitchAccount = { showConnectModal = true },
                    onSignOut = {
                        backStack.clear()
                        repository.logout()
                    },
                )
            }
        }

        // 遥控器订阅操作弹窗（查看详情 / 取消订阅）
        val subModal = pendingSubSheet
        if (subModal != null) {
            val detailSubtitle = listOfNotNull(
                subModal.type.takeIf { it.isNotBlank() },
                subModal.season?.let { "第 $it 季" },
                subModal.year.takeIf { it.isNotBlank() },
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
                        label = "取消订阅",
                        icon = Icons.Rounded.DeleteOutline,
                        destructive = true,
                        onClick = {
                            scope.launch {
                                val card = MediaCardItem(
                                    title = subModal.name,
                                    year = subModal.year,
                                    type = subModal.type,
                                    source = subModal.mediaSource,
                                    tmdbId = subModal.mediaId.toIntOrNull().takeIf { subModal.mediaSource == "themoviedb" },
                                    doubanId = subModal.mediaId.takeIf { subModal.mediaSource == "douban" },
                                    mediaId = subModal.mediaId,
                                    season = subModal.season,
                                )
                                repository.unsubscribeMediaWithMessage(card, subModal.season)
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
                    val hint = variant.video?.summary().orEmpty()
                    TvSheetAction(
                        label = (if (index == 0 && !variant.source.manualPlaybackOnly) "推荐 · " else "") + listOf(name, hint).filter { it.isNotBlank() }.joinToString(" · "),
                        onClick = { playTarget(target.withVariant(variant)) },
                    )
                },
            )
        }

        val playerReq = activePlayerRequest
        if (playerReq != null) {
            val audio = if (playerReq.isAudio) rememberTvAudioPlayer(playerReq, repository, onStopped = { activePlayerRequest = null }) {
                val index = playerReq.queueIndex + 1
                playerReq.queue.getOrNull(index)?.let { playTarget(it.copy(queue = playerReq.queue, queueIndex = index)) }
            } else null
            NativeMediaPlayerOverlay(
                sharedPlayer = audio,
                request = playerReq,
                instanceUrl = auth.serverUrl,
                repository = repository,
                onClose = { pendingPlayback?.cancel(); activePlayerRequest = null },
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
