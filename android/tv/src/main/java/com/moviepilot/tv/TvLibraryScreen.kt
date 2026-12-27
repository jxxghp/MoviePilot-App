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
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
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
    onBackdropChanged: (String?) -> Unit,
    onOpenServerItem: (itemId: String, server: String, title: String, poster: String?) -> Unit,
) {
    var libraries by remember { mutableStateOf<List<MediaServerLibraryDto>>(emptyList()) }
    var selectedLib by remember { mutableStateOf<MediaServerLibraryDto?>(null) }
    var items by remember { mutableStateOf<List<MediaServerBrowseItemDto>>(emptyList()) }
    var loadingLibs by remember { mutableStateOf(true) }
    var loadingItems by remember { mutableStateOf(false) }

    LaunchedEffect(repository, collections) {
        loadingLibs = true
        val libs = runCatching { repository.fetchMediaServerLibraries() }.getOrDefault(emptyList())
            .filterNot { it.type.equals("music", ignoreCase = true) }
        if (!isActive) return@LaunchedEffect
        libraries = if (collections) {
            libs.distinctBy { it.server }.map { MediaServerLibraryDto(server = it.server, name = it.server) }
        } else libs
        items = emptyList()
        selectedLib = libraries.firstOrNull()
        loadingLibs = false
    }

    var sort by remember { mutableStateOf("最新") }
    var unplayed by remember { mutableStateOf(false) }
    var offset by remember(selectedLib, sort, unplayed) { mutableStateOf(0) }
    var next by remember(selectedLib, sort, unplayed) { mutableStateOf(0) }
    var previous by remember(selectedLib, sort, unplayed) { mutableStateOf(emptyList<Int>()) }
    LaunchedEffect(selectedLib, sort, unplayed, offset, collections) {
        val lib = selectedLib ?: return@LaunchedEffect
        loadingItems = true
        val page = runCatching {
            repository.fetchMediaServerBrowse(
                server = lib.server,
                libraryId = lib.id.takeUnless { collections },
                itemType = if (collections) "BoxSet" else null,
                sortBy = if (sort == "名称") "name" else "date_created",
                sortOrder = if (sort == "名称") "asc" else "desc",
                playedFilter = if (unplayed) "unplayed" else "all",
                startIndex = offset,
                limit = 60,
            )
        }.getOrNull()
        if (!isActive) return@LaunchedEffect
        next = page?.takeIf { it.hasMore && it.nextStartIndex > offset }?.nextStartIndex ?: 0
        items = page?.items.orEmpty()
        val firstBg = items.firstOrNull()?.let { it.backdrop ?: it.poster ?: it.imageUrl }
        onBackdropChanged(firstBg)
        loadingItems = false
    }

    Column(modifier = Modifier.fillMaxSize()) {
        if (libraries.isNotEmpty() && selectedLib != null) {
            val active = selectedLib!!
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 48.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // ● Emby 轻量状态胶囊
                if (!collections && active.server.isNotBlank()) {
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
                        Text(active.server, color = TvPalette.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    }
                }

                // 一体化玻璃分段媒体库胶囊
                TvSegmentedBar(
                    items = libraries,
                    selected = active,
                    labelOf = { it.name },
                    onSelect = { selectedLib = it },
                    modifier = Modifier.weight(1f, fill = false).horizontalScroll(rememberScrollState()),
                )

                TvGlassPillButton(text = sort, onClick = { sort = if (sort == "名称") "最新" else "名称" })
                TvGlassPillButton(text = if (unplayed) "未看" else "全部", onClick = { unplayed = !unplayed })
                if (previous.isNotEmpty()) {
                    TvGlassPillButton(text = "上一页", enabled = !loadingItems, onClick = {
                        offset = previous.last()
                        previous = previous.dropLast(1)
                    })
                }
                if (next > offset) {
                    TvGlassPillButton(text = "下一页", enabled = !loadingItems, onClick = {
                        previous = previous + offset
                        offset = next
                    })
                }

                val countText = active.itemCount?.takeIf { it > 0 }?.let {
                    "${NumberFormat.getIntegerInstance().format(it)} 项"
                } ?: "${items.size} 项"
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
                    columns = GridCells.Fixed(6),
                    contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalArrangement = Arrangement.spacedBy(22.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(items, key = { "${it.server}_${it.itemId}" }) { entry ->
                        val poster = entry.poster ?: entry.imageUrl ?: entry.thumb ?: entry.backdrop
                        TvPosterCard(
                            title = entry.title,
                            subtitle = entry.year.ifBlank { entry.subtitle },
                            imageUrl = poster,
                            badge = if (entry.played) "已看" else "",
                            onFocused = { onBackdropChanged(entry.backdrop ?: poster) },
                            onClick = { onOpenServerItem(entry.itemId, entry.server, entry.title, poster) },
                        )
                    }
                }
            }
        }
    }
}
