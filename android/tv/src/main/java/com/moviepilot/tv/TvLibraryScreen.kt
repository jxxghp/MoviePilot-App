package com.moviepilot.tv

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.ViewCarousel
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.ContinueWatchingItem
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.text.NumberFormat

/** 片库二级页面路由：分库全屏浏览墙、全部收藏或系列合集。 */
sealed interface TvLibrarySubRoute {
    data class Browser(val initialLibrary: MediaServerLibraryDto? = null) : TvLibrarySubRoute
    data object Favorites : TvLibrarySubRoute
    data object Collections : TvLibrarySubRoute
}

/** 分库最新入库货架模型。 */
data class TvLibraryLatestShelf(
    val library: MediaServerLibraryDto,
    val items: List<MediaServerBrowseItemDto>,
    val isMusic: Boolean,
)

/**
 * Android TV 独立片库中枢（遥控器优先的客厅双层架构）：
 * - Layer 1（片库首页）：内联服务器切换 + 动态高清 Hero + 继续观看 → 我的收藏（16:9 紧凑横卡）→ 我的媒体库（暗色大图标/封面）→ 系列合集 → 最新 · 各分库；
 * - Layer 2（二级浏览页）：分库全屏 6 列/5 列海报墙、全部收藏与系列合集，按返回键无缝回到片库首页。
 */
