package com.moviepilot.tv

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.rustbridge.MediaServerBrowseItemDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.launch

/**
 * Android TV 媒体库 6 列无边框海报墙（对标 Apple TV TVLibraryView）：
 * 顶部玻璃胶囊切换 Emby / Jellyfin / Plex 等媒体库分类，聚焦任意海报同步切换全屏氛围背景。
 */
@Composable
fun TvLibraryScreen(
    repository: MoviePilotRepository,
    onBackdropChanged: (String?) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var libraries by remember { mutableStateOf<List<MediaServerLibraryDto>>(emptyList()) }
    var selectedLibrary by remember { mutableStateOf<MediaServerLibraryDto?>(null) }
    var items by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var loadingLibs by remember { mutableStateOf(true) }
    var loadingItems by remember { mutableStateOf(false) }
    var hasMore by remember { mutableStateOf(false) }
    var nextStart by remember { mutableIntStateOf(0) }

    fun loadPage(lib: MediaServerLibraryDto, reset: Boolean) {
        if (loadingItems) return
        loadingItems = true
        scope.launch {
            val start = if (reset) 0 else nextStart
            val page = runCatching {
                repository.fetchMediaServerBrowse(
                    server = lib.server,
                    libraryId = lib.id,
                    startIndex = start,
                    limit = 36,
                )
            }.getOrNull()
            if (page != null) {
                items = if (reset) page.items else (items + page.items).distinctBy { "${it.server}_${it.itemId}" }
                hasMore = page.hasMore
                nextStart = start + page.nextStartIndex
                if (reset) {
                    val first = items.firstOrNull()
                    onBackdropChanged(first?.backdrop?.takeIf { it.isNotBlank() } ?: first?.poster ?: first?.imageUrl)
                }
            }
            loadingItems = false
        }
    }

    LaunchedEffect(repository) {
        loadingLibs = true
        val libs = runCatching { repository.fetchMediaServerLibraries() }.getOrDefault(emptyList())
            .filterNot { it.type.equals("music", ignoreCase = true) }
        libraries = libs
        val first = libs.firstOrNull()
        selectedLibrary = first
        loadingLibs = false
        if (first != null) loadPage(first, reset = true)
    }

    Column(modifier = Modifier.fillMaxSize()) {
        if (libraries.isNotEmpty()) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = 52.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(libraries, key = { "${it.server}_${it.id}" }) { lib ->
                    val label = if (lib.itemCount != null && lib.itemCount!! > 0) "${lib.name} (${lib.itemCount})" else lib.name
                    TvGlassPillButton(
                        text = label,
                        selected = selectedLibrary?.id == lib.id && selectedLibrary?.server == lib.server,
                        onClick = {
                            if (selectedLibrary?.id != lib.id || selectedLibrary?.server != lib.server) {
                                selectedLibrary = lib
                                loadPage(lib, reset = true)
                            }
                        },
                    )
                }
            }
        }

        when {
            loadingLibs || (loadingItems && items.isEmpty()) -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.Accent)
                }
            }
            items.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("当前媒体库暂无影视内容", color = TvPalette.TextSecondary, fontSize = 16.sp)
                }
            }
            else -> {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(6),
                    contentPadding = PaddingValues(horizontal = 52.dp, vertical = 18.dp),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalArrangement = Arrangement.spacedBy(26.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(items, key = { "${it.server}_${it.itemId}" }) { item ->
                        val img = item.poster?.takeIf { it.isNotBlank() }
                            ?: item.imageUrl?.takeIf { it.isNotBlank() }
                            ?: item.backdrop
                        TvPosterCard(
                            title = item.title,
                            subtitle = item.year.ifBlank { item.type },
                            imageUrl = img,
                            onFocused = {
                                onBackdropChanged(item.backdrop?.takeIf { it.isNotBlank() } ?: img)
                            },
                            onClick = {
                                onOpenServerItem(item.itemId, item.server, item.title, img)
                            },
                        )
                    }
                    if (hasMore && selectedLibrary != null) {
                        item(span = { GridItemSpan(6) }) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(vertical = 12.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                TvGlassPillButton(
                                    text = if (loadingItems) "正在加载更多…" else "加载更多",
                                    enabled = !loadingItems,
                                    onClick = { selectedLibrary?.let { loadPage(it, reset = false) } },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
