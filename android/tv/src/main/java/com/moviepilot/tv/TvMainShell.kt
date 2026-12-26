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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.moviepilot.designsystem.MoviePilotTheme
import com.moviepilot.designsystem.NativeAppearanceStore
import com.moviepilot.media.LocalForceTvPlayback
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.NativeMediaPlayerOverlay
import com.moviepilot.media.QueueTrackSpec
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.launch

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
            repository.hydrateAuthenticatedSession()
        } else if (session is SessionState.Authenticated) {
            repository.hydrateAuthenticatedSession()
        }
    }

    BackHandler(enabled = activePlayerRequest != null || backStack.isNotEmpty() || showConnectModal) {
        when {
            activePlayerRequest != null -> activePlayerRequest = null
            showConnectModal && session is SessionState.Authenticated -> showConnectModal = false
            backStack.isNotEmpty() -> backStack.removeAt(backStack.lastIndex)
        }
    }

    /** 获取服务端播放清单并启动 TV 播放器，携带剧集队列供连续播放使用。 */
    fun launchServerPlayback(
        itemId: String,
        server: String,
        title: String,
        poster: String?,
        episodeQueue: List<MediaServerBrowseItemDto> = emptyList(),
        queueIndex: Int = 0,
    ) {
        val auth = session as? SessionState.Authenticated ?: return
        scope.launch {
            val manifest = runCatching {
                repository.fetchVideoStreamInfo(itemId = itemId, server = server)
            }.getOrNull()
            if (manifest == null || manifest.contentUrl.isBlank()) {
                Toast.makeText(context, "未获取到播放地址，请检查连接后重试", Toast.LENGTH_LONG).show()
                return@launch
            }
            activePlayerRequest = MediaPlaybackRequest(
                url = manifest.contentUrl,
                title = manifest.title.ifBlank { title },
                subtitle = manifest.seriesName.orEmpty(),
                artworkUrl = poster,
                isAudio = false,
                headers = manifest.headers,
                sameOriginHeaders = manifest.sameOriginHeaders,
                streamHeaders = manifest.streamHeaders,
                proxyFallbackUrl = manifest.proxyFallbackUrl,
                activeRouteKind = manifest.activeRouteKind,
                fallbackRoutes = manifest.fallbackRoutes,
                originUrl = manifest.originUrl.ifBlank { auth.serverUrl },
                allowSelfSignedTls = true,
                itemId = manifest.itemId.ifBlank { itemId },
                server = manifest.server.ifBlank { server },
                serverType = manifest.serverType,
                mediaSourceId = manifest.mediaSourceId.orEmpty(),
                playSessionId = manifest.playSessionId,
                progressSyncMode = manifest.progressSyncMode,
                resumePositionMs = manifest.resumePositionMs,
                subtitles = manifest.subtitles.mapIndexed { idx, sub ->
                    SubtitleTrackItem(
                        id = sub.subtitleId.ifBlank { idx.toString() },
                        title = sub.title.ifBlank { sub.language.ifBlank { "字幕 ${idx + 1}" } },
                        language = sub.language,
                        url = sub.url,
                    )
                },
                chapters = manifest.chapters,
                queue = episodeQueue.map { episode ->
                    val episodeServer = episode.server.ifBlank { server }
                    MediaPlaybackRequest(
                        url = "",
                        title = episode.title,
                        subtitle = episode.subtitle,
                        artworkUrl = episode.thumb ?: episode.poster ?: episode.backdrop,
                        itemId = episode.itemId,
                        server = episodeServer,
                        resumePositionMs = episode.resumePositionMs,
                        lazySpec = QueueTrackSpec.MediaServerItem(itemId = episode.itemId, server = episodeServer),
                    )
                },
                queueIndex = queueIndex,
            )
        }
    }

    fun launchMusicPlayback(title: String, artist: String, album: String, artworkUrl: String?, serverItemId: String?, server: String) {
        val auth = session as? SessionState.Authenticated ?: return
        scope.launch {
            val fromServer = if (!serverItemId.isNullOrBlank()) {
                runCatching { repository.fetchVideoStreamInfo(itemId = serverItemId, server = server) }.getOrNull()
            } else null
            val manifest = fromServer
                ?: runCatching { repository.fetchMusicStreamInfo(title = title, artist = artist, album = album) }.getOrNull()
                ?: return@launch
            activePlayerRequest = MediaPlaybackRequest(
                url = manifest.contentUrl,
                title = manifest.title.ifBlank { title },
                subtitle = artist,
                albumTitle = album,
                artworkUrl = artworkUrl,
                isAudio = true,
                headers = manifest.headers,
                sameOriginHeaders = manifest.sameOriginHeaders,
                streamHeaders = manifest.streamHeaders,
                proxyFallbackUrl = manifest.proxyFallbackUrl,
                activeRouteKind = manifest.activeRouteKind,
                fallbackRoutes = manifest.fallbackRoutes,
                originUrl = manifest.originUrl.ifBlank { auth.serverUrl },
                allowSelfSignedTls = true,
                itemId = manifest.itemId.ifBlank { serverItemId.orEmpty() },
                server = manifest.server.ifBlank { server },
                serverType = manifest.serverType,
                mediaSourceId = manifest.mediaSourceId.orEmpty(),
                playSessionId = manifest.playSessionId,
                progressSyncMode = manifest.progressSyncMode,
                resumePositionMs = manifest.resumePositionMs,
            )
        }
    }

    val auth = session as? SessionState.Authenticated
    if (auth == null || showConnectModal) {
        TvConnectScreen(
            repository = repository,
            onConnected = {
                showConnectModal = false
                scope.launch { repository.hydrateAuthenticatedSession() }
            },
        )
        return
    }

    val currentOverlay = backStack.lastOrNull()
    val useSharpHero = (currentOverlay is TvRoute.MediaDetail) || (currentOverlay == null && selectedTab == TvNavTab.Home)

    Box(modifier = Modifier.fillMaxSize()) {
        // 全局 100% 全出血动态海报氛围背景（首页/详情使用零模糊高清剧照 + 平滑羽化，浏览页使用柔和暗夜光晕）
        TvCinematicBackdrop(imageUrl = backdropUrl, sharpHero = useSharpHero)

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
        } else {
            Column(modifier = Modifier.fillMaxSize()) {
                TvTopNavigationBar(
                    selectedTab = selectedTab,
                    userName = auth.identity.name,
                    onSelectTab = { selectedTab = it },
                    onOpenSearch = { selectedTab = TvNavTab.Search },
                    onOpenProfile = { backStack.add(TvRoute.ProfileSettings) },
                )

                Box(modifier = Modifier.weight(1f)) {
                    when (selectedTab) {
                        TvNavTab.Home -> TvHomeScreen(
                            repository = repository,
                            onBackdropChanged = { backdropUrl = it },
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
                        TvNavTab.Library -> TvLibraryScreen(
                            repository = repository,
                            onBackdropChanged = { backdropUrl = it },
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
                            refreshNonce = subscribeRefreshNonce,
                            onBackdropChanged = { backdropUrl = it },
                            onSelectSubscription = { sub -> pendingSubSheet = sub },
                        )
                        TvNavTab.Calendar -> TvCalendarScreen(
                            repository = repository,
                            onBackdropChanged = { backdropUrl = it },
                            onOpenMedia = { card ->
                                backStack.add(TvRoute.MediaDetail(fallbackMedia = card))
                            },
                        )
                        TvNavTab.Music -> TvMusicScreen(
                            repository = repository,
                            onBackdropChanged = { backdropUrl = it },
                            onPlayAudioTrack = ::launchMusicPlayback,
                        )
                        TvNavTab.Search -> TvSearchScreen(
                            repository = repository,
                            initialQuery = initialSearchQuery.orEmpty(),
                            onBackdropChanged = { backdropUrl = it },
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
        val playerReq = activePlayerRequest
        if (playerReq != null) {
            NativeMediaPlayerOverlay(
                request = playerReq,
                instanceUrl = auth.serverUrl,
                repository = repository,
                onClose = { activePlayerRequest = null },
                onSwitchRequest = { activePlayerRequest = it },
                onMetadataEnriched = { activePlayerRequest = it },
            )
        }
    }
}