@Composable
fun TvLibraryScreen(
    repository: MoviePilotRepository,
    authSessionKey: String,
    playbackRefreshNonce: Int,
    pendingSubRoute: TvLibrarySubRoute?,
    onConsumePendingSubRoute: () -> Unit,
    onSubViewChanged: (Boolean) -> Unit,
    cache: TvSessionTabCache? = null,
    onBackdropChanged: (String?) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    onQuickPlayServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
    restoreFocusNonce: Int = 0,
) {
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences("mp_tv_library_prefs", Context.MODE_PRIVATE) }
    val prefKey = remember(authSessionKey) { "active_server_${authSessionKey.hashCode()}" }

    val cached = remember(cache) { cache?.libraryHub }
    var loading by remember(cache) { mutableStateOf(cached == null) }
    var servers by remember(cache) { mutableStateOf(cached?.servers.orEmpty()) }
    var activeServer by remember(cache) { mutableStateOf(cached?.activeServer ?: prefs.getString(prefKey, "").orEmpty()) }
    var allLibraries by remember(cache) { mutableStateOf(cached?.allLibraries.orEmpty()) }
    var allContinueWatching by remember(cache) { mutableStateOf(cached?.continueWatching.orEmpty()) }
    var allFavorites by remember(cache) { mutableStateOf(cached?.favorites.orEmpty()) }
    var allFallbackLatest by remember(cache) { mutableStateOf(cached?.fallbackLatest.orEmpty()) }
    var collectionsByServer by remember(cache) { mutableStateOf(cached?.collectionsByServer.orEmpty()) }
    var shelvesByServer by remember(cache) { mutableStateOf(cached?.shelvesByServer.orEmpty()) }
    var activeSubRoute by remember { mutableStateOf<TvLibrarySubRoute?>(null) }

    // 提升至二级分支上方，返回片库首页时精准保留纵向滚动位置与上次聚焦条目。
    val hubListState = rememberLazyListState()
    val hubFocusAnchor = remember { FocusRequester() }
    val hubItemFocusMap = remember { mutableMapOf<String, FocusRequester>() }
    var lastFocusedHubKey by remember { mutableStateOf<String?>(null) }
    var wasInSubRoute by remember { mutableStateOf(false) }

    val heroState = remember(cache) { mutableStateOf<TvLibraryHeroItem?>(cached?.heroItem) }

    fun displayServerName(server: String): String =
        if (server == "MoviePilot Local") "本地" else server

    LaunchedEffect(activeSubRoute) {
        onSubViewChanged(activeSubRoute != null)
        if (activeSubRoute != null) {
            wasInSubRoute = true
        } else if (wasInSubRoute) {
            wasInSubRoute = false
            androidx.compose.runtime.withFrameNanos { }
            val restored = lastFocusedHubKey?.let { key ->
                runCatching { hubItemFocusMap[key]?.requestFocus(); true }.getOrDefault(false)
            } ?: false
            if (!restored) {
                runCatching { hubFocusAnchor.requestFocus() }
            }
        }
    }

    LaunchedEffect(restoreFocusNonce) {
        if (restoreFocusNonce > 0 && activeSubRoute == null) {
            androidx.compose.runtime.withFrameNanos { }
            val restored = lastFocusedHubKey?.let { key ->
                runCatching { hubItemFocusMap[key]?.requestFocus(); true }.getOrDefault(false)
            } ?: false
            if (!restored) {
                runCatching { hubFocusAnchor.requestFocus() }
            }
        }
    }

    LaunchedEffect(pendingSubRoute) {
        if (pendingSubRoute != null) {
            activeSubRoute = pendingSubRoute
            onConsumePendingSubRoute()
        }
    }

    BackHandler(enabled = activeSubRoute != null) {
        activeSubRoute = null
    }

    suspend fun loadServerShelves(targetServer: String, libsForServer: List<MediaServerLibraryDto>) {
        if (targetServer.isBlank()) return
        val isLocal = targetServer == "MoviePilot Local"
        val (boxSets, shelves) = coroutineScope {
            val boxDef = async {
                if (isLocal) emptyList()
                else runCatching {
                    repository.fetchMediaServerBrowse(
                        server = targetServer,
                        itemType = "BoxSet",
                        sortBy = "date_created",
                        sortOrder = "desc",
                        startIndex = 0,
                        limit = 24,
                    ).items
                }.getOrDefault(emptyList())
            }
            val shelfDefs = libsForServer.take(4).map { lib ->
                async {
                    val isMusic = isTvMusicLibrary(lib)
                    val items = runCatching {
                        repository.fetchMediaServerBrowse(
                            server = targetServer,
                            libraryId = lib.id,
                            itemType = if (isMusic) "MusicAlbum" else null,
                            sortBy = "date_created",
                            sortOrder = "desc",
                            startIndex = 0,
                            limit = 12,
                        ).items
                    }.getOrDefault(emptyList())
                    if (items.isEmpty()) null else TvLibraryLatestShelf(lib, items, isMusic)
                }
            }
            boxDef.await() to shelfDefs.awaitAll().filterNotNull()
        }
        collectionsByServer = collectionsByServer + (targetServer to boxSets)
        shelvesByServer = shelvesByServer + (targetServer to shelves)
        cache?.libraryHub = TvLibraryHubCacheSnapshot(
            servers = servers,
            activeServer = activeServer,
            allLibraries = allLibraries,
            continueWatching = allContinueWatching,
            favorites = allFavorites,
            fallbackLatest = allFallbackLatest,
            collectionsByServer = collectionsByServer,
            shelvesByServer = shelvesByServer,
            heroItem = heroState.value,
        )
    }

    LaunchedEffect(repository, cache) {
        val existing = cache?.libraryHub
        if (existing != null && existing.servers.isNotEmpty()) {
            val bg = existing.heroItem?.backdropUrl?.takeIf { it.isNotBlank() }
                ?: existing.continueWatching.firstOrNull()?.image
            onBackdropChanged(bg)
            loading = false
            return@LaunchedEffect
        }
        loading = true
        val (clients, libs, cw, favs, latest) = coroutineScope {
            val cliDef = async { runCatching { repository.fetchMediaServerClients() }.getOrDefault(emptyList()) }
            val libDef = async { runCatching { repository.fetchMediaServerLibraries() }.getOrDefault(emptyList()) }
            val cwDef = async { runCatching { repository.fetchContinueWatching() }.getOrDefault(emptyList()) }
            val favDef = async { fetchAllTvServerFavorites(repository) }
            val latDef = async { runCatching { repository.fetchMediaServerLatest() }.getOrDefault(emptyList()) }
            TvLibraryBootstrapBundle(
                clients = cliDef.await(),
                libs = libDef.await(),
                cw = cwDef.await(),
                favs = favDef.await(),
                latest = latDef.await(),
            )
        }
        if (!isActive) return@LaunchedEffect
        val serverOrder = buildList {
            libs.map { it.server }.filter { it.isNotBlank() }.forEach { if (it !in this) add(it) }
            clients.map { it.name }.filter { it.isNotBlank() }.forEach { if (it !in this) add(it) }
            cw.map { it.server }.filter { it.isNotBlank() }.forEach { if (it !in this) add(it) }
        }
        val saved = prefs.getString(prefKey, "").orEmpty()
        val resolvedServer = serverOrder.firstOrNull { it == saved } ?: serverOrder.firstOrNull().orEmpty()
        servers = serverOrder
        activeServer = resolvedServer
        allLibraries = libs
        allContinueWatching = cw.filterNot {
            MoviePilotRepository.isMusicContinueWatchingItem(type = it.type, serverType = it.serverType)
        }
        allFavorites = favs
        allFallbackLatest = latest
        loading = false
        loadServerShelves(resolvedServer, libs.filter { it.server == resolvedServer })
    }

    // 切换服务器时按需加载该服务器的合集与分库最新货架
    LaunchedEffect(activeServer, allLibraries) {
        if (activeServer.isNotBlank() && !shelvesByServer.containsKey(activeServer)) {
            loadServerShelves(activeServer, allLibraries.filter { it.server == activeServer })
        }
    }

    // 播放器退出后局部刷新继续观看
    LaunchedEffect(playbackRefreshNonce) {
        if (playbackRefreshNonce > 0) {
            val fresh = runCatching { repository.fetchContinueWatching() }.getOrNull() ?: return@LaunchedEffect
            allContinueWatching = fresh.filterNot {
                MoviePilotRepository.isMusicContinueWatchingItem(type = it.type, serverType = it.serverType)
            }
            cache?.libraryHub = cache?.libraryHub?.copy(continueWatching = allContinueWatching)
        }
    }

    // 收藏变化后局部刷新收藏货架
    LaunchedEffect(repository) {
        repository.favoriteChanges.collect {
            val fresh = fetchAllTvServerFavorites(repository)
            allFavorites = fresh
            cache?.libraryHub = cache?.libraryHub?.copy(favorites = allFavorites)
        }
    }

    val scopedLibraries = remember(allLibraries, activeServer) {
        allLibraries.filter { activeServer.isBlank() || it.server == activeServer }
    }
    val scopedContinue = remember(allContinueWatching, activeServer) {
        allContinueWatching.filter { activeServer.isBlank() || it.server == activeServer }
    }
    val scopedFavorites = remember(allFavorites, activeServer) {
        allFavorites.filter { activeServer.isBlank() || it.serverName.orEmpty() == activeServer }
    }
    val scopedFallbackLatest = remember(allFallbackLatest, activeServer) {
        allFallbackLatest.filter { activeServer.isBlank() || it.serverName.orEmpty() == activeServer }
    }
    val scopedCollections = collectionsByServer[activeServer].orEmpty()
    val scopedShelves = shelvesByServer[activeServer].orEmpty()

    val defaultHero = remember(scopedContinue, scopedShelves, scopedFallbackLatest, scopedFavorites) {
        scopedContinue.firstOrNull()?.toTvHero()
            ?: scopedShelves.firstOrNull { !it.isMusic }?.items?.firstOrNull()?.toTvHero()
            ?: scopedFallbackLatest.firstOrNull()?.toTvHero()
            ?: scopedFavorites.firstOrNull()?.toTvHero()
    }
    LaunchedEffect(defaultHero, activeServer, activeSubRoute) {
        if (activeSubRoute == null) {
            val target = heroState.value?.takeIf { it.server == activeServer || activeServer.isBlank() } ?: defaultHero
            heroState.value = target
            if (target != null) {
                onBackdropChanged(target.backdropUrl?.takeIf { it.isNotBlank() } ?: target.posterUrl)
            }
        }
    }

    when (val sub = activeSubRoute) {
        is TvLibrarySubRoute.Browser -> {
            TvLibraryBrowserScreen(
                repository = repository,
                allLibraries = allLibraries,
                initialServer = sub.initialLibrary?.server?.takeIf { it.isNotBlank() } ?: activeServer,
                initialLibrary = sub.initialLibrary,
                restoreFocusNonce = restoreFocusNonce,
                onBack = { activeSubRoute = null },
                onBackdropChanged = onBackdropChanged,
                onOpenServerItem = onOpenServerItem,
            )
            return
        }
        TvLibrarySubRoute.Favorites -> {
            TvLibraryFavoritesScreen(
                favorites = scopedFavorites,
                serverLabel = displayServerName(activeServer),
                restoreFocusNonce = restoreFocusNonce,
                onBack = { activeSubRoute = null },
                onBackdropChanged = onBackdropChanged,
                onOpenServerItem = onOpenServerItem,
            )
            return
        }
        TvLibrarySubRoute.Collections -> {
            TvLibraryCollectionsScreen(
                collections = scopedCollections,
                serverLabel = displayServerName(activeServer),
                restoreFocusNonce = restoreFocusNonce,
                onBack = { activeSubRoute = null },
                onBackdropChanged = onBackdropChanged,
                onOpenServerItem = onOpenServerItem,
            )
            return
        }
        null -> Unit
    }

    if (loading) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = TvPalette.PrimaryFill)
        }
        return
    }

    var heroActionsFocused by remember { mutableStateOf(false) }
    LaunchedEffect(heroActionsFocused) {
        if (heroActionsFocused) {
            androidx.compose.runtime.withFrameNanos { }
            if (hubListState.firstVisibleItemIndex > 0 || hubListState.firstVisibleItemScrollOffset > 0) {
                hubListState.animateScrollToItem(0)
            }
        }
    }

    @OptIn(ExperimentalFoundationApi::class)
    val heroBringIntoViewSpec = rememberHeroAwareBringIntoViewSpec { heroActionsFocused }

    @OptIn(ExperimentalFoundationApi::class)
    CompositionLocalProvider(LocalBringIntoViewSpec provides heroBringIntoViewSpec) {
    LazyColumn(
        state = hubListState,
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 12.dp, bottom = 56.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp),
    ) {
        // 顶部服务器切换条 + Hero 焦点舞台（遥控器下按一步直达服务器切换与主播放按钮）
        item(key = "tv_library_hero") {
            val hero = heroState.value ?: defaultHero
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 52.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (servers.size > 1) {
                    TvSegmentedBar(
                        items = servers,
                        selected = activeServer,
                        labelOf = { displayServerName(it) },
                        onSelect = { srv ->
                            if (srv != activeServer) {
                                activeServer = srv
                                prefs.edit().putString(prefKey, srv).apply()
                                heroState.value = null
                            }
                        },
                    )
                } else if (activeServer.isNotBlank()) {
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(TvPalette.GlassCapsule)
                            .border(0.8.dp, TvPalette.Hairline, CircleShape)
                            .padding(horizontal = 13.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Box(modifier = Modifier.size(6.dp).clip(CircleShape).background(TvPalette.Success))
                        Text(
                            displayServerName(activeServer),
                            color = TvPalette.TextPrimary,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }

                if (hero != null) {
                    val hasLeadMeta = hero.percent in 1..99 || hero.rating > 0.0
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (hero.percent in 1..99) {
                            Box(modifier = Modifier.size(6.dp).clip(CircleShape).background(TvPalette.Success))
                            Text("已看 ${hero.percent}%", color = TvPalette.TextPrimary, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                        } else if (hero.rating > 0.0) {
                            Text("★ ${"%.1f".format(hero.rating)}", color = TvPalette.AccentGold, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                        if (hero.year.isNotBlank()) {
                            if (hasLeadMeta) Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                            Text(hero.year, color = TvPalette.TextSecondary, fontSize = 13.5.sp)
                        }
                        if (hero.type.isNotBlank()) {
                            if (hasLeadMeta || hero.year.isNotBlank()) Text("·", color = TvPalette.TextMuted, fontSize = 13.5.sp)
                            Text(hero.type, color = TvPalette.TextSecondary, fontSize = 13.5.sp)
                        }
                    }

                    Text(
                        text = hero.title,
                        color = Color.White,
                        fontSize = 40.sp,
                        lineHeight = 48.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 680.dp),
                    )

                    if (hero.subtitle.isNotBlank() && hero.subtitle != hero.year) {
                        Text(
                            text = hero.subtitle,
                            color = TvPalette.TextSecondary,
                            fontSize = 14.sp,
                            lineHeight = 20.sp,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = 580.dp),
                        )
                    }

                    Spacer(Modifier.height(2.dp))

                    Row(
                        modifier = Modifier.onFocusChanged { heroActionsFocused = it.hasFocus },
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        if (hero.canDirectPlay) {
                            TvGlassPillButton(
                                text = if (hero.isContinue) moviePilotText("继续播放") else moviePilotText("立即播放"),
                                icon = Icons.Rounded.PlayArrow,
                                primary = true,
                                modifier = Modifier.focusRequester(hubFocusAnchor),
                                onClick = {
                                    lastFocusedHubKey = null
                                    onQuickPlayServerItem(
                                        hero.itemId,
                                        hero.server,
                                        hero.title,
                                        hero.posterUrl ?: hero.backdropUrl,
                                    )
                                },
                            )
                            TvGlassPillButton(
                                text = moviePilotText("详情"),
                                icon = Icons.Rounded.Info,
                                onClick = { onOpenServerItem(hero.itemId, hero.server, hero.title, hero.posterUrl) },
                            )
                        } else {
                            TvGlassPillButton(
                                text = moviePilotText("查看详情"),
                                icon = Icons.Rounded.Info,
                                primary = true,
                                modifier = Modifier.focusRequester(hubFocusAnchor),
                                onClick = { onOpenServerItem(hero.itemId, hero.server, hero.title, hero.posterUrl) },
                            )
                        }
                        if (scopedLibraries.isNotEmpty()) {
                            TvGlassPillButton(
                                text = moviePilotText("浏览片库"),
                                icon = Icons.Rounded.GridView,
                                onClick = {
                                    lastFocusedHubKey = "btn_browse"
                                    activeSubRoute = TvLibrarySubRoute.Browser(scopedLibraries.first())
                                },
                                modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut("btn_browse") { FocusRequester() }),
                            )
                        }
                        if (scopedCollections.isNotEmpty()) {
                            TvGlassPillButton(
                                text = moviePilotText("合集"),
                                icon = Icons.Rounded.ViewCarousel,
                                onClick = {
                                    lastFocusedHubKey = "btn_collections"
                                    activeSubRoute = TvLibrarySubRoute.Collections
                                },
                                modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut("btn_collections") { FocusRequester() }),
                            )
                        }
                        if (scopedFavorites.isNotEmpty()) {
                            TvGlassPillButton(
                                text = moviePilotText("收藏"),
                                icon = Icons.Rounded.Favorite,
                                onClick = {
                                    lastFocusedHubKey = "btn_favorites"
                                    activeSubRoute = TvLibrarySubRoute.Favorites
                                },
                                modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut("btn_favorites") { FocusRequester() }),
                            )
                        }
                    }
                } else {
                    Text(
                        text = "当前媒体服务器暂无可展示内容",
                        color = TvPalette.TextSecondary,
                        fontSize = 16.sp,
                        modifier = Modifier.padding(top = 12.dp),
                    )
                }
            }
        }

        // 1. 继续观看（16:9 宽卡，支持遥控器点击直接续播）
        if (scopedContinue.isNotEmpty()) {
            item(key = "lib_continue") {
                TvShelfSection(title = "继续观看", trailing = "按播放进度同步") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(scopedContinue, key = { "cw_${it.server}_${it.id}" }) { cw ->
                            val focusKey = "cw_${cw.server}_${cw.id}"
                            TvLandscapeCard(
                                title = cw.title,
                                subtitle = cw.subtitle.ifBlank { displayServerName(cw.server) },
                                imageUrl = cw.image,
                                badge = if (cw.percent in 1..99) "看到 ${cw.percent}%" else "",
                                progressFraction = if (cw.percent > 0) cw.percent / 100f else null,
                                width = 236.dp,
                                modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut(focusKey) { FocusRequester() }),
                                onFocused = {
                                    lastFocusedHubKey = focusKey
                                    heroState.value = cw.toTvHero()
                                    onBackdropChanged(cw.image)
                                },
                                onClick = { onQuickPlayServerItem(cw.id, cw.server, formatContinueWatchingPlaybackTitle(cw), cw.image) },
                            )
                        }
                    }
                }
            }
        }

        // 2. 我的收藏（16:9 紧凑横卡 + 尾部「全部收藏」卡片）
        if (scopedFavorites.isNotEmpty()) {
            item(key = "lib_favorites") {
                TvShelfSection(title = "我的收藏", trailing = "${scopedFavorites.size} 项") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        items(scopedFavorites.take(16), key = { "fav_${it.serverName}_${it.serverItemId}_${it.title}" }) { item ->
                            val focusKey = "fav_${item.serverName}_${item.serverItemId}_${item.title}"
                            val sub = listOf(item.year, item.type).filter { it.isNotBlank() }.joinToString(" · ")
                            TvLandscapeCard(
                                title = item.title,
                                subtitle = sub,
                                imageUrl = item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath,
                                width = 204.dp,
                                modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut(focusKey) { FocusRequester() }),
                                onFocused = {
                                    lastFocusedHubKey = focusKey
                                    heroState.value = item.toTvHero()
                                    onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                                },
                                onClick = {
                                    val sid = item.serverItemId ?: item.mediaId.orEmpty()
                                    if (sid.isNotBlank()) {
                                        onOpenServerItem(sid, item.serverName.orEmpty(), item.title, item.posterPath)
                                    }
                                },
                            )
                        }
                        item(key = "lib_favorites_more") {
                            TvMoreActionCard(
                                title = "全部收藏",
                                subtitle = "按类型筛选",
                                icon = Icons.Rounded.Favorite,
                                width = 148.dp,
                                height = 115.dp,
                                onClick = { activeSubRoute = TvLibrarySubRoute.Favorites },
                            )
                        }
                    }
                }
            }
        }

        // 3. 我的媒体库（16:9 暗色渐变大图标/封面分库卡，含音乐分库）
        if (scopedLibraries.isNotEmpty()) {
            item(key = "lib_my_libraries") {
                TvShelfSection(title = "我的媒体库", trailing = displayServerName(activeServer)) {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        items(scopedLibraries, key = { "mylib_${it.server}_${it.id}_${it.name}" }) { lib ->
                            val focusKey = "mylib_${lib.server}_${lib.id}"
                            TvLibraryTileCard(
                                library = lib,
                                width = 214.dp,
                                modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut(focusKey) { FocusRequester() }),
                                onFocused = {
                                    lastFocusedHubKey = focusKey
                                    if (!lib.imageUrl.isNullOrBlank()) onBackdropChanged(lib.imageUrl)
                                },
                                onClick = {
                                    lastFocusedHubKey = focusKey
                                    activeSubRoute = TvLibrarySubRoute.Browser(lib)
                                },
                            )
                        }
                    }
                }
            }
        }

        // 4. 系列合集（收纳进片库，仅非空时展示）
        if (scopedCollections.isNotEmpty()) {
            item(key = "lib_collections") {
                TvShelfSection(title = "系列合集", trailing = "${scopedCollections.size} 个合集") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        items(scopedCollections.take(12), key = { "col_${it.server}_${it.itemId}" }) { col ->
                            val focusKey = "col_${col.server}_${col.itemId}"
                            val img = col.backdrop ?: col.thumb ?: col.poster ?: col.imageUrl
                            TvLandscapeCard(
                                title = col.title,
                                subtitle = col.subtitle.ifBlank { "系列合集" },
                                imageUrl = img,
                                width = 218.dp,
                                modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut(focusKey) { FocusRequester() }),
                                onFocused = {
                                    lastFocusedHubKey = focusKey
                                    onBackdropChanged(img)
                                },
                                onClick = { onOpenServerItem(col.itemId, col.server, col.title, col.poster ?: img) },
                            )
                        }
                        item(key = "lib_collections_more") {
                            TvMoreActionCard(
                                title = "全部合集",
                                subtitle = "${scopedCollections.size} 个",
                                icon = Icons.Rounded.ViewCarousel,
                                width = 148.dp,
                                height = 122.dp,
                                onClick = { activeSubRoute = TvLibrarySubRoute.Collections },
                            )
                        }
                    }
                }
            }
        }

        // 5. 最新 · 各分库（电影/剧集 2:3 海报，音乐 1:1 专辑方卡，每行末附带直达分库卡）
        if (scopedShelves.isNotEmpty()) {
            scopedShelves.forEach { shelf ->
                item(key = "lib_latest_${shelf.library.server}_${shelf.library.id}") {
                    val countTrail = shelf.library.itemCount?.let {
                        "共 ${NumberFormat.getIntegerInstance().format(it)} 项"
                    }.orEmpty()
                    TvShelfSection(title = "最新 · ${shelf.library.name}", trailing = countTrail) {
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                            horizontalArrangement = Arrangement.spacedBy(18.dp),
                        ) {
                            items(shelf.items, key = { "sh_${shelf.library.id}_${it.itemId}" }) { entry ->
                                val focusKey = "sh_${shelf.library.id}_${entry.itemId}"
                                val img = entry.poster ?: entry.imageUrl ?: entry.thumb ?: entry.backdrop
                                val isMusic = shelf.isMusic || entry.isMusicItem
                                TvPosterCard(
                                    title = entry.title,
                                    subtitle = if (isMusic) {
                                        entry.resolvedArtist.ifBlank { entry.year }
                                    } else {
                                        entry.year.ifBlank { entry.subtitle }
                                    },
                                    imageUrl = img,
                                    badge = if (!isMusic && entry.played) "已看" else "",
                                    width = if (isMusic) 154.dp else 152.dp,
                                    aspectRatio = if (isMusic) 1f else (2f / 3f),
                                    placeholderIcon = if (isMusic) Icons.Rounded.Album else null,
                                    modifier = Modifier.focusRequester(hubItemFocusMap.getOrPut(focusKey) { FocusRequester() }),
                                    onFocused = {
                                        lastFocusedHubKey = focusKey
                                        heroState.value = entry.toTvHero()
                                        onBackdropChanged(entry.backdrop ?: img)
                                    },
                                    onClick = { onOpenServerItem(entry.itemId, entry.server, entry.title, img) },
                                )
                            }
                            item(key = "sh_more_${shelf.library.id}") {
                                TvMoreActionCard(
                                    title = "进入分库",
                                    subtitle = shelf.library.name,
                                    width = 148.dp,
                                    height = if (shelf.isMusic) 154.dp else 228.dp,
                                    onClick = { activeSubRoute = TvLibrarySubRoute.Browser(shelf.library) },
                                )
                            }
                        }
                    }
                }
            }
        } else if (scopedFallbackLatest.isNotEmpty()) {
            item(key = "lib_fallback_latest") {
                TvShelfSection(title = "最近入库", trailing = "${scopedFallbackLatest.size} 项") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 52.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(scopedFallbackLatest, key = { "lat_${it.serverItemId}_${it.title}_${it.year}" }) { item ->
                            TvPosterCard(
                                title = item.title,
                                subtitle = item.year.ifBlank { item.type },
                                imageUrl = item.posterPath ?: item.backdropPath,
                                badge = if (item.voteAverage > 0.0) "★ ${"%.1f".format(item.voteAverage)}" else "",
                                width = 152.dp,
                                onFocused = {
                                    heroState.value = item.toTvHero()
                                    onBackdropChanged(item.backdropPath?.takeIf { it.isNotBlank() } ?: item.posterPath)
                                },
                                onClick = {
                                    val sid = item.serverItemId ?: item.mediaId.orEmpty()
                                    if (sid.isNotBlank()) {
                                        onOpenServerItem(sid, item.serverName.orEmpty(), item.title, item.posterPath)
                                    }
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

/** 拼装「继续观看」卡片直播时的播放缓冲标题（去重副标题与片名）。 */
internal fun formatContinueWatchingPlaybackTitle(cw: ContinueWatchingItem): String {
    val title = cw.title.trim()
    val subtitle = cw.subtitle.trim()
    return when {
        title.isBlank() -> subtitle
        subtitle.isBlank() || subtitle.equals(title, ignoreCase = true) -> title
        else -> "$title · $subtitle"
    }
}

// MARK: - Layer 2: 分库浏览墙 / 全部收藏 / 系列合集

@Composable
private fun TvLibraryBrowserScreen(
    repository: MoviePilotRepository,
    allLibraries: List<MediaServerLibraryDto>,
    initialServer: String,
    initialLibrary: MediaServerLibraryDto?,
    restoreFocusNonce: Int = 0,
    onBack: () -> Unit,
    onBackdropChanged: (String?) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    fun displayServerName(server: String): String =
        if (server == "MoviePilot Local") "本地" else server

    val backFocus = remember { FocusRequester() }
    val firstGridFocus = remember { FocusRequester() }
    var lastFocusedItemId by remember { mutableStateOf<String?>(null) }
    val itemFocusRequesters = remember { mutableMapOf<String, FocusRequester>() }

    var loadedLibraries by remember(allLibraries) { mutableStateOf(allLibraries) }
    LaunchedEffect(repository, allLibraries) {
        if (loadedLibraries.isEmpty()) {
            loadedLibraries = runCatching { repository.fetchMediaServerLibraries() }.getOrDefault(emptyList())
        }
    }
    val servers = remember(loadedLibraries) {
        loadedLibraries.map { it.server }.filter { it.isNotBlank() }.distinct()
    }
    var selectedServer by remember(initialServer, servers) {
        mutableStateOf(initialServer.ifBlank { servers.firstOrNull().orEmpty() })
    }
    val visibleLibraries = remember(loadedLibraries, selectedServer) {
        if (selectedServer.isBlank()) loadedLibraries else loadedLibraries.filter { it.server == selectedServer }
    }
    var selectedLib by remember(initialLibrary, visibleLibraries) {
        mutableStateOf(
            visibleLibraries.firstOrNull { initialLibrary != null && it.id == initialLibrary.id }
                ?: visibleLibraries.firstOrNull(),
        )
    }

    val sortCycle = remember { listOf("date_created" to "最新", "premiere_date" to "上映", "rating" to "评分", "name" to "名称") }
    var sortIndex by remember { mutableStateOf(0) }
    val playedCycle = remember { listOf("all" to "全部", "unplayed" to "未看", "played" to "已看") }
    var playedIndex by remember { mutableStateOf(0) }
    val currentSort = sortCycle[sortIndex]
    val currentPlayed = playedCycle[playedIndex]

    val isMusicMode = selectedLib?.let { isTvMusicLibrary(it) } == true
    val pageSize = 24
    val gridState = rememberLazyGridState()
    val scope = rememberCoroutineScope()

    var items by remember(selectedLib, sortIndex, playedIndex) { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var totalCount by remember(selectedLib, sortIndex, playedIndex) { mutableStateOf<Int?>(null) }
    var loadingItems by remember(selectedLib, sortIndex, playedIndex) { mutableStateOf(true) }
    var next by remember(selectedLib, sortIndex, playedIndex) { mutableStateOf(0) }
    var hasMore by remember(selectedLib, sortIndex, playedIndex) { mutableStateOf(false) }
    var loadingMore by remember(selectedLib, sortIndex, playedIndex) { mutableStateOf(false) }
    var loadMoreFailed by remember(selectedLib, sortIndex, playedIndex) { mutableStateOf(false) }

    suspend fun fetchNextPage(lib: MediaServerLibraryDto) {
        if (loadingItems || loadingMore || !hasMore) return
        val startOffset = next
        loadingMore = true
        loadMoreFailed = false
        val page = runCatching {
            repository.fetchMediaServerBrowse(
                server = lib.server,
                libraryId = lib.id,
                itemType = if (isTvMusicLibrary(lib)) "MusicAlbum" else null,
                sortBy = currentSort.first,
                sortOrder = if (currentSort.first == "name") "asc" else "desc",
                playedFilter = if (isTvMusicLibrary(lib)) "all" else currentPlayed.first,
                startIndex = startOffset,
                limit = pageSize,
            )
        }.getOrNull()
        loadingMore = false
        if (page == null) {
            loadMoreFailed = true
            return
        }
        items = (items + page.items).distinctBy { "${it.server}_${it.itemId}" }
        totalCount = page.totalCount
        val nextCursor = page.takeIf { it.hasMore && it.nextStartIndex > startOffset }?.nextStartIndex ?: 0
        next = nextCursor
        hasMore = nextCursor > startOffset
    }

    LaunchedEffect(selectedLib, sortIndex, playedIndex) {
        val lib = selectedLib ?: run {
            loadingItems = false
            return@LaunchedEffect
        }
        loadingItems = true
        loadingMore = false
        loadMoreFailed = false
        val page = runCatching {
            repository.fetchMediaServerBrowse(
                server = lib.server,
                libraryId = lib.id,
                itemType = if (isTvMusicLibrary(lib)) "MusicAlbum" else null,
                sortBy = currentSort.first,
                sortOrder = if (currentSort.first == "name") "asc" else "desc",
                playedFilter = if (isTvMusicLibrary(lib)) "all" else currentPlayed.first,
                startIndex = 0,
                limit = pageSize,
            )
        }.getOrNull()
        if (!isActive) return@LaunchedEffect
        val nextCursor = page?.takeIf { it.hasMore && it.nextStartIndex > 0 }?.nextStartIndex ?: 0
        next = nextCursor
        hasMore = nextCursor > 0
        totalCount = page?.totalCount
        items = page?.items.orEmpty()
        val firstBg = items.firstOrNull()?.let { it.backdrop ?: it.poster ?: it.imageUrl }
        onBackdropChanged(lib.imageUrl?.takeIf { lib.hasLocalCover } ?: firstBg)
        loadingItems = false
    }

    // 进入分库或从详情页返回二级分库时恢复焦点，避免顶栏隐藏后整屏失焦。
    LaunchedEffect(restoreFocusNonce, loadingItems, items.isNotEmpty()) {
        if (!loadingItems) {
            androidx.compose.runtime.withFrameNanos { }
            val restored = lastFocusedItemId?.let { id ->
                runCatching { itemFocusRequesters[id]?.requestFocus(); true }.getOrDefault(false)
            } ?: false
            if (!restored) {
                val landedFirst = items.isNotEmpty() && runCatching { firstGridFocus.requestFocus(); true }.getOrDefault(false)
                if (!landedFirst) {
                    runCatching { backFocus.requestFocus() }
                }
            }
        }
    }

    LaunchedEffect(selectedLib, sortIndex, playedIndex, gridState) {
        val lib = selectedLib ?: return@LaunchedEffect
        snapshotFlow {
            val layout = gridState.layoutInfo
            val lastVisible = layout.visibleItemsInfo.lastOrNull()?.index ?: -1
            val totalVisible = layout.totalItemsCount
            val shouldLoad = !loadingItems && !loadingMore && !loadMoreFailed && hasMore &&
                items.isNotEmpty() && totalVisible >= items.size &&
                (!gridState.canScrollForward || lastVisible >= totalVisible - 12)
            if (shouldLoad) next else -1
        }.distinctUntilChanged().collect { targetNext ->
            if (targetNext > 0) fetchNextPage(lib)
        }
    }

    Column(modifier = Modifier.fillMaxSize().padding(top = 24.dp)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 48.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            TvGlassPillButton(
                text = moviePilotText("片库"),
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                modifier = Modifier.focusRequester(backFocus),
                onClick = onBack,
            )

            if (servers.size > 1) {
                TvSegmentedBar(
                    items = servers,
                    selected = selectedServer,
                    labelOf = { displayServerName(it) },
                    onSelect = { srv ->
                        if (srv != selectedServer) {
                            selectedServer = srv
                            selectedLib = loadedLibraries.firstOrNull { it.server == srv }
                        }
                    },
                )
            } else if (selectedServer.isNotBlank()) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(TvPalette.GlassCapsule)
                        .border(0.8.dp, TvPalette.Hairline, CircleShape)
                        .padding(horizontal = 13.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(modifier = Modifier.size(6.dp).clip(CircleShape).background(TvPalette.Success))
                    Text(displayServerName(selectedServer), color = TvPalette.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                }
            }

            if (visibleLibraries.isNotEmpty() && selectedLib != null) {
                TvSegmentedBar(
                    items = visibleLibraries,
                    selected = selectedLib!!,
                    labelOf = { it.name },
                    onSelect = { selectedLib = it },
                    modifier = Modifier.weight(1f, fill = false).horizontalScroll(rememberScrollState()),
                )
            } else {
                Spacer(Modifier.weight(1f))
            }

            TvGlassPillButton(
                text = currentSort.second,
                onClick = { sortIndex = (sortIndex + 1) % sortCycle.size },
            )
            if (!isMusicMode) {
                TvGlassPillButton(
                    text = currentPlayed.second,
                    onClick = { playedIndex = (playedIndex + 1) % playedCycle.size },
                )
            }

            val effectiveCount = totalCount ?: selectedLib?.itemCount ?: items.size
            Text("${NumberFormat.getIntegerInstance().format(effectiveCount)} 项", color = TvPalette.TextMuted, fontSize = 13.sp)
        }

        when {
            loadingItems && items.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.PrimaryFill)
                }
            }
            items.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("当前媒体库暂无可展示内容", color = TvPalette.TextSecondary, fontSize = 15.sp)
                }
            }
            else -> {
                LazyVerticalGrid(
                    state = gridState,
                    columns = GridCells.Fixed(if (isMusicMode) 5 else 6),
                    contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalArrangement = Arrangement.spacedBy(22.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    itemsIndexed(items, key = { _, it -> "${it.server}_${it.itemId}" }) { index, entry ->
                        val poster = entry.poster ?: entry.imageUrl ?: entry.thumb ?: entry.backdrop
                        val isMusicEntry = isMusicMode || entry.isMusicItem
                        val itemKey = "${entry.server}_${entry.itemId}"
                        val itemFocus = itemFocusRequesters.getOrPut(itemKey) { FocusRequester() }
                        TvPosterCard(
                            title = entry.title,
                            subtitle = if (isMusicEntry) {
                                entry.resolvedArtist.ifBlank { entry.year }
                            } else {
                                entry.year.ifBlank { entry.subtitle }
                            },
                            imageUrl = poster,
                            badge = if (!isMusicEntry && entry.played) "已看" else "",
                            aspectRatio = if (isMusicEntry) 1f else (2f / 3f),
                            placeholderIcon = when {
                                entry.isMusicAlbum || isMusicMode -> Icons.Rounded.Album
                                entry.isAudioTrack -> Icons.Rounded.MusicNote
                                else -> null
                            },
                            modifier = Modifier
                                .focusRequester(itemFocus)
                                .then(if (index == 0) Modifier.focusRequester(firstGridFocus) else Modifier),
                            onFocused = {
                                lastFocusedItemId = itemKey
                                onBackdropChanged(entry.backdrop ?: poster)
                            },
                            onClick = { onOpenServerItem(entry.itemId, entry.server, entry.title, poster) },
                        )
                    }
                    if (loadingMore) {
                        item(span = { GridItemSpan(maxLineSpan) }) {
                            Box(modifier = Modifier.fillMaxWidth().padding(vertical = 18.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(color = TvPalette.PrimaryFill, modifier = Modifier.size(26.dp))
                            }
                        }
                    } else if (loadMoreFailed && hasMore && selectedLib != null) {
                        item(span = { GridItemSpan(maxLineSpan) }) {
                            Box(modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp), contentAlignment = Alignment.Center) {
                                TvGlassPillButton(
                                    text = "加载失败，重试下一页",
                                    onClick = { scope.launch { fetchNextPage(selectedLib!!) } },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TvLibraryFavoritesScreen(
    favorites: List<MediaCardItem>,
    serverLabel: String,
    restoreFocusNonce: Int = 0,
    onBack: () -> Unit,
    onBackdropChanged: (String?) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val filters = remember { listOf("全部", "电影", "剧集", "音乐") }
    var selectedFilter by remember { mutableStateOf("全部") }
    val backFocus = remember { FocusRequester() }
    val firstFavFocus = remember { FocusRequester() }
    val filtered = remember(favorites, selectedFilter) {
        when (selectedFilter) {
            "电影" -> favorites.filter { it.type.contains("电影") || it.type.equals("movie", ignoreCase = true) }
            "剧集" -> favorites.filter {
                val t = it.type.lowercase()
                t.contains("剧") || t.contains("tv") || t.contains("series")
            }
            "音乐" -> favorites.filter {
                val t = it.type.lowercase()
                t.contains("音乐") || t.contains("music") || t.contains("audio")
            }
            else -> favorites
        }
    }

    LaunchedEffect(restoreFocusNonce, filtered.isNotEmpty()) {
        androidx.compose.runtime.withFrameNanos { }
        val landedFirst = filtered.isNotEmpty() && runCatching { firstFavFocus.requestFocus(); true }.getOrDefault(false)
        if (!landedFirst) {
            runCatching { backFocus.requestFocus() }
        }
    }

    Column(modifier = Modifier.fillMaxSize().padding(top = 24.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 48.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            TvGlassPillButton(
                text = moviePilotText("片库"),
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                modifier = Modifier.focusRequester(backFocus),
                onClick = onBack,
            )
            Text(moviePilotText("我的收藏"), color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            if (serverLabel.isNotBlank()) {
                TvMetaPill(text = serverLabel)
            }
            Spacer(Modifier.weight(1f))
            TvSegmentedBar(items = filters, selected = selectedFilter, labelOf = { it }, onSelect = { selectedFilter = it })
            Text("${filtered.size} 项", color = TvPalette.TextMuted, fontSize = 13.sp)
        }

        if (filtered.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("暂无${if (selectedFilter == "全部") "" else selectedFilter}收藏", color = TvPalette.TextSecondary, fontSize = 15.sp)
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(6),
                contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalArrangement = Arrangement.spacedBy(22.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                itemsIndexed(filtered, key = { _, it -> "allfav_${it.serverName}_${it.serverItemId}_${it.title}" }) { index, item ->
                    val isMusic = item.type.contains("音乐") || item.type.equals("music", ignoreCase = true)
                    TvPosterCard(
                        title = item.title,
                        subtitle = item.year.ifBlank { item.type },
                        imageUrl = item.posterPath ?: item.backdropPath,
                        aspectRatio = if (isMusic) 1f else (2f / 3f),
                        placeholderIcon = if (isMusic) Icons.Rounded.MusicNote else null,
                        modifier = if (index == 0) Modifier.focusRequester(firstFavFocus) else Modifier,
                        onFocused = { onBackdropChanged(item.backdropPath ?: item.posterPath) },
                        onClick = {
                            val sid = item.serverItemId ?: item.mediaId.orEmpty()
                            if (sid.isNotBlank()) {
                                onOpenServerItem(sid, item.serverName.orEmpty(), item.title, item.posterPath)
                            }
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun TvLibraryCollectionsScreen(
    collections: List<MediaServerBrowseItemDto>,
    serverLabel: String,
    restoreFocusNonce: Int = 0,
    onBack: () -> Unit,
    onBackdropChanged: (String?) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val backFocus = remember { FocusRequester() }
    val firstColFocus = remember { FocusRequester() }
    LaunchedEffect(restoreFocusNonce, collections.isNotEmpty()) {
        androidx.compose.runtime.withFrameNanos { }
        val landedFirst = collections.isNotEmpty() && runCatching { firstColFocus.requestFocus(); true }.getOrDefault(false)
        if (!landedFirst) {
            runCatching { backFocus.requestFocus() }
        }
    }
    Column(modifier = Modifier.fillMaxSize().padding(top = 24.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 48.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            TvGlassPillButton(
                text = moviePilotText("片库"),
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                modifier = Modifier.focusRequester(backFocus),
                onClick = onBack,
            )
            Text("系列合集", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            if (serverLabel.isNotBlank()) {
                TvMetaPill(text = serverLabel)
            }
            Spacer(Modifier.weight(1f))
            Text("${collections.size} 个合集", color = TvPalette.TextMuted, fontSize = 13.sp)
        }

        if (collections.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("当前服务器暂无系列合集", color = TvPalette.TextSecondary, fontSize = 15.sp)
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(4),
                contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(18.dp),
                verticalArrangement = Arrangement.spacedBy(24.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                itemsIndexed(collections, key = { _, it -> "allcol_${it.server}_${it.itemId}" }) { index, col ->
                    val img = col.backdrop ?: col.thumb ?: col.poster ?: col.imageUrl
                    TvLandscapeCard(
                        title = col.title,
                        subtitle = col.subtitle.ifBlank { "系列合集" },
                        imageUrl = img,
                        modifier = if (index == 0) Modifier.focusRequester(firstColFocus) else Modifier,
                        onFocused = { onBackdropChanged(img) },
                        onClick = { onOpenServerItem(col.itemId, col.server, col.title, col.poster ?: img) },
                    )
                }
            }
        }
    }
}

/** 跨服务器拉取最多两页（240 条）收藏，避免多服务器场景下前 40 条被单服占满导致其他服务器显示 0 收藏。 */
private suspend fun fetchAllTvServerFavorites(repository: MoviePilotRepository): List<MediaCardItem> {
    val first = runCatching { repository.fetchFavoritePage(count = 120, page = 1) }.getOrNull()
        ?: return runCatching { repository.fetchMediaServerFavorites(count = 120, page = 1) }.getOrDefault(emptyList())
    if (!first.hasMore) return first.items
    val second = runCatching { repository.fetchFavoritePage(count = 120, page = 2) }.getOrNull()
    return (first.items + second?.items.orEmpty())
        .distinctBy { (it.serverName ?: it.source) to (it.serverItemId ?: it.resolvedId) }
}

// MARK: - 内部数据辅助模型

data class TvLibraryHeroItem(
    val itemId: String,
    val server: String,
    val title: String,
    val subtitle: String,
    val year: String,
    val type: String,
    val rating: Double,
    val percent: Int,
    val posterUrl: String?,
    val backdropUrl: String?,
    val isContinue: Boolean,
    val canDirectPlay: Boolean,
)

private data class TvLibraryBootstrapBundle(
    val clients: List<com.moviepilot.rustbridge.MediaServerClientDto>,
    val libs: List<MediaServerLibraryDto>,
    val cw: List<ContinueWatchingItem>,
    val favs: List<MediaCardItem>,
    val latest: List<MediaCardItem>,
)

private fun ContinueWatchingItem.toTvHero(): TvLibraryHeroItem = TvLibraryHeroItem(
    itemId = id,
    server = server,
    title = title,
    subtitle = subtitle,
    year = "",
    type = type,
    rating = 0.0,
    percent = percent,
    posterUrl = image,
    backdropUrl = image,
    isContinue = true,
    canDirectPlay = id.isNotBlank(),
)

private fun MediaCardItem.toTvHero(): TvLibraryHeroItem {
    val sid = serverItemId ?: mediaId.orEmpty()
    val playable = sid.isNotBlank() &&
        type != "电视剧" &&
        !type.equals("series", ignoreCase = true) &&
        !type.equals("boxset", ignoreCase = true) &&
        !type.contains("音乐")
    return TvLibraryHeroItem(
        itemId = sid,
        server = serverName.orEmpty(),
        title = title,
        subtitle = overview,
        year = year,
        type = type,
        rating = voteAverage,
        percent = 0,
        posterUrl = posterPath,
        backdropUrl = backdropPath ?: posterPath,
        isContinue = false,
        canDirectPlay = playable,
    )
}

private fun MediaServerBrowseItemDto.toTvHero(): TvLibraryHeroItem {
    val playable = itemId.isNotBlank() &&
        !isMusicItem &&
        !type.equals("series", ignoreCase = true) &&
        !type.equals("boxset", ignoreCase = true) &&
        type != "电视剧"
    return TvLibraryHeroItem(
        itemId = itemId,
        server = server,
        title = title,
        subtitle = subtitle,
        year = year,
        type = type,
        rating = userRating,
        percent = playedPercentage.toInt(),
        posterUrl = poster ?: imageUrl ?: thumb,
        backdropUrl = backdrop ?: thumb ?: poster ?: imageUrl,
        isContinue = false,
        canDirectPlay = playable,
    )
}
