package com.moviepilot.tv

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.rustbridge.CalendarEntryDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import kotlinx.coroutines.launch
import java.time.LocalDate

/**
 * Android TV 精简订阅页（对标 Apple TV TVSubscribeView）：
 * 卡片内部保持零按钮极简视觉，点击卡片弹出居中遥控器操作菜单（查看详情 / 取消订阅）。
 */
@Composable
fun TvSubscribeScreen(
    repository: MoviePilotRepository,
    refreshNonce: Int,
    onBackdropChanged: (String?) -> Unit,
    onSelectSubscription: (SubscribeItemDto) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var filter by remember { mutableStateOf("全部") }
    var items by remember { mutableStateOf<List<SubscribeItemDto>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }

    fun reload() {
        loading = true
        scope.launch {
            items = runCatching { repository.fetchSubscriptions(forceRefresh = true) }.getOrDefault(emptyList())
            val first = items.firstOrNull()
            onBackdropChanged(first?.backdrop?.takeIf { it.isNotBlank() } ?: first?.poster)
            loading = false
        }
    }

    LaunchedEffect(repository, refreshNonce) { reload() }

    val filtered = remember(items, filter) {
        when (filter) {
            "电影" -> items.filter { it.type == "电影" }
            "电视剧" -> items.filter { it.type != "电影" }
            else -> items
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier.padding(horizontal = 52.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            listOf("全部", "电影", "电视剧").forEach { tab ->
                val count = when (tab) {
                    "电影" -> items.count { it.type == "电影" }
                    "电视剧" -> items.count { it.type != "电影" }
                    else -> items.size
                }
                TvGlassPillButton(
                    text = "$tab ($count)",
                    selected = filter == tab,
                    onClick = { filter = tab },
                )
            }
            TvGlassPillButton(
                text = "刷新",
                icon = Icons.Rounded.Refresh,
                onClick = { reload() },
            )
        }

        when {
            loading && items.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.Accent)
                }
            }
            filtered.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("暂无订阅内容，可通过「搜索」添加想追的影片或剧集。", color = TvPalette.TextSecondary, fontSize = 15.sp)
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
                    items(filtered, key = { it.id }) { sub ->
                        val badge = if (sub.totalEpisode > 0) {
                            val done = (sub.totalEpisode - sub.lackEpisode).coerceAtLeast(0)
                            "$done/${sub.totalEpisode}"
                        } else sub.type
                        val subLine = listOfNotNull(
                            sub.season?.let { "第 $it 季" },
                            sub.year.takeIf { it.isNotBlank() },
                        ).joinToString(" · ")
                        TvPosterCard(
                            title = sub.name,
                            subtitle = subLine,
                            imageUrl = sub.poster ?: sub.backdrop,
                            badge = badge,
                            onFocused = { onBackdropChanged(sub.backdrop?.takeIf { it.isNotBlank() } ?: sub.poster) },
                            onClick = { onSelectSubscription(sub) },
                        )
                    }
                }
            }
        }
    }
}

/**
 * Android TV 追剧日历（对标 Apple TV TVCalendarView）：
 * 顶部水平日期胶囊切换未来 30 天播出日程，下方展示当日剧集 / 电影海报墙。
 */
@Composable
fun TvCalendarScreen(
    repository: MoviePilotRepository,
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
) {
    var entries by remember { mutableStateOf<List<CalendarEntryDto>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var selectedDate by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(repository) {
        loading = true
        val start = LocalDate.now()
        entries = runCatching {
            repository.fetchSubscribeCalendar(start = start, end = start.plusDays(30))
        }.getOrDefault(emptyList())
        val dates = entries.map { it.airDate }.filter { it.isNotBlank() }.distinct().sorted()
        selectedDate = dates.firstOrNull()
        val first = entries.firstOrNull()
        onBackdropChanged(first?.poster)
        loading = false
    }

    val grouped = remember(entries) {
        entries.groupBy { it.airDate }.toSortedMap()
    }
    val dateKeys = remember(grouped) { grouped.keys.toList() }
    val activeEntries = remember(grouped, selectedDate) {
        if (selectedDate == null) entries else grouped[selectedDate].orEmpty()
    }

    Column(modifier = Modifier.fillMaxSize()) {
        if (dateKeys.isNotEmpty()) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = 52.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                item {
                    TvGlassPillButton(
                        text = "全部日程 (${entries.size})",
                        selected = selectedDate == null,
                        onClick = { selectedDate = null },
                    )
                }
                items(dateKeys, key = { it }) { date ->
                    val count = grouped[date]?.size ?: 0
                    TvGlassPillButton(
                        text = "$date ($count)",
                        selected = selectedDate == date,
                        onClick = { selectedDate = date },
                    )
                }
            }
        }

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.Accent)
                }
            }
            activeEntries.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("未来 30 天暂无播出日程", color = TvPalette.TextSecondary, fontSize = 16.sp)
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
                    items(activeEntries, key = { it.id }) { entry ->
                        val epBadge = buildString {
                            if (entry.season != null) append("S${entry.season}")
                            if (entry.episode != null) append("E${entry.episode}")
                        }.ifBlank { entry.airDate.takeLast(5) }
                        TvPosterCard(
                            title = entry.title,
                            subtitle = listOf(entry.airDate, entry.episodeTitle).filter { it.isNotBlank() }.joinToString(" · "),
                            imageUrl = entry.poster,
                            badge = epBadge,
                            onFocused = { onBackdropChanged(entry.poster) },
                            onClick = {
                                onOpenMedia(
                                    MediaCardItem(
                                        title = entry.title,
                                        year = entry.year,
                                        type = entry.type,
                                        posterPath = entry.poster,
                                        source = entry.source,
                                        tmdbId = entry.tmdbId,
                                        doubanId = entry.doubanId,
                                        mediaId = entry.mediaId,
                                        season = entry.season,
                                    ),
                                )
                            },
                        )
                    }
                }
            }
        }
    }
}
