package com.moviepilot.tv

import kotlinx.coroutines.isActive
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import java.text.NumberFormat

/**
 * Android TV 媒体库 6 列无边框海报墙（严格对标 Apple TV 03-library）：
 * 顶部左：● 服务器徽章 + 一体化玻璃分段媒体库胶囊；右：总数轻盈统计。
 */
@Composable
fun TvLibraryScreen(
    repository: MoviePilotRepository,
    collections: Boolean,
    cache: TvSessionTabCache? = null,
    onBackdropChanged: (String?) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val cached = remember(cache, collections) { if (collections) cache?.collections else cache?.library }
    var allLibraries by remember(cache, collections) { mutableStateOf(cached?.allLibraries.orEmpty()) }
    var selectedServer by remember(cache, collections) { mutableStateOf(cached?.selectedServer.orEmpty()) }
    var selectedLib by remember(cache, collections) { mutableStateOf(cached?.selectedLib) }
    var items by remember(cache, collections) { mutableStateOf(cached?.items.orEmpty()) }
    var totalCount by remember(cache, collections) { mutableStateOf(cached?.totalCount) }
    var loadingLibs by remember(cache, collections) { mutableStateOf(cached == null) }
    var loadingItems by remember(cache, collections) { mutableStateOf(false) }

    fun displayServerName(server: String): String =
        if (server == "MoviePilot Local") "本地" else server

    LaunchedEffect(repository, collections, cache) {
        val existing = if (collections) cache?.collections else cache?.library
        if (existing != null && existing.allLibraries.isNotEmpty()) {
            allLibraries = existing.allLibraries
            selectedServer = existing.selectedServer
            selectedLib = existing.selectedLib
            items = existing.items
            totalCount = existing.totalCount
            loadingLibs = false
            val firstBg = existing.items.firstOrNull()?.let { it.backdrop ?: it.poster ?: it.imageUrl }
            onBackdropChanged(existing.selectedLib?.imageUrl?.takeIf { existing.selectedLib.hasLocalCover } ?: firstBg)
            return@LaunchedEffect
        }
        loadingLibs = true
        val libs = runCatching { repository.fetchMediaServerLibraries() }.getOrDefault(emptyList())
            .filterNot { it.type.equals("music", ignoreCase = true) }
        if (!isActive) return@LaunchedEffect
        val prepared = if (collections) {
            libs.filterNot { it.serverType.equals("local", ignoreCase = true) || it.server == "MoviePilot Local" }
                .distinctBy { it.server }
                .map { MediaServerLibraryDto(server = it.server, serverType = it.serverType, name = displayServerName(it.server)) }
        } else {
            libs
        }
        allLibraries = prepared
        val servers = prepared.map { it.server }.filter { it.isNotBlank() }.distinct()
        selectedServer = servers.firstOrNull().orEmpty()
        items = emptyList()
        totalCount = null
        selectedLib = if (collections) {
            prepared.firstOrNull()
        } else {
            prepared.firstOrNull { it.server == selectedServer } ?: prepared.firstOrNull()
        }
        loadingLibs = false
    }

    val servers = remember(allLibraries) {
        allLibraries.map { it.server }.filter { it.isNotBlank() }.distinct()
    }
    val visibleLibraries = remember(allLibraries, selectedServer, collections) {
        if (collections || selectedServer.isBlank()) allLibraries
        else allLibraries.filter { it.server == selectedServer }
    }

    val sortCycle = remember { listOf("date_created" to "最新", "premiere_date" to "上映", "rating" to "评分", "name" to "名称") }
    var sortIndex by remember(cache, collections) { mutableStateOf(cached?.sortIndex ?: 0) }
    val playedCycle = remember { listOf("all" to "全部", "unplayed" to "未看", "played" to "已看") }
    var playedIndex by remember(cache, collections) { mutableStateOf(cached?.playedIndex ?: 0) }
    val currentSort = sortCycle[sortIndex]
    val currentPlayed = playedCycle[playedIndex]

    val pageSize = 24
    val gridState = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    var next by remember(selectedLib, sortIndex, playedIndex) {
        mutableStateOf(
            if (cached != null && cached.selectedLib == selectedLib && cached.sortIndex == sortIndex && cached.playedIndex == playedIndex) cached.next else 0,
        )
    }
    var hasMore by remember(selectedLib, sortIndex, playedIndex) {
        mutableStateOf(
            if (cached != null && cached.selectedLib == selectedLib && cached.sortIndex == sortIndex && cached.playedIndex == playedIndex) cached.next > cached.offset else false,
        )
    }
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
                libraryId = lib.id.takeUnless { collections },
                itemType = if (collections) "BoxSet" else null,
                sortBy = currentSort.first,
                sortOrder = if (currentSort.first == "name") "asc" else "desc",
                playedFilter = currentPlayed.first,
                startIndex = startOffset,
                limit = pageSize,
            )
        }.getOrNull()
        loadingMore = false
        if (page == null) {
            loadMoreFailed = true
            return
        }
        val merged = (items + page.items).distinctBy { "${it.server}_${it.itemId}" }
        items = merged
        totalCount = page.totalCount
        val nextCursor = page.takeIf { it.hasMore && it.nextStartIndex > startOffset }?.nextStartIndex ?: 0
        next = nextCursor
        hasMore = nextCursor > startOffset
        val snap = TvLibraryCacheSnapshot(
            allLibraries = allLibraries,
            selectedServer = selectedServer,
            selectedLib = lib,
            items = merged,
            totalCount = totalCount,
            sortIndex = sortIndex,
            playedIndex = playedIndex,
            offset = 0,
            next = next,
            previous = emptyList(),
        )
        if (collections) cache?.collections = snap else cache?.library = snap
    }

    LaunchedEffect(selectedLib, sortIndex, playedIndex, collections, cache) {
        val lib = selectedLib ?: return@LaunchedEffect
        val existing = if (collections) cache?.collections else cache?.library
        if (existing != null &&
            existing.selectedLib == lib &&
            existing.sortIndex == sortIndex &&
            existing.playedIndex == playedIndex &&
            existing.items.isNotEmpty()
        ) {
            items = existing.items
            totalCount = existing.totalCount
            next = existing.next
            hasMore = existing.next > 0
            loadingItems = false
            return@LaunchedEffect
        }
        loadingItems = true
        loadingMore = false
        loadMoreFailed = false
        val page = runCatching {
            repository.fetchMediaServerBrowse(
                server = lib.server,
                libraryId = lib.id.takeUnless { collections },
                itemType = if (collections) "BoxSet" else null,
                sortBy = currentSort.first,
                sortOrder = if (currentSort.first == "name") "asc" else "desc",
                playedFilter = currentPlayed.first,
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
        val snap = TvLibraryCacheSnapshot(
            allLibraries = allLibraries,
            selectedServer = selectedServer,
            selectedLib = lib,
            items = items,
            totalCount = totalCount,
            sortIndex = sortIndex,
            playedIndex = playedIndex,
            offset = 0,
            next = next,
            previous = emptyList(),
        )
        if (collections) cache?.collections = snap else cache?.library = snap
        val firstBg = items.firstOrNull()?.let { it.backdrop ?: it.poster ?: it.imageUrl }
        onBackdropChanged(lib.imageUrl?.takeIf { lib.hasLocalCover } ?: firstBg)
        loadingItems = false
    }

    // 监听滚动到底部或首屏未满状态，数据充足时自动续载下一页直至满屏。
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

    Column(modifier = Modifier.fillMaxSize()) {
        if (visibleLibraries.isNotEmpty() && selectedLib != null) {
            val active = selectedLib!!
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 48.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // 多服务器切换（本地 / Emby / Jellyfin 等），单服务器时展示轻量状态胶囊
                if (!collections && servers.size > 1) {
                    TvSegmentedBar(
                        items = servers,
                        selected = selectedServer,
                        labelOf = { displayServerName(it) },
                        onSelect = { srv ->
                            if (srv != selectedServer) {
                                selectedServer = srv
                                selectedLib = allLibraries.firstOrNull { it.server == srv }
                            }
                        },
                    )
                } else if (!collections && active.server.isNotBlank()) {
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
                        Text(
                            displayServerName(active.server),
                            color = TvPalette.TextPrimary,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }

                // 一体化玻璃分段媒体库胶囊
                TvSegmentedBar(
                    items = visibleLibraries,
                    selected = active,
                    labelOf = { it.name },
                    onSelect = { selectedLib = it },
                    modifier = Modifier.weight(1f, fill = false).horizontalScroll(rememberScrollState()),
                )

                TvGlassPillButton(
                    text = currentSort.second,
                    onClick = { sortIndex = (sortIndex + 1) % sortCycle.size },
                )
                TvGlassPillButton(
                    text = currentPlayed.second,
                    onClick = { playedIndex = (playedIndex + 1) % playedCycle.size },
                )

                val effectiveCount = totalCount ?: active.itemCount ?: items.size
                val countText = "${NumberFormat.getIntegerInstance().format(effectiveCount)} 项"
                Text(countText, color = TvPalette.TextMuted, fontSize = 13.sp)
            }
        }

        when {
            loadingLibs || (loadingItems && items.isEmpty()) -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.PrimaryFill)
                }
            }
            items.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(if (collections) "当前服务器暂无合集" else "当前媒体库暂无可展示的影片", color = TvPalette.TextSecondary, fontSize = 15.sp)
                }
            }
            else -> {
                LazyVerticalGrid(
                    state = gridState,
                    columns = GridCells.Fixed(6),
                    contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalArrangement = Arrangement.spacedBy(22.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(items, key = { "${it.server}_${it.itemId}" }) { entry ->
                        val poster = entry.poster ?: entry.imageUrl ?: entry.thumb ?: entry.backdrop
                        val isMusicEntry = entry.isMusicItem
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
                                entry.isMusicAlbum -> Icons.Rounded.Album
                                entry.isAudioTrack -> Icons.Rounded.MusicNote
                                else -> null
                            },
                            onFocused = { onBackdropChanged(entry.backdrop ?: poster) },
                            onClick = { onOpenServerItem(entry.itemId, entry.server, entry.title, poster) },
                        )
                    }
                    if (loadingMore) {
                        item(span = { GridItemSpan(maxLineSpan) }) {
                            Box(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 18.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                CircularProgressIndicator(color = TvPalette.PrimaryFill, modifier = Modifier.size(26.dp))
                            }
                        }
                    } else if (loadMoreFailed && hasMore && selectedLib != null) {
                        item(span = { GridItemSpan(maxLineSpan) }) {
                            Box(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp),
                                contentAlignment = Alignment.Center,
                            ) {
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
