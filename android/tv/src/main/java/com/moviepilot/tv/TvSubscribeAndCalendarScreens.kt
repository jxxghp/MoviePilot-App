package com.moviepilot.tv

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.moviepilot.rustbridge.CalendarEntryDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeItemDto
import com.moviepilot.rustbridge.SubscribeSort
import com.moviepilot.rustbridge.SubscribeSortMode
import kotlinx.coroutines.launch
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.format.DateTimeFormatter

/**
 * Android TV 精简订阅页（严格对标 Apple TV 04-subscribe）：
 * 顶部左：一体化玻璃分段胶囊（全部 / 电视剧 / 电影）；右：总订阅数与总进度 + 圆形刷新图标；
 * 下方 6 列无边框海报墙 + 底部极细紫色进度条，点击弹出宽幅带海报玻璃操作浮层。
 */
@Composable
fun TvSubscribeScreen(
    repository: MoviePilotRepository,
    cache: TvSessionTabCache? = null,
    refreshNonce: Int,
    onBackdropChanged: (String?) -> Unit,
    onDiscover: () -> Unit,
    onSelectSubscription: (SubscribeItemDto) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var filter by remember(cache) { mutableStateOf(cache?.subscribeFilter ?: "全部") }
    var items by remember(cache) { mutableStateOf(cache?.subscriptions.orEmpty()) }
    var loading by remember(cache) { mutableStateOf(cache?.subscriptions == null) }

    fun reload(force: Boolean = true) {
        loading = items.isEmpty()
        scope.launch {
            // 默认按添加时间倒序展示最新订阅，与 Web 端保持一致。
            val fetched = SubscribeSort.sort(
                runCatching { repository.fetchSubscriptions(forceRefresh = force) }.getOrDefault(emptyList()),
                SubscribeSortMode.DATE_DESC,
            )
            items = fetched
            cache?.subscriptions = fetched
            cache?.subscribeLoadedNonce = refreshNonce
            val first = fetched.firstOrNull()
            onBackdropChanged(first?.backdrop?.takeIf { it.isNotBlank() } ?: first?.poster)
            loading = false
        }
    }

    LaunchedEffect(repository, refreshNonce, cache) {
        val cachedSubs = cache?.subscriptions
        if (cachedSubs != null && cache.subscribeLoadedNonce == refreshNonce) {
            val sortedCached = SubscribeSort.sort(cachedSubs, SubscribeSortMode.DATE_DESC)
            items = sortedCached
            loading = false
            val first = sortedCached.firstOrNull()
            onBackdropChanged(first?.backdrop?.takeIf { it.isNotBlank() } ?: first?.poster)
        } else {
            reload(force = refreshNonce > 0 || cachedSubs == null)
        }
    }

    val filtered = remember(items, filter) {
        val matched = when (filter) {
            "电影" -> items.filter { it.type == "电影" }
            "电视剧" -> items.filter { it.type == "电视剧" }
            "音乐" -> items.filter { it.type == "音乐" }
            else -> items
        }
        SubscribeSort.sort(matched, SubscribeSortMode.DATE_DESC)
    }

    val totalEps = remember(items) { items.sumOf { it.totalEpisode.coerceAtLeast(0) } }
    val doneEps = remember(items) { items.sumOf { (it.totalEpisode - it.lackEpisode).coerceAtLeast(0) } }
    val overallPct = if (totalEps > 0) (doneEps * 100 / totalEps) else 0

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 48.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            TvSegmentedBar(
                items = listOf("全部", "电视剧", "电影", "音乐"),
                selected = filter,
                labelOf = { it },
                onSelect = {
                    filter = it
                    cache?.subscribeFilter = it
                },
            )

            TvGlassPillButton(text = "＋ 发现订阅", onClick = onDiscover)
            Spacer(Modifier.weight(1f))

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text("${items.size}", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Text("项订阅", color = TvPalette.TextMuted, fontSize = 12.5.sp)
                if (totalEps > 0) {
                    Text("·", color = TvPalette.TextMuted, fontSize = 13.sp)
                    Text("$overallPct%", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                    Text("($doneEps/$totalEps 集)", color = TvPalette.TextMuted, fontSize = 12.5.sp)
                }
                var refreshFocused by remember { mutableStateOf(false) }
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(if (refreshFocused) Color.White else TvPalette.GlassCapsule)
                        .border(0.8.dp, if (refreshFocused) Color.White else TvPalette.Hairline, CircleShape)
                        .onFocusChanged { refreshFocused = it.isFocused }
                        .clickable { reload() },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Rounded.Refresh,
                        contentDescription = "刷新",
                        tint = if (refreshFocused) TvPalette.PrimaryInk else TvPalette.TextPrimary,
                        modifier = Modifier.size(16.dp),
                    )
                }
            }
        }

        when {
            loading && items.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.PrimaryFill)
                }
            }
            filtered.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("暂无订阅内容，可通过右上角「搜索」添加想追的影片或剧集。", color = TvPalette.TextSecondary, fontSize = 15.sp)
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
                    items(filtered, key = { it.id }) { sub ->
                        val frac = if (sub.totalEpisode > 0) {
                            (sub.totalEpisode - sub.lackEpisode).coerceAtLeast(0).toFloat() / sub.totalEpisode
                        } else null
                        val epText = if (sub.totalEpisode > 0) {
                            "${(sub.totalEpisode - sub.lackEpisode).coerceAtLeast(0)}/${sub.totalEpisode} 集"
                        } else sub.type
                        val subLine = listOfNotNull(
                            sub.year.takeIf { it.isNotBlank() },
                            sub.season?.let { "第 $it 季" },
                            epText.takeIf { it.isNotBlank() },
                        ).joinToString(" · ")
                        TvPosterCard(
                            title = sub.name,
                            subtitle = subLine,
                            imageUrl = sub.poster ?: sub.backdrop,
                            badge = if (sub.vote > 0.0) "★ ${"%.1f".format(sub.vote)}" else "",
                            bottomProgressFraction = frac,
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
 * Android TV 追剧日历（严格对标 Apple TV 07-calendar）：
 * 顶部月份标题 + 7 天一体化光学玻璃周历条（选中日莹白高亮 + 紫色排期圆点）+ 下方 2 列横版玻璃排期卡片。
 */
@Composable
fun TvCalendarScreen(
    repository: MoviePilotRepository,
    cache: TvSessionTabCache? = null,
    onBackdropChanged: (String?) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
) {
    val today = remember { LocalDate.now() }
    var weekOffset by remember { mutableStateOf(0) }
    var selectedDate by remember { mutableStateOf(today) }
    var entries by remember(cache, weekOffset) { mutableStateOf(cache?.calendarByWeek?.get(weekOffset).orEmpty()) }
    var loading by remember(cache, weekOffset) { mutableStateOf(cache?.calendarByWeek?.containsKey(weekOffset) != true) }

    val weekDays = remember(weekOffset) {
        val start = today.plusDays(weekOffset.toLong() * 7L)
        (0..6).map { start.plusDays(it.toLong()) }
    }

    LaunchedEffect(repository, weekOffset, cache) {
        val cachedWeek = cache?.calendarByWeek?.get(weekOffset)
        if (cachedWeek != null) {
            entries = cachedWeek
            loading = false
            onBackdropChanged(cachedWeek.firstOrNull()?.poster)
            return@LaunchedEffect
        }
        loading = true
        val fetched = runCatching {
            repository.fetchSubscribeCalendar(start = weekDays.first(), end = weekDays.last())
        }.getOrDefault(emptyList())
        entries = fetched
        cache?.calendarByWeek?.put(weekOffset, fetched)
        val first = fetched.firstOrNull()
        onBackdropChanged(first?.poster)
        loading = false
    }

    val fmtIso = remember { DateTimeFormatter.ISO_LOCAL_DATE }
    val grouped = remember(entries) { entries.groupBy { it.airDate } }
    val activeKey = selectedDate.format(fmtIso)
    val activeEntries = remember(grouped, activeKey) { grouped[activeKey].orEmpty() }
    val weekTotal = remember(weekDays, grouped) {
        weekDays.sumOf { grouped[it.format(fmtIso)]?.size ?: 0 }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 48.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        // 顶部月份标题 + 周切换胶囊
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text(
                    text = "${selectedDate.year} 年 ${selectedDate.monthValue} 月",
                    color = Color.White,
                    fontSize = 26.sp,
                    fontWeight = FontWeight.Bold,
                )
                Text(
                    text = "本周 $weekTotal 条播出排期",
                    color = TvPalette.TextMuted,
                    fontSize = 13.sp,
                    modifier = Modifier.padding(bottom = 4.dp),
                )
            }
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(TvPalette.GlassCapsule)
                    .border(0.8.dp, TvPalette.Hairline, CircleShape)
                    .padding(horizontal = 4.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                TvCalendarWeekChip("‹ 上一周", selected = false) {
                    weekOffset--
                    selectedDate = today.plusDays(weekOffset.toLong() * 7L)
                }
                TvCalendarWeekChip("回到今天", selected = weekOffset == 0) {
                    weekOffset = 0
                    selectedDate = today
                }
                TvCalendarWeekChip("下一周 ›", selected = false) {
                    weekOffset++
                    selectedDate = today.plusDays(weekOffset.toLong() * 7L)
                }
            }
        }

        // 7 天一体化光学玻璃周历条（对标 Apple TV）
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(Color(0x52181A22))
                .border(0.8.dp, TvPalette.Hairline, RoundedCornerShape(22.dp))
                .padding(8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            weekDays.forEach { day ->
                val iso = day.format(fmtIso)
                val count = grouped[iso]?.size ?: 0
                val isSelected = day == selectedDate
                var focused by remember { mutableStateOf(false) }
                val bg = when {
                    focused -> Color.White
                    isSelected -> TvPalette.PrimaryFill
                    else -> Color(0x14FFFFFF)
                }
                val titleColor = if (focused || isSelected) TvPalette.PrimaryInk else Color.White
                val subColor = if (focused || isSelected) TvPalette.PrimaryInk.copy(alpha = 0.65f) else TvPalette.TextMuted
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(16.dp))
                        .background(bg)
                        .border(0.7.dp, if (isSelected || focused) Color.White else Color(0x14FFFFFF), RoundedCornerShape(16.dp))
                        .onFocusChanged { focused = it.isFocused }
                        .clickable { selectedDate = day }
                        .padding(vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(chineseWeekday(day.dayOfWeek), color = subColor, fontSize = 11.5.sp)
                    Text("${day.dayOfMonth}", color = titleColor, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        if (count > 0) {
                            Box(modifier = Modifier.size(5.dp).clip(CircleShape).background(TvPalette.Accent))
                            Text("$count 项", color = subColor, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                        } else {
                            Text("—", color = subColor.copy(alpha = 0.5f), fontSize = 11.sp)
                        }
                    }
                }
            }
        }

        Text(
            text = "${selectedDate.monthValue} 月 ${selectedDate.dayOfMonth} 日更新",
            color = TvPalette.TextPrimary,
            fontSize = 17.sp,
            fontWeight = FontWeight.Bold,
        )

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = TvPalette.PrimaryFill)
                }
            }
            activeEntries.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("当日暂无剧集或电影更新排期", color = TvPalette.TextMuted, fontSize = 14.5.sp)
                }
            }
            else -> {
                // 2 列横版光学玻璃排期卡片（对标 Apple TV 07-calendar）
                LazyVerticalGrid(
                    columns = GridCells.Fixed(2),
                    contentPadding = PaddingValues(bottom = 32.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    items(activeEntries, key = { it.id }) { entry ->
                        TvCalendarHorizontalCard(
                            entry = entry,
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

@Composable
private fun TvCalendarWeekChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val bg = when {
        focused -> Color.White
        selected -> Color(0x34FFFFFF)
        else -> Color.Transparent
    }
    val fg = if (focused) TvPalette.PrimaryInk else if (selected) Color.White else TvPalette.TextSecondary
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(bg)
            .onFocusChanged { focused = it.isFocused }
            .clickable(onClick = onClick)
            .padding(horizontal = 13.dp, vertical = 6.dp),
    ) {
        Text(label, color = fg, fontSize = 12.5.sp, fontWeight = if (selected || focused) FontWeight.SemiBold else FontWeight.Medium)
    }
}

@Composable
private fun TvCalendarHorizontalCard(
    entry: CalendarEntryDto,
    onFocused: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(18.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (focused) Color(0x2EFFFFFF) else Color(0x9913151E))
            .border(
                width = if (focused) 1.5.dp else 0.8.dp,
                color = if (focused) Color.White else TvPalette.Hairline,
                shape = shape,
            )
            .onFocusChanged {
                focused = it.isFocused
                if (it.isFocused) onFocused()
            }
            .clickable(onClick = onClick)
            .padding(14.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AsyncImage(
            model = entry.poster,
            contentDescription = entry.title,
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .width(56.dp)
                .aspectRatio(2f / 3f)
                .clip(RoundedCornerShape(10.dp))
                .background(TvPalette.DeepSurface),
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = listOf(entry.airDate, entry.type).filter { it.isNotBlank() }.joinToString(" · "),
                color = TvPalette.TextMuted,
                fontSize = 11.5.sp,
            )
            Text(
                text = entry.title,
                color = Color.White,
                fontSize = 16.5.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val epDesc = listOfNotNull(
                entry.season?.let { "第 $it 季" },
                entry.episode?.let { "第 $it 集" },
                entry.episodeTitle.takeIf { it.isNotBlank() },
            ).joinToString(" · ")
            if (epDesc.isNotBlank()) {
                Text(
                    text = epDesc,
                    color = TvPalette.TextSecondary,
                    fontSize = 12.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

private fun chineseWeekday(dow: DayOfWeek): String = when (dow) {
    DayOfWeek.MONDAY -> "周一"
    DayOfWeek.TUESDAY -> "周二"
    DayOfWeek.WEDNESDAY -> "周三"
    DayOfWeek.THURSDAY -> "周四"
    DayOfWeek.FRIDAY -> "周五"
    DayOfWeek.SATURDAY -> "周六"
    DayOfWeek.SUNDAY -> "周日"
}
