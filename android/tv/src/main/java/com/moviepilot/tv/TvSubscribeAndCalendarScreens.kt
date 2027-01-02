package com.moviepilot.tv

import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.BookmarkAdd
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import android.widget.Toast
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.PopularSubscriptionFilters
import com.moviepilot.rustbridge.SessionState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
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
import com.moviepilot.rustbridge.SubscribeOrderMerger
import com.moviepilot.rustbridge.SubscribeSort
import com.moviepilot.rustbridge.SubscribeSortMode
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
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
    onOpenMedia: ((MediaCardItem) -> Unit)? = null,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val gridState = rememberLazyGridState()
    val pageSize = 24
    var showPopularWall by remember { mutableStateOf(false) }
    var popularType by remember { mutableStateOf("电视剧") }
    var popularItems by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var popularLoading by remember { mutableStateOf(false) }
    var pendingPopularCard by remember { mutableStateOf<MediaCardItem?>(null) }
    var filter by remember(cache) { mutableStateOf(cache?.subscribeFilter ?: "全部") }
    var sortMode by remember { mutableStateOf(SubscribeSortMode.DATE_DESC) }
    var searchKeyword by remember { mutableStateOf("") }
    var committedKeyword by remember { mutableStateOf("") }
    var showSearchDialog by remember { mutableStateOf(false) }
    var searchDraft by remember { mutableStateOf("") }
    var items by remember(cache) { mutableStateOf<List<SubscribeItemDto>>(emptyList()) }
    var totalCount by remember { mutableIntStateOf(0) }
    var currentPage by remember { mutableIntStateOf(1) }
    var hasMore by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var loadingMore by remember { mutableStateOf(false) }
    var loadMoreFailed by remember { mutableStateOf(false) }
    var queryGeneration by remember { mutableIntStateOf(0) }
    var isBatchMode by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<Int>>(emptySet()) }
    var isBatchMutating by remember { mutableStateOf(false) }
    var confirmBatchDelete by remember { mutableStateOf(false) }
    var isSortMode by remember { mutableStateOf(false) }
    var customOrderIds by remember { mutableStateOf<List<Int>>(emptyList()) }
    var isSavingOrder by remember { mutableStateOf(false) }

    val serverTypeParam = when (filter) {
        "电影", "电视剧", "音乐" -> filter
        else -> null
    }
    val allowsLackEpisode = filter == "全部" || filter == "电视剧"
    val availableSorts = remember(allowsLackEpisode) { SubscribeSort.availableOptions(allowsLackEpisode) }
    val effectiveSort = remember(sortMode, allowsLackEpisode) { SubscribeSort.normalizeMode(sortMode, allowsLackEpisode) }
    val canEnterSortMode = serverTypeParam != null && committedKeyword.isEmpty() && !isBatchMode

    suspend fun loadPage(reset: Boolean) {
        val targetPage = if (reset) 1 else currentPage + 1
        if (!reset && (loading || loadingMore || !hasMore)) return
        val gen = if (reset) ++queryGeneration else queryGeneration
        if (reset) {
            loading = true
            loadingMore = false
            loadMoreFailed = false
            hasMore = false
            currentPage = 1
        } else {
            loadingMore = true
            loadMoreFailed = false
        }
        val result = runCatching {
            repository.fetchSubscriptionsPage(
                page = targetPage,
                count = pageSize,
                type = serverTypeParam,
                keyword = committedKeyword,
                sortMode = effectiveSort,
                customOrderIds = customOrderIds,
            )
        }.getOrNull()
        if (gen != queryGeneration) return
        if (reset) loading = false else loadingMore = false
        if (result == null) {
            if (!reset) loadMoreFailed = true
            return
        }
        items = if (reset) {
            result.items
        } else {
            val seen = items.map { it.id }.toHashSet()
            items + result.items.filter { seen.add(it.id) }
        }
        currentPage = targetPage
        totalCount = result.total
        hasMore = result.hasMore && result.items.isNotEmpty()
        cache?.subscriptions = items
        cache?.subscribeLoadedNonce = refreshNonce
        if (reset) {
            val first = items.firstOrNull()
            onBackdropChanged(first?.backdrop?.takeIf { it.isNotBlank() } ?: first?.poster)
        }
    }

    fun moveItem(index: Int, offset: Int) {
        val target = index + offset
        val key = SubscribeOrderMerger.configKey(serverTypeParam) ?: return
        if (isSavingOrder || index !in items.indices || target !in items.indices) return
        val previous = items
        val previousOrder = customOrderIds
        val updated = items.toMutableList().apply {
            val moved = removeAt(index)
            add(target, moved)
        }
        val merged = SubscribeOrderMerger.merge(updated.map { it.id }, customOrderIds)
        items = updated
        customOrderIds = merged
        isSavingOrder = true
        scope.launch {
            try {
                val ok = repository.saveUserConfigOrder(key, merged)
                if (!ok) {
                    items = previous
                    customOrderIds = previousOrder
                }
            } finally {
                isSavingOrder = false
            }
        }
    }

    fun runBatchStatus(state: String) {
        val targets = selectedIds.toList()
        if (targets.isEmpty() || isBatchMutating) return
        isBatchMutating = true
        scope.launch {
            try {
                for (id in targets) {
                    runCatching { repository.toggleSubscriptionState(id, state) }
                }
                isBatchMode = false
                selectedIds = emptySet()
                loadPage(reset = true)
            } finally {
                isBatchMutating = false
            }
        }
    }

    fun runBatchDelete() {
        val targets = selectedIds.toList()
        if (targets.isEmpty() || isBatchMutating) return
        isBatchMutating = true
        scope.launch {
            try {
                for (id in targets) {
                    runCatching { repository.deleteSubscription(id) }
                }
                isBatchMode = false
                selectedIds = emptySet()
                loadPage(reset = true)
            } finally {
                isBatchMutating = false
            }
        }
    }

    LaunchedEffect(searchKeyword) {
        val trimmed = searchKeyword.trim()
        if (trimmed == committedKeyword) return@LaunchedEffect
        if (trimmed.isNotEmpty()) delay(280L)
        committedKeyword = trimmed
    }

    LaunchedEffect(repository, refreshNonce, filter, effectiveSort, committedKeyword) {
        if (!canEnterSortMode) isSortMode = false
        selectedIds = emptySet()
        loadPage(reset = true)
    }

    // 监听滚动到底部或大屏首屏未满状态，数据充足时自动续载下一页直至满屏。
    LaunchedEffect(gridState, queryGeneration, hasMore) {
        snapshotFlow {
            val layout = gridState.layoutInfo
            val lastVisible = layout.visibleItemsInfo.lastOrNull()?.index ?: -1
            val totalVisible = layout.totalItemsCount
            val shouldLoad = !loading && !loadingMore && !loadMoreFailed && hasMore &&
                items.isNotEmpty() && totalVisible >= items.size &&
                (!gridState.canScrollForward || lastVisible >= totalVisible - 12)
            if (shouldLoad) currentPage + 1 else -1
        }.distinctUntilChanged().collect { nextPage ->
            if (nextPage > 1) loadPage(reset = false)
        }
    }

    val filtered = items

    BackHandler(enabled = showPopularWall && pendingPopularCard == null) {
        showPopularWall = false
    }

    LaunchedEffect(showPopularWall, popularType, repository) {
        if (!showPopularWall) return@LaunchedEffect
        popularLoading = true
        val auth = repository.session.value as? SessionState.Authenticated
        val loaded = if (auth != null) {
            repository.fetchSubscribePopular(
                type = popularType,
                page = 1,
                filters = PopularSubscriptionFilters(),
                owner = auth,
            ).getOrNull()?.items.orEmpty()
        } else {
            emptyList()
        }.ifEmpty {
            val fallbackType = if (popularType == "电影") "tmdb_movies" else "tmdb_tvs"
            runCatching { repository.fetchExplore(fallbackType, 1) }.getOrDefault(emptyList())
        }
        popularItems = loaded
        popularLoading = false
        val first = loaded.firstOrNull()
        onBackdropChanged(first?.backdropPath?.takeIf { it.isNotBlank() } ?: first?.posterPath)
    }

    if (showPopularWall) {
        val popularBackFocus = remember { FocusRequester() }
        LaunchedEffect(Unit) {
            androidx.compose.runtime.withFrameNanos { }
            runCatching { popularBackFocus.requestFocus() }
        }
        Box(modifier = Modifier.fillMaxSize()) {
            Column(modifier = Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 48.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    TvGlassPillButton(
                        text = moviePilotText("返回"),
                        icon = Icons.AutoMirrored.Rounded.ArrowBack,
                        modifier = Modifier.focusRequester(popularBackFocus),
                        onClick = { showPopularWall = false },
                    )
                    Text(moviePilotText("发现订阅"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                    TvSegmentedBar(
                        items = listOf("电视剧", "电影"),
                        selected = popularType,
                        labelOf = { it },
                        onSelect = { popularType = it },
                    )
                    Spacer(Modifier.weight(1f))
                    TvGlassPillButton(
                        text = moviePilotText("搜索"),
                        icon = Icons.Rounded.Search,
                        onClick = onDiscover,
                    )
                }

                when {
                    popularLoading && popularItems.isEmpty() -> {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = TvPalette.PrimaryFill)
                        }
                    }
                    popularItems.isEmpty() -> {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(14.dp),
                            ) {
                                Text("暂无热门订阅推荐，可尝试按片名搜索。", color = TvPalette.TextSecondary, fontSize = 15.sp)
                                TvGlassPillButton(
                                    text = "前往搜索",
                                    icon = Icons.Rounded.Search,
                                    primary = true,
                                    onClick = onDiscover,
                                )
                            }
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
                            items(popularItems, key = { "pop_${it.resolvedId}_${it.title}_${it.year}" }) { card ->
                                val badgeText = when {
                                    card.popularityCount > 0 -> "${card.popularityCount} 订阅"
                                    card.voteAverage > 0.0 -> "★ ${"%.1f".format(card.voteAverage)}"
                                    else -> ""
                                }
                                TvPosterCard(
                                    title = card.title,
                                    subtitle = card.year.ifBlank { card.type },
                                    imageUrl = card.posterPath ?: card.backdropPath,
                                    badge = badgeText,
                                    onFocused = { onBackdropChanged(card.backdropPath?.takeIf { it.isNotBlank() } ?: card.posterPath) },
                                    onClick = { pendingPopularCard = card },
                                )
                            }
                        }
                    }
                }
            }

            val selectedCard = pendingPopularCard
            if (selectedCard != null) {
                val cardSub = listOf(
                    selectedCard.type,
                    selectedCard.year,
                    if (selectedCard.voteAverage > 0.0) "★ ${"%.1f".format(selectedCard.voteAverage)}" else "",
                ).filter { it.isNotBlank() }.joinToString(" · ")
                TvActionSheetDialog(
                    title = selectedCard.title,
                    subtitle = cardSub,
                    posterUrl = selectedCard.posterPath ?: selectedCard.backdropPath,
                    onDismiss = { pendingPopularCard = null },
                    actions = buildList {
                        add(
                            TvSheetAction(
                                label = moviePilotText("添加订阅"),
                                icon = Icons.Rounded.BookmarkAdd,
                                primary = true,
                                onClick = {
                                    scope.launch {
                                        val draft = SubscribeItemDto(
                                            name = selectedCard.title,
                                            year = selectedCard.year,
                                            type = selectedCard.type.ifBlank { popularType },
                                            season = selectedCard.season,
                                            poster = selectedCard.posterPath,
                                            backdrop = selectedCard.backdropPath,
                                            mediaSource = selectedCard.source,
                                            mediaId = selectedCard.tmdbId?.toString()
                                                ?: selectedCard.doubanId
                                                ?: selectedCard.mediaId.orEmpty(),
                                        )
                                        val (ok, msg, _) = repository.createQuickSubscription(draft)
                                        Toast.makeText(
                                            context,
                                            msg.ifBlank { if (ok) "已添加「${selectedCard.title}」订阅" else "添加订阅失败" },
                                            Toast.LENGTH_SHORT,
                                        ).show()
                                        if (ok) loadPage(reset = true)
                                    }
                                },
                            ),
                        )
                        if (onOpenMedia != null) {
                            add(
                                TvSheetAction(
                                    label = "查看影片详情",
                                    icon = Icons.Rounded.Info,
                                    onClick = { onOpenMedia(selectedCard) },
                                ),
                            )
                        }
                    },
                )
            }
        }
        return
    }

    Column(modifier = Modifier.fillMaxSize()) {
        // 第一行：分类分段胶囊 + 搜索框 + 计数与刷新（确保 1080p 960dp 宽屏下任何按钮均不溢出裁剪）
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 48.dp, vertical = 4.dp),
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

            TvGlassPillButton(
                text = if (searchKeyword.isBlank()) "搜索订阅" else "搜索：$searchKeyword",
                icon = Icons.Rounded.Search,
                selected = searchKeyword.isNotBlank(),
                onClick = {
                    searchDraft = searchKeyword
                    showSearchDialog = true
                },
            )
            if (searchKeyword.isNotBlank()) {
                TvGlassPillButton(
                    text = "清除筛选",
                    onClick = { searchKeyword = "" },
                )
            }

            Spacer(Modifier.weight(1f))

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text("${if (totalCount > 0) totalCount else items.size}", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Text("项", color = TvPalette.TextMuted, fontSize = 12.5.sp)
                var refreshFocused by remember { mutableStateOf(false) }
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(if (refreshFocused) Color.White else TvPalette.GlassCapsule)
                        .border(0.8.dp, if (refreshFocused) Color.White else TvPalette.Hairline, CircleShape)
                        .onFocusChanged { refreshFocused = it.isFocused }
                        .clickable { scope.launch { loadPage(reset = true) } },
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

        // 第二行：排序 / 自定义排序模式 / 多选 / 发现订阅操作栏
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 48.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            TvGlassPillButton(
                text = "排序 · ${effectiveSort.label}",
                onClick = {
                    val idx = ((availableSorts.indexOf(effectiveSort).coerceAtLeast(0)) + 1) % availableSorts.size
                    sortMode = availableSorts[idx]
                    if (sortMode != SubscribeSortMode.CUSTOM) isSortMode = false
                },
            )

            if (canEnterSortMode || isSortMode) {
                TvGlassPillButton(
                    text = if (isSortMode) "完成排序" else "排序模式",
                    onClick = {
                        if (isSortMode) {
                            isSortMode = false
                        } else {
                            isBatchMode = false
                            selectedIds = emptySet()
                            sortMode = SubscribeSortMode.CUSTOM
                            isSortMode = true
                            val key = SubscribeOrderMerger.configKey(serverTypeParam)
                            if (key != null) {
                                scope.launch { customOrderIds = repository.fetchUserConfigOrder(key) }
                            }
                        }
                    },
                )
            }

            TvGlassPillButton(
                text = if (isBatchMode) "退出多选" else "多选",
                onClick = {
                    if (isBatchMode) {
                        isBatchMode = false
                        selectedIds = emptySet()
                    } else {
                        isSortMode = false
                        isBatchMode = true
                    }
                },
            )

            TvGlassPillButton(text = "＋ ${moviePilotText("发现订阅")}", onClick = { showPopularWall = true })
        }

        if (isBatchMode) {
            val loadedIds = filtered.map { it.id }.toSet()
            val allSelected = loadedIds.isNotEmpty() && selectedIds.containsAll(loadedIds)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 48.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text("已选 ${selectedIds.size} / ${filtered.size}", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.weight(1f))
                TvGlassPillButton(
                    text = if (allSelected) "取消全选" else "全选当前",
                    enabled = filtered.isNotEmpty() && !isBatchMutating,
                    onClick = { selectedIds = if (allSelected) selectedIds - loadedIds else selectedIds + loadedIds },
                )
                TvGlassPillButton(
                    text = "批量启用",
                    enabled = selectedIds.isNotEmpty() && !isBatchMutating,
                    onClick = { runBatchStatus("R") },
                )
                TvGlassPillButton(
                    text = "批量暂停",
                    enabled = selectedIds.isNotEmpty() && !isBatchMutating,
                    onClick = { runBatchStatus("S") },
                )
                TvGlassPillButton(
                    text = "批量取消订阅",
                    enabled = selectedIds.isNotEmpty() && !isBatchMutating,
                    onClick = { confirmBatchDelete = true },
                )
            }
        } else if (isSortMode) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 48.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    if (isSavingOrder) "正在保存自定义排序…" else "排序模式：使用卡片下方「前移 / 后移」调整顺序并自动保存",
                    color = TvPalette.TextSecondary,
                    fontSize = 13.sp,
                )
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
                    state = gridState,
                    columns = GridCells.Fixed(6),
                    contentPadding = PaddingValues(horizontal = 48.dp, vertical = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalArrangement = Arrangement.spacedBy(22.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    itemsIndexed(filtered, key = { _, it -> it.id }) { index, sub ->
                        val isSelected = sub.id in selectedIds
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
                        val badge = when {
                            isBatchMode -> if (isSelected) "已选" else "选择"
                            isSortMode -> "#${index + 1}"
                            sub.vote > 0.0 -> "★ ${"%.1f".format(sub.vote)}"
                            else -> ""
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            TvPosterCard(
                                title = sub.name,
                                subtitle = subLine,
                                imageUrl = sub.poster ?: sub.backdrop,
                                badge = badge,
                                bottomProgressFraction = frac,
                                onFocused = { onBackdropChanged(sub.backdrop?.takeIf { it.isNotBlank() } ?: sub.poster) },
                                onClick = {
                                    if (isBatchMode) {
                                        selectedIds = if (isSelected) selectedIds - sub.id else selectedIds + sub.id
                                    } else if (!isSortMode) {
                                        onSelectSubscription(sub)
                                    }
                                },
                            )
                            if (isSortMode) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    TvGlassPillButton(
                                        text = "前移",
                                        enabled = index > 0 && !isSavingOrder,
                                        onClick = { moveItem(index, -1) },
                                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
                                        centerContent = true,
                                        modifier = Modifier.weight(1f),
                                    )
                                    TvGlassPillButton(
                                        text = "后移",
                                        enabled = index + 1 < filtered.size && !isSavingOrder,
                                        onClick = { moveItem(index, 1) },
                                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
                                        centerContent = true,
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }
                        }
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
                    } else if (loadMoreFailed && hasMore) {
                        item(span = { GridItemSpan(maxLineSpan) }) {
                            Box(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                TvGlassPillButton(
                                    text = "加载失败，重试下一页",
                                    onClick = { scope.launch { loadPage(reset = false) } },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showSearchDialog) {
        Dialog(
            onDismissRequest = { showSearchDialog = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color(0xB804060C)),
                contentAlignment = Alignment.Center,
            ) {
                TvGlassPanel(
                    modifier = Modifier.width(460.dp),
                    contentPadding = PaddingValues(26.dp),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Text("筛选订阅", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                        OutlinedTextField(
                            value = searchDraft,
                            onValueChange = { searchDraft = it },
                            label = { Text("输入片名关键字") },
                            singleLine = true,
                            colors = OutlinedTextFieldDefaults.colors(
                                focusedTextColor = Color.White,
                                unfocusedTextColor = TvPalette.TextPrimary,
                                focusedBorderColor = TvPalette.PrimaryFill,
                                unfocusedBorderColor = TvPalette.Hairline,
                                focusedLabelColor = TvPalette.TextPrimary,
                                unfocusedLabelColor = TvPalette.TextSecondary,
                            ),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            TvGlassPillButton(
                                text = "清空",
                                onClick = {
                                    searchDraft = ""
                                    searchKeyword = ""
                                    showSearchDialog = false
                                },
                                modifier = Modifier.weight(1f),
                            )
                            TvGlassPillButton(
                                text = "确定",
                                primary = true,
                                onClick = {
                                    searchKeyword = searchDraft.trim()
                                    showSearchDialog = false
                                },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }
        }
    }

    if (confirmBatchDelete) {
        AlertDialog(
            onDismissRequest = { confirmBatchDelete = false },
            title = { Text("批量取消订阅（${selectedIds.size}）") },
            text = { Text("确认取消选中的 ${selectedIds.size} 项订阅吗？已入库影片不会被删除。") },
            dismissButton = {
                TextButton(onClick = { confirmBatchDelete = false }) { Text("取消") }
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmBatchDelete = false
                    runBatchDelete()
                }) { Text("确认删除") }
            },
        )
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
                    isSelected -> TvPalette.Accent.copy(alpha = 0.28f)
                    else -> Color(0x14FFFFFF)
                }
                val borderColor = when {
                    focused -> Color.White
                    isSelected -> TvPalette.Accent.copy(alpha = 0.85f)
                    else -> Color(0x14FFFFFF)
                }
                val titleColor = if (focused) TvPalette.PrimaryInk else Color.White
                val subColor = when {
                    focused -> TvPalette.PrimaryInk.copy(alpha = 0.72f)
                    isSelected -> TvPalette.TextPrimary
                    else -> TvPalette.TextMuted
                }
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(16.dp))
                        .background(bg)
                        .border(if (focused || isSelected) 1.4.dp else 0.7.dp, borderColor, RoundedCornerShape(16.dp))
                        .onFocusChanged { focused = it.isFocused }
                        .clickable { selectedDate = day }
                        .padding(vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(chineseWeekday(day.dayOfWeek), color = subColor, fontSize = 12.5.sp)
                    Text("${day.dayOfMonth}", color = titleColor, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        if (count > 0) {
                            Box(modifier = Modifier.size(5.dp).clip(CircleShape).background(if (focused) TvPalette.Accent else Color.White))
                            Text("$count 项", color = subColor, fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
                        } else {
                            Text("—", color = subColor.copy(alpha = 0.55f), fontSize = 12.5.sp)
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
            .tvTrackFocus()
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
                fontSize = 12.5.sp,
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
