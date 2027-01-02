package com.moviepilot.feature.subscribe

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.FilterList
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.OpenInBrowser
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.SwapVert
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.SheetValue
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.rememberModalBottomSheetState
import com.moviepilot.rustbridge.SubscribeOrderMerger
import com.moviepilot.rustbridge.SubscribeTypeCountsDto
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicGlassCapsule
import com.moviepilot.designsystem.CinematicGlassSurface
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.NativeFormSearchBar
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormMultilineRow
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeInlineChipRowSkeleton
import com.moviepilot.designsystem.NativeNetworkEntityLogo
import com.moviepilot.designsystem.NativePosterCard
import com.moviepilot.designsystem.NativePosterGridSkeleton
import com.moviepilot.designsystem.NativeSegmentedControl
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.rustbridge.CalendarEntryDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.PopularSubscriptionFilters
import com.moviepilot.rustbridge.PopularSubscriptionSort
import com.moviepilot.rustbridge.RustCoreBridge
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SubscribeCommunityShare
import com.moviepilot.rustbridge.SubscribeDownloadFileDto
import com.moviepilot.rustbridge.SubscribeEpisodeFileGroupDto
import com.moviepilot.rustbridge.SubscribeFilesInfoDto
import com.moviepilot.rustbridge.SubscribeItemDto
import com.moviepilot.rustbridge.SubscribeSort
import com.moviepilot.rustbridge.SubscribeSortMode
import com.moviepilot.rustbridge.SubscribeLibraryFileDto
import com.moviepilot.rustbridge.StorageConfigDto
import com.moviepilot.rustbridge.StorageIdentity
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.key
import com.moviepilot.designsystem.rememberForegroundRevision
import com.moviepilot.designsystem.rememberIsResumed
import com.moviepilot.designsystem.rememberReduceMotionEnabled
import com.moviepilot.rustbridge.InvalidatedContentKind
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.format.DateTimeFormatter

/** 服务端通知涉及的订阅内容域，订阅页与追剧日历共用同一失效标记。 */
private val SUBSCRIPTION_INVALIDATIONS = setOf(InvalidatedContentKind.Subscriptions, InvalidatedContentKind.Library)

/** 订阅列表超过该时长未成功读取，回到前台时静默补拉。 */
private const val SUBSCRIPTIONS_STALE_MS = 5 * 60_000L
/** subscriptions 页面在内容失效登记表中的消费方标识。 */
private const val SUBSCRIPTIONS_CONTENT_CONSUMER = "subscriptions"


/**
 * Android Material 3 我的订阅页面：
 * - `HorizontalPager` 支持左右手势在「全部 / 电影 / 电视剧 / 音乐」分类间丝滑切换 + 原生下拉刷新；
 * - 卡片展示上映/播出时间，所有操作通过长按菜单进入；暂停/恢复仍支持 Snackbar「撤销」；
 * - 删除操作使用 Material 3 `AlertDialog` 确认。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun SubscriptionsScreen(
    repository: MoviePilotRepository,
    initialCategory: String? = null,
    onBack: (() -> Unit)? = null,
    onOpenCalendar: () -> Unit,
    onOpenCommunity: () -> Unit,
    onOpenSubscribeHistory: (initialType: String) -> Unit = {},
    onOpenMedia: (MediaCardItem) -> Unit = {},
    onPlayMedia: ((MediaPlaybackRequest) -> Unit)? = null,
    onOpenServerItem: ((itemId: String, server: String, fallbackTitle: String) -> Unit)? = null,
    scrollToTopNonce: Int = 0,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val haptic = LocalHapticFeedback.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val listState = rememberLazyListState()
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    val session by key(repository) { repository.session.collectAsState() }

    val filterKeys = remember(musicFeatureEnabled) { listOf("all", "movie", "tv", "music").filter { musicFeatureEnabled || it != "music" } }
    var selectedCategory by rememberSaveable(initialCategory) {
        mutableStateOf(if (initialCategory in filterKeys) initialCategory!! else "all")
    }

    val initialCached = remember { repository.cachedSubscriptions }
    val initialCachedAtMs = remember { repository.cachedSubscriptionsAtMs }
    val foregroundRevision = rememberForegroundRevision()
    val isResumed = rememberIsResumed()
    val reduceMotion = rememberReduceMotionEnabled()
    val cardCols = AdaptiveDeviceLayout.cardGridColumns()
    val pageSize = 20
    var items by remember { mutableStateOf<List<SubscribeItemDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var isLoadingMore by remember { mutableStateOf(false) }
    var loadMoreError by remember { mutableStateOf<String?>(null) }
    var isRefreshing by remember { mutableStateOf(false) }

    LaunchedEffect(scrollToTopNonce) {
        if (scrollToTopNonce > 0) {
            if (reduceMotion) listState.scrollToItem(0) else listState.animateScrollToItem(0)
        }
    }
    var currentPage by remember { mutableIntStateOf(1) }
    var hasMore by remember { mutableStateOf(false) }
    var totalMatchedCount by remember { mutableIntStateOf(0) }
    var typeCounts by remember { mutableStateOf(SubscribeTypeCountsDto()) }
    var queryGeneration by remember { mutableIntStateOf(0) }
    var lastLoadedAtMs by remember { mutableLongStateOf(initialCachedAtMs) }
    var isAutoReloading by remember { mutableStateOf(false) }

    var filterKeyword by rememberSaveable { mutableStateOf("") }
    var committedKeyword by rememberSaveable { mutableStateOf("") }
    var statusFilter by rememberSaveable { mutableStateOf("all") }
    var sortModeName by rememberSaveable { mutableStateOf(SubscribeSortMode.DATE_DESC.name) }
    var sortMenuExpanded by remember { mutableStateOf(false) }
    var isBatchMode by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<Int>>(emptySet()) }
    var isBatchMutating by remember { mutableStateOf(false) }
    var confirmBatchDelete by remember { mutableStateOf(false) }
    var isSortMode by remember { mutableStateOf(false) }
    var customOrderIds by remember { mutableStateOf<List<Int>>(emptyList()) }
    var isSavingOrder by remember { mutableStateOf(false) }

    val allowsLackEpisodeSort = selectedCategory == "all" || selectedCategory == "tv"
    val rawSortMode = remember(sortModeName) {
        runCatching { SubscribeSortMode.valueOf(sortModeName) }.getOrDefault(SubscribeSortMode.DATE_DESC)
    }
    val availableSortOptions = remember(allowsLackEpisodeSort) {
        SubscribeSort.availableOptions(allowsLackEpisodeSort)
    }
    val effectiveSortMode = remember(rawSortMode, allowsLackEpisodeSort) {
        SubscribeSort.normalizeMode(rawSortMode, allowsLackEpisodeSort)
    }
    val serverTypeParam = when (selectedCategory) {
        "movie" -> "电影"
        "tv" -> "电视剧"
        "music" -> "音乐"
        else -> null
    }
    val canEnterSortMode = serverTypeParam != null && committedKeyword.isEmpty() && statusFilter == "all" && !isBatchMode
    val avatarSession = session as? SessionState.Authenticated
    val avatarIdentity = avatarSession?.identity
    // 完整凭据仅在 remember 内存作用域中比较；资料头像水合不更换目录缓存代次。
    val avatarScope = remember(
        repository, avatarSession?.serverUrl, avatarSession?.token,
        avatarIdentity?.id, avatarIdentity?.name, avatarIdentity?.isSuperuser,
    ) {
        SubscriptionAvatarScope(repository, avatarSession?.serverUrl, avatarSession?.token, avatarIdentity)
    }
    val currentAvatarScope by rememberUpdatedState(avatarScope)
    val subscriptionOwners = remember(items) { subscriptionOwnerNames(items) }
    val currentSubscriptionOwners by rememberUpdatedState(subscriptionOwners)
    // collectAsState自身切换Flow时可能短暂保留旧值，key保证新认证作用域同步使用空目录。
    val directory = key(avatarScope) { avatarScope.directory.collectAsState().value }
    // 每帧只投影当前列表的精确来源；账号优先级和插件图标回退与网页一致。
    val subscriptionAvatarSources = subscriptionAvatarSources(
        currentUser = avatarIdentity,
        ownerNames = subscriptionOwners,
        directory = directory,
        resolveImage = { repository.resolveImageUrl(it, maxWidth = 96) },
    )
    val canAdmin = avatarSession?.permissions?.admin == true
    val canCalendar = avatarSession?.permissions?.let { it.subscribe && it.features["subscribe.calendar"] != false } == true
    val canShare = avatarSession?.permissions?.let { it.subscribe && it.features["subscribe.share"] != false } == true
    val editor = remember(avatarScope, canAdmin, musicFeatureEnabled) {
        val initialMusicEnabled = musicFeatureEnabled
        SubscriptionRuleEditor(canAdmin, initialMusicEnabled) {
            val latest = repository.session.value as? SessionState.Authenticated
            latest != null && latest.permissions.admin == canAdmin &&
                repository.musicEnabled.value == initialMusicEnabled && currentAvatarScope === avatarScope &&
                avatarScope.matches(repository, latest.serverUrl, latest.token, latest.identity)
        }
    }

    /** 快捷入口和卡片长按均等待服务端详情，读取失败时不挂载空表单。 */
    fun openRules(type: String, id: Int? = null) {
        if (!repository.allowsMediaType(type)) return
        scope.launch {
            val opened = editor.open(type, id) {
                if (id == null) repository.fetchDefaultSubscribeConfig(type).getOrNull()
                else repository.fetchSubscriptionDetail(id)
            }
            if (!opened) editor.error?.let { snackbar?.showSnackbar(it) }
        }
    }

    var viewingFilesItem by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var confirmDeleteItem by remember { mutableStateOf<SubscribeItemDto?>(null) }
    var actionSheetSub by remember(avatarScope) { mutableStateOf<SubscribeItemDto?>(null) }
    var searchingSubId by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(musicFeatureEnabled) {
        if (!musicFeatureEnabled) {
            if (selectedCategory == "music") selectedCategory = "all"
            if (viewingFilesItem?.type == "音乐") viewingFilesItem = null
            if (actionSheetSub?.type == "音乐") actionSheetSub = null
        }
    }
    /** 下拉刷新时递增，驱动卡片上线时间条丢弃缓存重新拉取。 */
    var airRefreshToken by remember { mutableIntStateOf(0) }

    /** 服务端分页拉取订阅首屏；保留旧的刷新与前台补拉生命周期。 */
    suspend fun loadSubs(forceRefresh: Boolean = true) {
        val gen = ++queryGeneration
        if (items.isEmpty()) isLoading = true
        isLoadingMore = false
        loadMoreError = null
        hasMore = false
        currentPage = 1
        try {
            val result = repository.fetchSubscriptionsPage(
                page = 1,
                count = pageSize,
                type = serverTypeParam,
                status = statusFilter.takeUnless { it == "all" },
                keyword = committedKeyword,
                sortMode = effectiveSortMode,
                customOrderIds = customOrderIds,
            )
            if (gen != queryGeneration) return
            items = result.items.filter { repository.allowsMediaType(it.type) }
            totalMatchedCount = result.total
            typeCounts = result.typeCounts
            hasMore = result.hasMore && result.items.isNotEmpty()
            currentPage = 1
            val visibleSet = items.map { it.id }.toSet()
            selectedIds = selectedIds.intersect(visibleSet)
            lastLoadedAtMs = System.currentTimeMillis()
        } finally {
            if (gen == queryGeneration) {
                isLoading = false
                isRefreshing = false
            }
        }
    }

    /** 滚动触底或首屏未满时继续加载下一页，按 ID 去重追加并保持当前多选状态。 */
    suspend fun loadMoreSubs() {
        if (isLoading || isLoadingMore || !hasMore) return
        val gen = queryGeneration
        val nextPage = currentPage + 1
        isLoadingMore = true
        loadMoreError = null
        try {
            val result = repository.fetchSubscriptionsPage(
                page = nextPage,
                count = pageSize,
                type = serverTypeParam,
                status = statusFilter.takeUnless { it == "all" },
                keyword = committedKeyword,
                sortMode = effectiveSortMode,
                customOrderIds = customOrderIds,
            )
            if (gen != queryGeneration) return
            val existingIds = items.map { it.id }.toHashSet()
            val additions = result.items.filter { repository.allowsMediaType(it.type) && existingIds.add(it.id) }
            items = items + additions
            totalMatchedCount = result.total
            typeCounts = result.typeCounts
            currentPage = nextPage
            hasMore = result.hasMore && result.items.isNotEmpty()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Throwable) {
            if (gen == queryGeneration) {
                loadMoreError = e.message?.takeIf { it.isNotBlank() } ?: "加载失败，点击重试"
            }
        } finally {
            if (gen == queryGeneration) {
                isLoadingMore = false
            }
        }
    }

    /** 在排序模式下移动已加载订阅并把合并后的完整顺序提交到服务端。 */
    fun moveSubItem(index: Int, offset: Int) {
        val target = index + offset
        val configKey = SubscribeOrderMerger.configKey(serverTypeParam) ?: return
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
                val ok = repository.saveUserConfigOrder(configKey, merged)
                if (!ok) {
                    items = previous
                    customOrderIds = previousOrder
                    snackbar?.showSnackbar("保存订阅排序失败，已恢复原顺序")
                }
            } finally {
                isSavingOrder = false
            }
        }
    }

    /** 批量启用或暂停已选订阅。 */
    fun performBatchStatus(targetState: String) {
        val ids = selectedIds.toList()
        if (ids.isEmpty() || isBatchMutating) return
        isBatchMutating = true
        scope.launch {
            var ok = 0
            var failed = 0
            try {
                for (id in ids) {
                    val result = runCatching { repository.toggleSubscriptionState(id, targetState) }
                    if (result.isSuccess) ok++ else failed++
                }
                val label = if (targetState == "S") "暂停" else "启用"
                snackbar?.showSnackbar(
                    if (failed == 0) "已${label} $ok 项订阅" else "已${label} $ok 项，失败 $failed 项",
                )
                isBatchMode = false
                selectedIds = emptySet()
                loadSubs(forceRefresh = true)
            } finally {
                isBatchMutating = false
            }
        }
    }

    /** 批量删除已选订阅，删除失败的条目保留选中便于重试。 */
    fun performBatchDelete() {
        val ids = selectedIds.toList()
        if (ids.isEmpty() || isBatchMutating) return
        isBatchMutating = true
        scope.launch {
            var ok = 0
            val failedIds = LinkedHashSet<Int>()
            try {
                for (id in ids) {
                    val result = runCatching { repository.deleteSubscription(id) }
                    if (result.isSuccess) ok++ else failedIds.add(id)
                }
                selectedIds = failedIds
                if (failedIds.isEmpty()) {
                    isBatchMode = false
                    snackbar?.showSnackbar("已删除 $ok 项订阅")
                } else {
                    snackbar?.showSnackbar("已删除 $ok 项，${failedIds.size} 项失败并保留选中")
                }
                loadSubs(forceRefresh = true)
            } finally {
                isBatchMutating = false
            }
        }
    }

    /** 通知标记或回到前台时的一次性补拉：仅前台消费标记，且不与手动下拉、并发信号重复请求。 */
    suspend fun autoReloadIfNeeded() {
        if (!isResumed || isAutoReloading) return
        val invalidated = repository.consumeContentInvalidations(SUBSCRIPTIONS_CONTENT_CONSUMER, SUBSCRIPTION_INVALIDATIONS).isNotEmpty()
        val stale = System.currentTimeMillis() - lastLoadedAtMs > SUBSCRIPTIONS_STALE_MS
        if (!invalidated && !stale) return
        isAutoReloading = true
        try {
            loadSubs(forceRefresh = true)
        } finally {
            isAutoReloading = false
        }
    }

    // 关键词防抖后提交服务端搜索，清空时立即生效。
    LaunchedEffect(filterKeyword) {
        val trimmed = filterKeyword.trim()
        if (trimmed == committedKeyword) return@LaunchedEffect
        if (trimmed.isNotEmpty()) delay(250L)
        committedKeyword = trimmed
    }

    // 任意查询条件变化时重置分页并从服务端重新读取第 1 页。
    LaunchedEffect(selectedCategory, statusFilter, committedKeyword, effectiveSortMode, musicFeatureEnabled) {
        if (!canEnterSortMode) isSortMode = false
        selectedIds = emptySet()
        loadSubs(forceRefresh = true)
    }

    // 观察列表触底与未满屏状态，数据充足时自动续载下一页直至铺满屏幕。
    LaunchedEffect(listState, queryGeneration, hasMore) {
        snapshotFlow {
            val layout = listState.layoutInfo
            val lastVisible = layout.visibleItemsInfo.lastOrNull()?.index ?: -1
            val totalVisible = layout.totalItemsCount
            val shouldLoad = !isLoading && !isLoadingMore && loadMoreError == null && hasMore &&
                items.isNotEmpty() && totalVisible >= items.size &&
                (!listState.canScrollForward || lastVisible >= totalVisible - 4)
            if (shouldLoad) currentPage + 1 else -1
        }.distinctUntilChanged().collect { nextPage ->
            if (nextPage > 1) loadMoreSubs()
        }
    }

    // 唯一目录读取入口：owner 更新只向同一协程送入快照，不取消/重启在途读取；头像水合不触发重读。
    LaunchedEffect(avatarScope) {
        /** 仅允许同一登录实例接收头像目录。 */
        fun isCurrentAvatarScope(): Boolean {
            val latest = repository.session.value as? SessionState.Authenticated
            return currentAvatarScope === avatarScope && avatarScope.matches(
                repository, latest?.serverUrl, latest?.token, latest?.identity,
            )
        }
        snapshotFlow { currentSubscriptionOwners }.collect { owners ->
            avatarScope.loadDirectoryIfNeeded(
                ownerNames = owners,
                fetchUsers = { repository.fetchUsers() },
                fetchPlugins = { repository.fetchPlugins(installedOnly = true) },
                resolveImage = { repository.resolveImageUrl(it, maxWidth = 96) },
                isCurrentScope = ::isCurrentAvatarScope,
            )
        }
    }

    // 通知同步标记订阅/入库变化后立即补拉；页面不可见时保留标记，等回前台再处理。
    LaunchedEffect(repository, isResumed) {
        if (!isResumed) return@LaunchedEffect
        repository.contentInvalidationEvents.collect { autoReloadIfNeeded() }
    }

    LaunchedEffect(foregroundRevision) {
        if (foregroundRevision > 0) autoReloadIfNeeded()
    }

    /** 同一时刻仅触发一次订阅搜索。 */
    fun triggerSubSearch(sub: SubscribeItemDto) {
        if (!repository.resourceSearchEnabled.value) return
        if (searchingSubId != null) return
        searchingSubId = sub.id
        scope.launch {
            try {
                val (ok, message) = repository.searchSubscription(sub.id, sub.name)
                snackbar?.showSnackbar(message = message, duration = SnackbarDuration.Short)
                if (ok) {
                    loadSubs(forceRefresh = true)
                }
            } finally {
                if (searchingSubId == sub.id) {
                    searchingSubId = null
                }
            }
        }
    }

    /** 切换暂停状态并保留撤销操作。 */
    fun toggleSubWithUndo(sub: SubscribeItemDto) {
        val prevState = sub.state
        val nextState = if (prevState == "S") "R" else "S"
        scope.launch {
            repository.toggleSubscriptionState(sub.id, nextState)
            items = items.map { if (it.id == sub.id) it.copy(state = nextState) else it }
            val result = snackbar?.showSnackbar(
                message = if (nextState == "S") "已暂停订阅「${sub.name}」" else "已恢复订阅「${sub.name}」",
                actionLabel = "撤销",
                duration = SnackbarDuration.Short,
            )
            if (result == SnackbarResult.ActionPerformed) {
                repository.toggleSubscriptionState(sub.id, prevState)
                items = items.map { if (it.id == sub.id) it.copy(state = prevState) else it }
            }
        }
    }

    ExpressiveTintedScaffold(
        title = if (onBack == null) "订阅" else "我的订阅",
        onBack = onBack,
        centerTitle = true,
        leadingActions = {
            if (canCalendar) ExpressiveHeaderActionButton(
                icon = Icons.Rounded.CalendarMonth,
                contentDescription = "追剧日历",
                onClick = onOpenCalendar,
            )
            if (canShare) ExpressiveHeaderActionButton(
                icon = Icons.Rounded.LocalFireDepartment,
                contentDescription = "订阅广场",
                onClick = onOpenCommunity,
            )
        },
        actions = {
            if (canEnterSortMode || isSortMode) {
                ExpressiveHeaderActionButton(
                    icon = if (isSortMode) Icons.Rounded.Check else Icons.Rounded.SwapVert,
                    contentDescription = if (isSortMode) "完成排序" else "排序模式",
                    onClick = {
                        if (isSortMode) {
                            isSortMode = false
                        } else if (canEnterSortMode) {
                            isBatchMode = false
                            selectedIds = emptySet()
                            sortModeName = SubscribeSortMode.CUSTOM.name
                            isSortMode = true
                            val key = SubscribeOrderMerger.configKey(serverTypeParam)
                            if (key != null) {
                                scope.launch {
                                    customOrderIds = repository.fetchUserConfigOrder(key)
                                }
                            }
                        }
                    },
                )
            }
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Checklist,
                contentDescription = if (isBatchMode) "退出多选" else "多选模式",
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
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.History,
                contentDescription = "订阅历史",
                onClick = {
                    val mtype = when (selectedCategory) {
                        "tv" -> "电视剧"
                        "music" -> "音乐"
                        else -> "电影"
                    }
                    onOpenSubscribeHistory(mtype)
                },
            )
        },
    ) {
        val allCnt = if (typeCounts.all > 0) {
            if (musicFeatureEnabled) typeCounts.all else (typeCounts.all - typeCounts.music).coerceAtLeast(0)
        } else items.count { repository.allowsMediaType(it.type) }
        val movieCnt = if (typeCounts.all > 0) typeCounts.movie else items.count { it.type == "电影" }
        val tvCnt = if (typeCounts.all > 0) typeCounts.tv else items.count { it.type == "电视剧" }
        val musicCnt = if (typeCounts.all > 0) typeCounts.music else items.count { it.type == "音乐" }
        val showCounts = !isLoading || items.isNotEmpty() || typeCounts.all > 0
        val filterChips = listOf(
            "all" to if (showCounts) "全部 $allCnt" else "全部",
            "movie" to if (showCounts) "电影 $movieCnt" else "电影",
            "tv" to if (showCounts) "电视剧 $tvCnt" else "电视剧",
            "music" to if (showCounts) "音乐 $musicCnt" else "音乐",
        ).filter { musicFeatureEnabled || it.first != "music" }
        val filtered = items

        Column(modifier = Modifier.fillMaxSize()) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = margin, vertical = if (compactHeight) 6.dp else 10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(filterChips) { (key, label) ->
                    NativeAdaptivePill(
                        title = label,
                        selected = selectedCategory == key,
                        onClick = { selectedCategory = key },
                    )
                }
            }

            // 本地关键词快速过滤条 + 排序菜单按钮（默认按添加时间倒序，与 Web 端一致）
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = margin, end = margin, bottom = if (compactHeight) 6.dp else 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                CinematicPanel(
                    padding = 0.dp,
                    cornerRadius = 18.dp,
                    showsShadow = false,
                    modifier = Modifier.weight(1f),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 12.dp, end = 4.dp, top = 2.dp, bottom = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                        Box(modifier = Modifier.weight(1f).padding(vertical = 10.dp)) {
                            if (filterKeyword.isEmpty()) {
                                Text("按片名、年份或订阅者过滤…", color = colors.textMuted, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            BasicTextField(
                                value = filterKeyword,
                                onValueChange = { filterKeyword = it },
                                singleLine = true,
                                textStyle = TextStyle(color = colors.textPrimary, fontSize = 14.sp),
                                cursorBrush = SolidColor(colors.accent),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        if (filterKeyword.isNotEmpty()) {
                            IconButton(onClick = { filterKeyword = "" }) {
                                Icon(Icons.Rounded.Close, contentDescription = "清除筛选关键词", tint = colors.textMuted, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
                val isCustomSort = effectiveSortMode != SubscribeSortMode.DATE_DESC || statusFilter != "all"
                Box {
                    Box(
                        modifier = Modifier
                            .size(44.dp)
                            .clip(CircleShape)
                            .background(if (isCustomSort) colors.accent.copy(alpha = if (colors.isDark) 0.22f else 0.14f) else colors.chipFill)
                            .border(
                                0.75.dp,
                                if (isCustomSort) colors.accent.copy(alpha = 0.45f) else colors.divider,
                                CircleShape,
                            )
                            .clickable { sortMenuExpanded = true },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            Icons.Rounded.FilterList,
                            contentDescription = "筛选与排序：${effectiveSortMode.label}",
                            tint = if (isCustomSort || statusFilter != "all") colors.accent else colors.textSecondary,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    DropdownMenu(
                        expanded = sortMenuExpanded,
                        onDismissRequest = { sortMenuExpanded = false },
                    ) {
                        listOf("all" to "全部状态", "active" to "仅启用", "paused" to "仅暂停", "best_version" to "仅洗版").forEach { (key, label) ->
                            val selected = statusFilter == key
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        label,
                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                        color = if (selected) colors.accent else colors.textPrimary,
                                    )
                                },
                                trailingIcon = if (selected) {
                                    {
                                        Icon(
                                            Icons.Rounded.Check,
                                            contentDescription = null,
                                            tint = colors.accent,
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                } else null,
                                onClick = {
                                    statusFilter = key
                                    sortMenuExpanded = false
                                },
                            )
                        }
                        HorizontalDivider()
                        availableSortOptions.forEach { option ->
                            val selected = option == effectiveSortMode
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        option.label,
                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                        color = if (selected) colors.accent else colors.textPrimary,
                                    )
                                },
                                trailingIcon = if (selected) {
                                    {
                                        Icon(
                                            Icons.Rounded.Check,
                                            contentDescription = null,
                                            tint = colors.accent,
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                } else null,
                                onClick = {
                                    sortModeName = option.name
                                    if (option != SubscribeSortMode.CUSTOM) isSortMode = false
                                    sortMenuExpanded = false
                                },
                            )
                        }
                    }
                }
            }

            if (isSortMode) {
                CinematicPanel(
                    padding = 10.dp,
                    showsShadow = false,
                    modifier = Modifier.padding(horizontal = margin).padding(bottom = 8.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            if (isSavingOrder) "正在保存自定义顺序…" else "排序模式：点击卡片右侧上下箭头调序",
                            color = colors.textPrimary,
                            fontSize = 13.sp,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = { isSortMode = false }) { Text("完成") }
                    }
                }
            }

            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = {
                    isRefreshing = true
                    repository.invalidateSubscribeAirSchedules()
                    airRefreshToken++
                    scope.launch { loadSubs(forceRefresh = true) }
                },
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                if (isLoading && items.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.PosterRow,
                        count = 5,
                        columns = cardCols,
                        contentPadding = PaddingValues(
                            start = margin,
                            end = margin,
                            bottom = bottomOverlayInset + 20.dp,
                        ),
                    )
                } else if (filtered.isEmpty()) {
                    LazyColumn(
                        contentPadding = PaddingValues(
                            start = margin,
                            end = margin,
                            top = 8.dp,
                            bottom = bottomOverlayInset + 20.dp,
                        ),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        item {
                            CinematicPanel(padding = 24.dp, showsShadow = false) {
                                Column(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Icon(Icons.Rounded.VideoLibrary, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(36.dp))
                                    Text("当前分类暂无订阅条目", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                    Text(if (canShare) "可点击底栏「搜索」添加影视剧，或点击左上角「订阅广场」发现热门分享。" else "可通过搜索添加影视剧。", color = colors.textSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
                                }
                            }
                        }
                    }
                } else {
                    val indexedFiltered = remember(filtered) { filtered.withIndex().toList() }
                    val rows = remember(indexedFiltered, cardCols) {
                        if (cardCols >= 2) indexedFiltered.chunked(2) else indexedFiltered.map { listOf(it) }
                    }
                    LazyColumn(
                        state = listState,
                        contentPadding = PaddingValues(
                            start = margin,
                            end = margin,
                            bottom = bottomOverlayInset + (if (isBatchMode) 88.dp else 20.dp),
                        ),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        items(
                            items = rows,
                            key = { row -> row.joinToString("|") { "${selectedCategory}-${it.value.id}-${it.value.name}" } },
                        ) { rowEntries ->
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                                verticalAlignment = Alignment.Top,
                            ) {
                                rowEntries.forEach { indexedEntry ->
                                    val index = indexedEntry.index
                                    val sub = indexedEntry.value
                                    Box(modifier = Modifier.weight(1f)) {
                            val isSelected = sub.id in selectedIds
                            val progress = remember(sub.totalEpisode, sub.lackEpisode) {
                                RustCoreBridge.subscribeProgress(sub.totalEpisode, sub.lackEpisode)
                            }

                            val isPaused = sub.state == "S"
                            val onMediaPrimary = Color(0xFFF8FAFC)
                            val onMediaSecondary = Color(0xFFF8FAFC).copy(alpha = 0.80f)
                            val onMediaProgressFill = if (isPaused) {
                                Color.White.copy(alpha = 0.46f)
                            } else {
                                lerp(colors.accent, Color.White, 0.32f)
                            }
                            val badgeText = when {
                                isPaused -> "已暂停"
                                sub.bestVersion -> "洗版"
                                else -> "订阅中"
                            }
                            val badgeTint = when {
                                isPaused -> Color(0xFFE2E8F0).copy(alpha = 0.84f)
                                sub.bestVersion -> Color(0xFFFFD070)
                                else -> Color(0xFF6EE7A8)
                            }

                            CinematicPanel(
                                padding = 0.dp,
                                showsShadow = !colors.isDark,
                                borderColor = when {
                                    isBatchMode && isSelected -> colors.accent
                                    colors.isDark -> Color.White.copy(alpha = 0.10f)
                                    else -> Color.Black.copy(alpha = 0.12f)
                                },
                                modifier = Modifier.combinedClickable(
                                    onClickLabel = if (isBatchMode) "选中或取消选中订阅" else "查看关联下载与媒体库文件",
                                    onClick = {
                                        if (isBatchMode) {
                                            selectedIds = if (isSelected) selectedIds - sub.id else selectedIds + sub.id
                                        } else if (!isSortMode) {
                                            viewingFilesItem = sub
                                        }
                                    },
                                    onLongClickLabel = "更多订阅操作",
                                    onLongClick = {
                                        if (!isBatchMode && !isSortMode) {
                                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                            actionSheetSub = sub
                                        }
                                    },
                                ),
                            ) {
                                SubscriptionRowBackdrop(
                                    sub = sub,
                                    modifier = Modifier.matchParentSize(),
                                )
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(14.dp),
                                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .width(72.dp)
                                            .height(106.dp)
                                            .shadow(
                                                elevation = 6.dp,
                                                shape = RoundedCornerShape(12.dp),
                                                ambientColor = Color.Black.copy(alpha = 0.45f),
                                                spotColor = Color.Black.copy(alpha = 0.45f),
                                            )
                                            .clip(RoundedCornerShape(12.dp))
                                            .background(Brush.linearGradient(listOf(colors.accent.copy(alpha = 0.35f), Color(0xFF28203A))))
                                            .border(0.75.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(12.dp)),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        if (!sub.poster.isNullOrBlank()) {
                                            AsyncImage(
                                                model = sub.poster,
                                                contentDescription = sub.name,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        } else {
                                            Text(sub.name.take(2), color = Color.White, fontWeight = FontWeight.Bold)
                                        }
                                        val ownerName = sub.username.trim()
                                        if (ownerName.isNotBlank()) {
                                            SubscriptionUserAvatar(
                                                username = ownerName,
                                                imageUrl = subscriptionAvatarSources[ownerName]?.imageUrl,
                                                modifier = Modifier.align(Alignment.BottomEnd).padding(4.dp),
                                                isPlugin = subscriptionAvatarSources[ownerName]?.isPlugin == true,
                                            )
                                        }
                                    }

                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            val title = if (sub.season != null && sub.type == "电视剧") {
                                                "${sub.name} S%02d".format(sub.season)
                                            } else {
                                                sub.name
                                            }
                                            Text(
                                                text = title,
                                                color = onMediaPrimary,
                                                fontSize = 16.sp,
                                                fontWeight = FontWeight.Bold,
                                                style = TextStyle(
                                                    shadow = Shadow(
                                                        color = Color.Black.copy(alpha = 0.55f),
                                                        offset = Offset(0f, 1.5f),
                                                        blurRadius = 4f,
                                                    ),
                                                ),
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                            Spacer(Modifier.width(8.dp))
                                            if (isBatchMode) {
                                                Icon(
                                                    imageVector = if (isSelected) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked,
                                                    contentDescription = if (isSelected) "已选中" else "未选中",
                                                    tint = if (isSelected) colors.accent else onMediaPrimary.copy(alpha = 0.80f),
                                                    modifier = Modifier.size(22.dp),
                                                )
                                            } else if (isSortMode) {
                                                Row(verticalAlignment = Alignment.CenterVertically) {
                                                    IconButton(
                                                        enabled = index > 0 && !isSavingOrder,
                                                        onClick = { moveSubItem(index, -1) },
                                                    ) {
                                                        Icon(
                                                            Icons.Rounded.KeyboardArrowUp,
                                                            contentDescription = "上移",
                                                            tint = onMediaPrimary.copy(alpha = if (index > 0) 0.95f else 0.35f),
                                                        )
                                                    }
                                                    IconButton(
                                                        enabled = index + 1 < filtered.size && !isSavingOrder,
                                                        onClick = { moveSubItem(index, 1) },
                                                    ) {
                                                        Icon(
                                                            Icons.Rounded.KeyboardArrowDown,
                                                            contentDescription = "下移",
                                                            tint = onMediaPrimary.copy(alpha = if (index + 1 < filtered.size) 0.95f else 0.35f),
                                                        )
                                                    }
                                                }
                                            } else {
                                                // 压图高对比胶囊 + 显式「···」操作入口（48dp 触控热区，兼顾点按与长按发现性）。
                                                Row(
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                                                ) {
                                                    Box(
                                                        modifier = Modifier
                                                            .clip(CircleShape)
                                                            .background(Color(0xFF0A0F18).copy(alpha = 0.62f))
                                                            .border(0.75.dp, badgeTint.copy(alpha = 0.48f), CircleShape)
                                                            .padding(horizontal = 9.dp, vertical = 3.5.dp),
                                                        contentAlignment = Alignment.Center,
                                                    ) {
                                                        Text(
                                                            text = badgeText,
                                                            color = badgeTint,
                                                            fontSize = 11.sp,
                                                            fontWeight = FontWeight.Bold,
                                                            maxLines = 1,
                                                        )
                                                    }
                                                    IconButton(
                                                        onClick = { actionSheetSub = sub },
                                                        modifier = Modifier.size(48.dp),
                                                    ) {
                                                        Icon(
                                                            imageVector = Icons.Rounded.MoreHoriz,
                                                            contentDescription = "更多订阅操作",
                                                            tint = onMediaPrimary.copy(alpha = 0.90f),
                                                            modifier = Modifier.size(20.dp),
                                                        )
                                                    }
                                                }
                                            }
                                        }

                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Text(
                                                text = listOfNotNull(sub.year.takeIf(String::isNotBlank), sub.type).joinToString(" · "),
                                                color = onMediaSecondary,
                                                fontSize = 13.sp,
                                                style = TextStyle(
                                                    shadow = Shadow(
                                                        color = Color.Black.copy(alpha = 0.45f),
                                                        offset = Offset(0f, 1f),
                                                        blurRadius = 3f,
                                                    ),
                                                ),
                                            )
                                            if (sub.vote > 0.0) {
                                                Row(verticalAlignment = Alignment.CenterVertically) {
                                                    Icon(Icons.Rounded.Star, contentDescription = null, tint = Color(0xFFFFD166), modifier = Modifier.size(13.dp))
                                                    Text(
                                                        " ${String.format("%.1f", sub.vote)}",
                                                        color = Color(0xFFFFD166),
                                                        fontSize = 12.sp,
                                                        fontWeight = FontWeight.SemiBold,
                                                    )
                                                }
                                            }
                                        }

                                        if (sub.type == "电视剧" && sub.totalEpisode > 0) {
                                            Text(
                                                "已更新 ${progress.completed} / ${progress.total} 集",
                                                color = onMediaPrimary.copy(alpha = 0.86f),
                                                fontSize = 12.sp,
                                                style = TextStyle(
                                                    shadow = Shadow(
                                                        color = Color.Black.copy(alpha = 0.45f),
                                                        offset = Offset(0f, 1f),
                                                        blurRadius = 3f,
                                                    ),
                                                ),
                                            )
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .height(4.dp)
                                                    .clip(CircleShape)
                                                    .background(Color.White.copy(alpha = 0.22f)),
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth(progress.ratio.toFloat().coerceIn(0.03f, 1f))
                                                        .height(4.dp)
                                                        .clip(CircleShape)
                                                        .background(onMediaProgressFill),
                                                )
                                            }
                                        }

                                        // 卡片不再放置操作按钮，全部操作通过长按菜单进入；此处展示上映 / 下一缺集播出时间。
                                        SubscribeAirTimeLine(
                                            sub = sub,
                                            repository = repository,
                                            refreshToken = airRefreshToken,
                                            onDarkMedia = true,
                                        )
                                    }
                                }
                            }
                                    }
                                }
                                if (cardCols >= 2 && rowEntries.size == 1) {
                                    Spacer(Modifier.weight(1f))
                                }
                            }
                        }
                        if (isLoadingMore) {
                            item {
                                Box(
                                    modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    CircularProgressIndicator(color = colors.accent, modifier = Modifier.size(24.dp))
                                }
                            }
                        } else if (loadMoreError != null && hasMore) {
                            item(key = "sub_load_more_error") {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(vertical = 10.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    TextButton(onClick = { scope.launch { loadMoreSubs() } }) {
                                        Icon(
                                            imageVector = Icons.Rounded.Refresh,
                                            contentDescription = null,
                                            tint = colors.accent,
                                            modifier = Modifier.size(16.dp),
                                        )
                                        Spacer(Modifier.width(6.dp))
                                        Text(
                                            text = "加载失败，点击重试",
                                            color = colors.accent,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if (isBatchMode) {
                val loadedIds = filtered.map { it.id }.toSet()
                val allSelected = loadedIds.isNotEmpty() && selectedIds.containsAll(loadedIds)
                CinematicPanel(
                    padding = 10.dp,
                    showsShadow = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = margin)
                        .padding(bottom = bottomOverlayInset + 8.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        TextButton(
                            enabled = filtered.isNotEmpty() && !isBatchMutating,
                            onClick = {
                                selectedIds = if (allSelected) selectedIds - loadedIds else selectedIds + loadedIds
                            },
                        ) {
                            Text(if (allSelected) "取消全选" else "全选")
                        }
                        Text(
                            "已选 ${selectedIds.size}",
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                        )
                        Spacer(Modifier.weight(1f))
                        TextButton(
                            enabled = selectedIds.isNotEmpty() && !isBatchMutating,
                            onClick = { performBatchStatus("R") },
                        ) { Text("启用") }
                        TextButton(
                            enabled = selectedIds.isNotEmpty() && !isBatchMutating,
                            onClick = { performBatchStatus("S") },
                        ) { Text("暂停") }
                        TextButton(
                            enabled = selectedIds.isNotEmpty() && !isBatchMutating,
                            onClick = { confirmBatchDelete = true },
                        ) { Text("删除", color = colors.danger) }
                    }
                }
            }
        }
    }

    // 长按订阅卡片弹出的 Material 3 原生快捷操作菜单
    actionSheetSub?.let { target ->
        NativeGlassSheet(onDismissRequest = { actionSheetSub = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(target.name, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Text(
                    listOfNotNull(target.year.takeIf(String::isNotBlank), target.type, if (target.state == "S") "已暂停" else "订阅中").joinToString(" · "),
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                )
                Spacer(Modifier.height(4.dp))
                CinematicPanel(padding = 4.dp, showsShadow = false) {
                    Column {
                        if (resourceSearchEnabled) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = searchingSubId == null) {
                                        actionSheetSub = null
                                        triggerSubSearch(target)
                                    }
                                    .padding(horizontal = 14.dp, vertical = 13.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.accent, modifier = Modifier.size(20.dp))
                                Text("立即搜索", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                            }
                            HorizontalDivider(color = colors.divider)
                        }
                        if (target.mediaId.isNotBlank() && target.mediaSource.isNotBlank() && target.type in setOf("电影", "电视剧")) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        actionSheetSub = null
                                        onOpenMedia(target.toDetailMediaCard())
                                    }
                                    .padding(horizontal = 14.dp, vertical = 13.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Icon(Icons.Rounded.VideoLibrary, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(20.dp))
                                Text("查看影视详情", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                            }
                            HorizontalDivider(color = colors.divider)
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    actionSheetSub = null
                                    openRules(target.type, target.id)
                                }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(Icons.Rounded.Edit, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(20.dp))
                            Text("编辑订阅规则", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                        }
                        HorizontalDivider(color = colors.divider)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    actionSheetSub = null
                                    toggleSubWithUndo(target)
                                }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(
                                if (target.state == "S") Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                                contentDescription = null,
                                tint = colors.textPrimary,
                                modifier = Modifier.size(20.dp),
                            )
                            Text(
                                if (target.state == "S") "恢复订阅" else "暂停订阅",
                                color = colors.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Medium,
                            )
                        }
                        HorizontalDivider(color = colors.divider)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    actionSheetSub = null
                                    confirmDeleteItem = target
                                }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger, modifier = Modifier.size(20.dp))
                            Text("取消订阅", color = colors.danger, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                Spacer(Modifier.height(14.dp))
            }
        }
    }

    // 分组订阅编辑玻璃弹窗
    editor.draft?.let { current ->
        SubscribeEditorSheet(
            item = current,
            repository = repository,
            isDefaultRule = current.id == 0,
            isSaving = editor.saving,
            saveError = editor.error,
            onDismiss = editor::dismiss,
            onOpenFiles = if (current.id > 0) {
                {
                    editor.dismiss()
                    viewingFilesItem = current
                }
            } else null,
            onDelete = if (current.id > 0) {
                {
                    editor.dismiss()
                    confirmDeleteItem = current
                }
            } else null,
            onSave = { updated ->
                scope.launch {
                    val message = editor.save(
                        updated,
                        saveDefault = repository::saveDefaultSubscribeConfig,
                        saveItem = { repository.createOrUpdateSubscriptionWithMessage(it, isUpdate = true) },
                    ) ?: return@launch
                    if (current.id > 0) items = items.map { if (it.id == current.id) updated else it }
                    snackbar?.showSnackbar(message)
                }
            },
        )
    }

    // 订阅关联文件详情弹窗
    viewingFilesItem?.let { targetSub ->
        SubscribeFilesSheet(
            subscribeId = targetSub.id,
            seedSubscribe = targetSub,
            repository = repository,
            onDismiss = { viewingFilesItem = null },
            onPlayMedia = onPlayMedia,
            onOpenServerItem = onOpenServerItem?.let { cb ->
                { itemId, server, fallbackTitle ->
                    viewingFilesItem = null
                    cb(itemId, server, fallbackTitle)
                }
            },
            onOpenMediaDetail = if (targetSub.canOpenMediaDetail()) {
                {
                    viewingFilesItem = null
                    onOpenMedia(targetSub.toDetailMediaCard())
                }
            } else {
                null
            },
            onEditRules = {
                viewingFilesItem = null
                openRules(targetSub.type, targetSub.id)
            },
            onSearchNow = if (resourceSearchEnabled) {
                {
                    viewingFilesItem = null
                    triggerSubSearch(targetSub)
                }
            } else {
                null
            },
        )
    }

    // Material 3 破坏性删除二次确认 AlertDialog
    confirmDeleteItem?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDeleteItem = null },
            title = { Text("删除订阅「${target.name}」？") },
            text = { Text("删除后将停止自动追更该媒体，已下载到媒体库的文件不会受影响。") },
            dismissButton = {
                TextButton(onClick = { confirmDeleteItem = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmDeleteItem = null
                    scope.launch {
                        repository.deleteSubscription(target.id)
                        items = items.filterNot { it.id == target.id }
                        selectedIds = selectedIds - target.id
                        totalMatchedCount = (totalMatchedCount - 1).coerceAtLeast(items.size)
                        snackbar?.showSnackbar("已删除订阅「${target.name}」")
                    }
                }) {
                    Text("确认删除", color = colors.danger)
                }
            },
        )
    }

    if (confirmBatchDelete) {
        AlertDialog(
            onDismissRequest = { confirmBatchDelete = false },
            title = { Text("批量取消订阅（${selectedIds.size}）？") },
            text = { Text("确认取消选中的 ${selectedIds.size} 项订阅吗？已下载到媒体库的文件不会受影响。") },
            dismissButton = {
                TextButton(onClick = { confirmBatchDelete = false }) { Text("取消") }
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmBatchDelete = false
                    performBatchDelete()
                }) {
                    Text("确认删除", color = colors.danger)
                }
            },
        )
    }
}

/** 全量订阅编辑弹窗（1:1 对齐 iOS：基础集数 / 画质洗版 / 下载保存 / 多选站点与规则组 / 过滤识别规则 / 默认订阅规则）。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SubscribeEditorSheet(
    item: SubscribeItemDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onOpenFiles: (() -> Unit)? = null,
    onDelete: (() -> Unit)? = null,
    isDefaultRule: Boolean = false,
    isSaving: Boolean = false,
    saveError: String? = null,
    onSave: (SubscribeItemDto) -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    LaunchedEffect(musicFeatureEnabled, item.type) {
        if (!repository.allowsMediaType(item.type)) onDismiss()
    }
    if (!repository.allowsMediaType(item.type)) return
    val colors = LocalMoviePilotColors.current
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    var seasonText by remember(item) { mutableStateOf(item.season?.toString().orEmpty()) }
    var totalEpText by remember(item) { mutableStateOf(if (item.totalEpisode > 0) item.totalEpisode.toString() else "") }
    var startEpText by remember(item) { mutableStateOf(item.startEpisode?.toString().orEmpty()) }
    var episodeGroup by remember(item) { mutableStateOf(item.episodeGroup) }

    var quality by remember(item) { mutableStateOf(MoviePilotRepository.normalizeSubscribeFilterOption("quality", item.quality)) }
    var resolution by remember(item) { mutableStateOf(MoviePilotRepository.normalizeSubscribeFilterOption("resolution", item.resolution)) }
    var effect by remember(item) { mutableStateOf(MoviePilotRepository.normalizeSubscribeFilterOption("effect", item.effect)) }
    var audioQuality by remember(item) { mutableStateOf(item.audioQuality) }
    var audioFormat by remember(item) { mutableStateOf(item.audioFormat) }
    var minBitrate by remember(item) { mutableIntStateOf(item.minBitrate) }
    var minBitDepth by remember(item) { mutableIntStateOf(item.minBitDepth) }
    var minSampleRate by remember(item) { mutableIntStateOf(item.minSampleRate) }
    var bestVersion by remember(item) { mutableStateOf(item.bestVersion) }
    var bestVersionFull by remember(item) { mutableStateOf(item.bestVersion && item.bestVersionFull) }

    var downloader by remember(item) { mutableStateOf(item.downloader.ifBlank { "默认" }) }
    var savePath by remember(item) { mutableStateOf(item.savePath) }

    var selectedSiteIds by remember(item) { mutableStateOf(item.sites.toSet()) }
    var selectedFilterGroups by remember(item) { mutableStateOf(item.filterGroups.toSet()) }
    var showSitesPicker by remember { mutableStateOf(false) }
    var showGroupsPicker by remember { mutableStateOf(false) }
    var searchImdbId by remember(item) { mutableStateOf(item.searchImdbId) }
    var showEditDialog by remember(item) { mutableStateOf(item.showEditDialog) }
    var interval by remember(item) { mutableStateOf(SubscriptionInterval(item.searchInterval?.toString())) }
    val validSeason = validSubscriptionNumber(seasonText, 100) || seasonText == item.season?.toString()
    val validTotal = validSubscriptionNumber(totalEpText)
    val validStart = validSubscriptionNumber(startEpText)
    val canSave = !isSaving && (!resourceSearchEnabled || interval.valid) &&
        (isDefaultRule || item.type != "电视剧" || (validSeason && validTotal && validStart))

    var keyword by remember(item) { mutableStateOf(item.keyword) }
    var includeWord by remember(item) { mutableStateOf(item.include) }
    var excludeWord by remember(item) { mutableStateOf(item.exclude) }
    var mediaCategory by remember(item) { mutableStateOf(item.mediaCategory) }
    var customWords by remember(item) { mutableStateOf(item.customWords) }

    val initialQuality = remember(item) { MoviePilotRepository.normalizeSubscribeFilterOption("quality", item.quality) }
    val initialResolution = remember(item) { MoviePilotRepository.normalizeSubscribeFilterOption("resolution", item.resolution) }
    val initialEffect = remember(item) { MoviePilotRepository.normalizeSubscribeFilterOption("effect", item.effect) }
    val initialSeasonText = remember(item) { item.season?.toString().orEmpty() }
    val initialTotalEpText = remember(item) { if (item.totalEpisode > 0) item.totalEpisode.toString() else "" }
    val initialStartEpText = remember(item) { item.startEpisode?.toString().orEmpty() }
    val initialDownloader = remember(item) { item.downloader.ifBlank { "默认" } }
    val initialIntervalText = remember(item) { item.searchInterval?.toString() }
    val isDirty = seasonText != initialSeasonText ||
        totalEpText != initialTotalEpText ||
        startEpText != initialStartEpText ||
        episodeGroup != item.episodeGroup ||
        quality != initialQuality ||
        resolution != initialResolution ||
        effect != initialEffect ||
        audioQuality != item.audioQuality ||
        audioFormat != item.audioFormat ||
        minBitrate != item.minBitrate ||
        minBitDepth != item.minBitDepth ||
        minSampleRate != item.minSampleRate ||
        bestVersion != item.bestVersion ||
        bestVersionFull != (item.bestVersion && item.bestVersionFull) ||
        downloader != initialDownloader ||
        savePath != item.savePath ||
        selectedSiteIds != item.sites.toSet() ||
        selectedFilterGroups != item.filterGroups.toSet() ||
        searchImdbId != item.searchImdbId ||
        showEditDialog != item.showEditDialog ||
        interval.text != initialIntervalText ||
        keyword != item.keyword ||
        includeWord != item.include ||
        excludeWord != item.exclude ||
        mediaCategory != item.mediaCategory ||
        customWords != item.customWords
    var showDiscardConfirm by remember(item) { mutableStateOf(false) }
    val currentIsDirty by rememberUpdatedState(isDirty)
    val currentIsSaving by rememberUpdatedState(isSaving)
    val requestDismissEditor: () -> Unit = {
        if (!currentIsSaving) {
            if (currentIsDirty) showDiscardConfirm = true else onDismiss()
        }
    }
    BackHandler(enabled = !isSaving && isDirty) {
        showDiscardConfirm = true
    }
    val editorSheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = true,
        confirmValueChange = { next ->
            if (next == SheetValue.Hidden) {
                if (currentIsSaving) {
                    false
                } else if (currentIsDirty) {
                    showDiscardConfirm = true
                    false
                } else {
                    true
                }
            } else {
                true
            }
        },
    )

    var categories by remember(item) { mutableStateOf<List<String>>(emptyList()) }
    var episodeGroups by remember(item) { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    var quickDirectories by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    LaunchedEffect(item, isDefaultRule) {
        if (!isDefaultRule) categories = repository.fetchSubscriptionCategories(item.type)
    }
    LaunchedEffect(item, isDefaultRule) {
        if (!isDefaultRule) episodeGroups = repository.fetchSubscriptionEpisodeGroups(item)
    }
    var allSites by remember { mutableStateOf<List<com.moviepilot.rustbridge.SiteItemDto>>(emptyList()) }
    val siteIcons = remember { mutableStateMapOf<Int, String>() }
    var allRuleGroups by remember { mutableStateOf<List<String>>(emptyList()) }
    var allDownloaders by remember { mutableStateOf<List<com.moviepilot.rustbridge.ServiceConfigDto>>(emptyList()) }
    var isLoadingOptions by remember { mutableStateOf(true) }

    LaunchedEffect(resourceSearchEnabled, item.type) {
        if (!resourceSearchEnabled) {
            showSitesPicker = false
        }
        isLoadingOptions = true
        coroutineScope {
            val sitesDef = if (resourceSearchEnabled) {
                async { repository.fetchSites(musicSubscription = item.type == "音乐", includeUserData = false).filter { it.isActive } }
            } else {
                null
            }
            val groupsDef = async { repository.fetchSubscriptionRuleOptions().orEmpty().map { it.name } }
            val dlsDef = if (resourceSearchEnabled) {
                async { repository.fetchDownloaders().filter { it.enabled } }
            } else {
                null
            }
            val dirsDef: kotlinx.coroutines.Deferred<List<com.moviepilot.rustbridge.DirectoryConfigDto>>? = if (resourceSearchEnabled) {
                async { runCatching { repository.fetchDirectories() }.getOrDefault(emptyList()) }
            } else {
                null
            }
            val activeSites = sitesDef?.await().orEmpty()
            allSites = activeSites
            allRuleGroups = groupsDef.await()
            allDownloaders = dlsDef?.await().orEmpty()
            val dirs = dirsDef?.await().orEmpty()
            val seenPaths = LinkedHashSet<String>()
            val resolvedDirs = mutableListOf<Pair<String, String>>()
            dirs.forEach { d ->
                val dlPath = d.downloadPath.trim()
                if (dlPath.isNotEmpty() && seenPaths.add(dlPath)) {
                    resolvedDirs += (d.name.ifBlank { dlPath } to dlPath)
                }
                val libPath = d.libraryPath.trim()
                if (libPath.isNotEmpty() && seenPaths.add(libPath)) {
                    val label = if (d.name.isNotBlank()) "${d.name}（媒体库）" else libPath
                    resolvedDirs += (label to libPath)
                }
            }
            quickDirectories = resolvedDirs
            isLoadingOptions = false
            if (resourceSearchEnabled) {
                val iconSemaphore = kotlinx.coroutines.sync.Semaphore(4)
                activeSites.forEach { s ->
                    s.iconUrl?.takeIf { it.isNotBlank() }?.let { siteIcons[s.id] = it }
                    if (!siteIcons.containsKey(s.id)) {
                        launch {
                            iconSemaphore.acquire()
                            try {
                                repository.fetchSiteIcon(s.id)?.let { icon ->
                                    repository.resolveImageUrl(icon)?.let { siteIcons[s.id] = it }
                                }
                            } finally {
                                iconSemaphore.release()
                            }
                        }
                    }
                }
            }
        }
    }

    NativeGlassSheet(
        onDismissRequest = requestDismissEditor,
        sheetState = editorSheetState,
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
        ) {
            // 固定顶栏：取消 / 标题 / 保存，不随表单滚动；取消订阅独立收纳至表单底部避免误触。
            Row(
                modifier = Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, top = 4.dp, bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                NativeAdaptivePill("取消", selected = false, enabled = !isSaving, onClick = requestDismissEditor)
                Text(
                    text = if (isDefaultRule) {
                        "默认订阅规则 · ${item.type}"
                    } else {
                        "${if (item.id > 0) "编辑订阅" else if (item.bestVersion) "洗版订阅" else "添加订阅"} · ${item.name}"
                    },
                    color = colors.textPrimary,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).padding(horizontal = 8.dp),
                    textAlign = TextAlign.Center,
                )
                NativeAdaptivePill(
                    title = if (isSaving) "保存中…" else if (isDefaultRule || item.id > 0) "保存" else "确认添加",
                    selected = canSave,
                    enabled = canSave,
                    onClick = {
                        if (canSave) onSave(
                            item.copy(
                                season = seasonText.trim().toIntOrNull(),
                                totalEpisode = totalEpText.trim().toIntOrNull() ?: 0,
                                startEpisode = startEpText.trim().toIntOrNull() ?: 0,
                                episodeGroup = episodeGroup.trim(),
                                quality = quality,
                                resolution = resolution,
                                effect = effect,
                                audioQuality = audioQuality,
                                audioFormat = audioFormat,
                                minBitrate = minBitrate,
                                minBitDepth = minBitDepth,
                                minSampleRate = minSampleRate,
                                bestVersion = bestVersion,
                                bestVersionFull = bestVersion && bestVersionFull,
                                downloader = if (resourceSearchEnabled) {
                                    if (downloader == "默认") "" else downloader
                                } else {
                                    item.downloader
                                },
                                savePath = if (resourceSearchEnabled) savePath.trim() else item.savePath,
                                sites = selectedSiteIds.toList().sorted(),
                                filterGroups = selectedFilterGroups.toList(),
                                searchImdbId = searchImdbId,
                                showEditDialog = showEditDialog,
                                searchInterval = if (resourceSearchEnabled) interval.hours else item.searchInterval,
                                keyword = if (resourceSearchEnabled) keyword else item.keyword,
                                include = includeWord,
                                exclude = excludeWord,
                                mediaCategory = mediaCategory,
                                customWords = customWords,
                            ),
                        )
                    },
                )
            }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 18.dp, vertical = 4.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {

            if (!saveError.isNullOrBlank()) {
                Text(saveError, color = colors.danger, fontSize = 14.sp)
            }
            if (!isDefaultRule && onOpenFiles != null) {
                CinematicPanel(
                    padding = 14.dp,
                    showsShadow = false,
                    modifier = Modifier.clickable(enabled = !isSaving, onClick = onOpenFiles),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(Icons.Rounded.FolderOpen, contentDescription = null, tint = colors.accent, modifier = Modifier.size(20.dp))
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text("查看订阅文件详情", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                Text("浏览已下载种子文件、入库媒体路径与直放入口", color = colors.textMuted, fontSize = 12.sp)
                            }
                        }
                        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(20.dp))
                    }
                }
            }

            // 分组 0：搜索与集数范围（默认规则模式下隐藏；关闭资源搜索时隐藏关键词；非剧集直接隐藏整组，保存时仍保留原关键词）
            if (!isDefaultRule && (resourceSearchEnabled || item.type == "电视剧")) {
                val group0Title = when {
                    resourceSearchEnabled && item.type == "电视剧" -> "搜索与集数范围"
                    resourceSearchEnabled -> "搜索关键词"
                    else -> "集数范围"
                }
                Text(group0Title, color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                CinematicPanel(padding = 0.dp, showsShadow = false) {
                    Column {
                        if (resourceSearchEnabled) {
                            EditorInlineInputRow("搜索关键词", keyword, "默认使用片名") { keyword = it }
                        }
                        if (item.type == "电视剧") {
                            if (resourceSearchEnabled) {
                                HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                            }
                            NativeFormInputRow(
                                label = "总集数", value = totalEpText, placeholder = "留空自动获取",
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                errorText = if (validTotal) null else "请填写非负整数",
                                onValueChange = { totalEpText = it },
                            )
                            HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                            NativeFormInputRow(
                                label = "开始集数", value = startEpText, placeholder = "从第几集开始订阅",
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                errorText = if (validStart) null else "请填写非负整数",
                                onValueChange = { startEpText = it },
                            )
                            HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                            NativeFormInputRow(
                                label = "指定季号", value = seasonText, placeholder = "0(特别篇)~100，留空默认",
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                errorText = if (validSeason) null else "可填 0–100，0 为特别篇",
                                onValueChange = { seasonText = it },
                            )
                            HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                            EditorSuggestedInput("指定剧集组", episodeGroup, "默认季集", episodeGroups) { episodeGroup = it }
                        }
                    }
                }
            }

            // 分组 1：画质与洗版 / 音乐音质与洗版
            Text(if (item.type == "音乐") "音乐音质与洗版" else "画质与洗版", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
            CinematicPanel(padding = 0.dp, showsShadow = false) {
                Column {
                    if (item.type == "音乐") {
                        EditorMappedPickerRow("音质等级", audioQuality, SUBSCRIBE_AUDIO_QUALITY_OPTIONS) { audioQuality = it }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorMappedPickerRow("音频格式", audioFormat, SUBSCRIBE_AUDIO_FORMAT_OPTIONS) { audioFormat = it }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorIntPickerRow("最低码率", minBitrate, SUBSCRIBE_AUDIO_BITRATE_OPTIONS) { minBitrate = it }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorIntPickerRow("最低位深", minBitDepth, SUBSCRIBE_AUDIO_BIT_DEPTH_OPTIONS) { minBitDepth = it }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorIntPickerRow("最低采样率", minSampleRate, SUBSCRIBE_AUDIO_SAMPLE_RATE_OPTIONS) { minSampleRate = it }
                    } else {
                        EditorMappedPickerRow("质量", quality, SUBSCRIBE_QUALITY_OPTIONS, allowCustomRegex = true) { quality = it }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorMappedPickerRow("分辨率", resolution, SUBSCRIBE_RESOLUTION_OPTIONS, allowCustomRegex = true) { resolution = it }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorMappedPickerRow("特效", effect, SUBSCRIBE_EFFECT_OPTIONS, allowCustomRegex = true) { effect = it }
                    }
                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("自动洗版", color = colors.textPrimary, fontSize = 15.sp)
                        Switch(
                            checked = bestVersion,
                            onCheckedChange = {
                                bestVersion = it
                                if (!it) bestVersionFull = false
                            },
                            colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                        )
                    }
                    if (bestVersion && item.type == "电视剧") {
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("全集洗版（仅整季合集）", color = colors.textPrimary, fontSize = 15.sp)
                            Switch(checked = bestVersionFull, onCheckedChange = { bestVersionFull = it }, colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg))
                        }
                    }
                    if (isDefaultRule) {
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("订阅时弹出更多规则编辑框", color = colors.textPrimary, fontSize = 15.sp)
                            Switch(
                                checked = showEditDialog,
                                onCheckedChange = { showEditDialog = it },
                                colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg),
                            )
                        }
                    }
                }
            }

            // 分组 2：下载器与保存路径（关闭资源搜索时整组隐藏，并在保存时保持原 downloader 与 savePath 不变）
            if (resourceSearchEnabled) {
                Text("下载与保存", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                CinematicPanel(padding = 0.dp, showsShadow = false) {
                    Column {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text("下载器", color = colors.textPrimary, fontSize = 15.sp)
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                NativeAdaptivePill(
                                    title = "默认",
                                    leadingContent = { NativeEntityLogo("downloader", "default", size = 16.dp, cornerRadius = 4.dp) },
                                    selected = downloader == "默认",
                                    onClick = { downloader = "默认" },
                                )
                                allDownloaders.forEach { dl ->
                                    NativeAdaptivePill(
                                        title = dl.name,
                                        leadingContent = {
                                            NativeEntityLogo("downloader", dl.type.ifBlank { dl.name }, size = 16.dp, cornerRadius = 4.dp)
                                        },
                                        selected = downloader == dl.name,
                                        onClick = { downloader = dl.name },
                                    )
                                }
                            }
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorInlineInputRow("保存路径", savePath, "留空遵循目录配置") { savePath = it }
                        if (quickDirectories.isNotEmpty()) {
                            LazyRow(
                                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 12.dp),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                item(key = "dir_default") {
                                    NativeAdaptivePill(
                                        title = "默认目录",
                                        selected = savePath.isBlank(),
                                        onClick = { savePath = "" },
                                    )
                                }
                                items(quickDirectories, key = { it.second }) { (dirLabel, dirPath) ->
                                    NativeAdaptivePill(
                                        title = dirLabel,
                                        selected = savePath.trim() == dirPath,
                                        onClick = { savePath = dirPath },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 分组 3：站点与优先级规则（关闭资源搜索时仅保留优先级规则组，并保持已有站点/IMDB/间隔配置不被清空）
            Text(
                if (resourceSearchEnabled) "站点与优先级规则" else "优先级规则",
                color = colors.textSecondary,
                fontSize = 13.sp,
                modifier = Modifier.padding(start = 6.dp),
            )
            CinematicPanel(padding = 0.dp, showsShadow = false) {
                Column {
                    if (resourceSearchEnabled) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { showSitesPicker = !showSitesPicker }
                                .padding(horizontal = 16.dp, vertical = 14.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("订阅站点", color = colors.textPrimary, fontSize = 15.sp)
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(if (selectedSiteIds.isEmpty()) "跟随系统设置" else "已选 ${selectedSiteIds.size} 站", color = colors.accent, fontSize = 14.sp)
                                Icon(
                                    Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                                    contentDescription = null,
                                    tint = colors.textMuted,
                                    modifier = Modifier.size(18.dp).rotate(if (showSitesPicker) 90f else 0f),
                                )
                            }
                        }
                        if (showSitesPicker) {
                            if (isLoadingOptions && allSites.isEmpty()) {
                                NativeInlineChipRowSkeleton(
                                    widths = listOf(76.dp, 88.dp, 82.dp, 94.dp),
                                    height = 34.dp,
                                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 12.dp),
                                    role = SkeletonSurfaceRole.Bar,
                                )
                            } else if (allSites.isNotEmpty()) {
                                FlowRow(
                                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    NativeAdaptivePill("跟随系统", selected = selectedSiteIds.isEmpty(), onClick = { selectedSiteIds = emptySet() })
                                    allSites.forEach { s ->
                                        val picked = s.id in selectedSiteIds
                                        val resolvedIcon = siteIcons[s.id] ?: repository.resolveImageUrl(s.iconUrl)
                                        NativeAdaptivePill(
                                            title = s.name,
                                            leadingContent = {
                                                NativeNetworkEntityLogo(
                                                    imageUrl = resolvedIcon,
                                                    kind = "site",
                                                    value = s.name,
                                                    size = 16.dp,
                                                    cornerRadius = 4.dp,
                                                )
                                            },
                                            selected = picked,
                                            onClick = {
                                                selectedSiteIds = if (picked) selectedSiteIds - s.id else selectedSiteIds + s.id
                                            },
                                        )
                                    }
                                }
                            }
                        }
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showGroupsPicker = !showGroupsPicker }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("优先级规则组", color = colors.textPrimary, fontSize = 15.sp)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(if (selectedFilterGroups.isEmpty()) "跟随系统设置" else "已选 ${selectedFilterGroups.size} 组", color = colors.accent, fontSize = 14.sp)
                            Icon(
                                Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                                contentDescription = null,
                                tint = colors.textMuted,
                                modifier = Modifier.size(18.dp).rotate(if (showGroupsPicker) 90f else 0f),
                            )
                        }
                    }
                    if (showGroupsPicker) {
                        if (isLoadingOptions && allRuleGroups.isEmpty()) {
                            NativeInlineChipRowSkeleton(
                                widths = listOf(76.dp, 92.dp, 84.dp),
                                height = 34.dp,
                                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 12.dp),
                                role = SkeletonSurfaceRole.Bar,
                            )
                        } else if (allRuleGroups.isNotEmpty()) {
                            FlowRow(
                                modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                NativeAdaptivePill("跟随系统", selected = selectedFilterGroups.isEmpty(), onClick = { selectedFilterGroups = emptySet() })
                                allRuleGroups.forEach { g ->
                                    val picked = g in selectedFilterGroups
                                    NativeAdaptivePill(g, selected = picked, onClick = {
                                        selectedFilterGroups = if (picked) selectedFilterGroups - g else selectedFilterGroups + g
                                    })
                                }
                            }
                        }
                    }
                    if (resourceSearchEnabled && item.type != "音乐") {
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("使用 IMDB ID 精确搜索", color = colors.textPrimary, fontSize = 15.sp)
                            Switch(checked = searchImdbId, onCheckedChange = { searchImdbId = it }, colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg))
                        }
                    }
                    if (resourceSearchEnabled) {
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        NativeFormToggleRow(
                            label = "自定义搜索间隔",
                            subtitle = if (interval.text == null) "跟随系统" else null,
                            checked = interval.text != null,
                            enabled = !isSaving,
                            onCheckedChange = { interval = interval.custom(it) },
                        )
                        interval.text?.let { text ->
                            HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                            NativeFormInputRow(
                                label = "搜索间隔（小时）",
                                value = text,
                                placeholder = "1–8760",
                                errorText = if (interval.valid) null else "请输入 1–8760 的整数小时",
                                enabled = !isSaving,
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                onValueChange = { interval = SubscriptionInterval(it) },
                            )
                        }
                    }
                }
            }

            // 分组 4：进阶过滤与识别规则
            Text("进阶过滤与识别规则", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
            CinematicPanel(padding = 0.dp, showsShadow = false) {
                Column {
                    EditorInlineInputRow("包含规则", includeWord, "正则，如 中字|简繁") { includeWord = it }
                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                    EditorInlineInputRow("排除规则", excludeWord, "正则，如 枪版|CAM") { excludeWord = it }
                    if (!isDefaultRule) {
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                        EditorSuggestedInput("自定义类别", mediaCategory, "自动识别", categories.map { it to it }) {
                            mediaCategory = it
                        }
                        if (item.type != "音乐") {
                            HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                            NativeFormMultilineRow(
                                label = "自定义识别词",
                                value = customWords,
                                onValueChange = { customWords = it },
                                placeholder = "每行一条规则，支持多条或 @global",
                                monospace = true,
                                minLines = 3,
                                maxLines = 6,
                            )
                        }
                    }
                }
            }

            if (!isDefaultRule && onDelete != null) {
                Button(
                    onClick = onDelete,
                    enabled = !isSaving,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = colors.danger.copy(alpha = 0.16f),
                        contentColor = colors.danger,
                    ),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                ) {
                    Icon(Icons.Rounded.Delete, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("取消订阅", fontWeight = FontWeight.SemiBold)
                }
            }

            Spacer(Modifier.height(22.dp))
            }
        }
    }

    if (showDiscardConfirm) {
        AlertDialog(
            onDismissRequest = { showDiscardConfirm = false },
            title = { Text("放弃未保存的修改？") },
            text = { Text("当前订阅规则有未保存的更改，确定放弃并关闭吗？") },
            dismissButton = {
                TextButton(onClick = { showDiscardConfirm = false }) {
                    Text("继续编辑")
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showDiscardConfirm = false
                        onDismiss()
                    },
                ) {
                    Text("放弃修改", color = colors.danger)
                }
            },
        )
    }
}

// 对齐 Web `constants.ts` 的订阅质量、分辨率与特效正则选项
private val SUBSCRIBE_QUALITY_OPTIONS = listOf(
    "" to "全部",
    "Blu-?Ray.+VC-?1|Blu-?Ray.+AVC|UHD.+blu-?ray.+HEVC|MiniBD" to "蓝光原盘",
    "Remux" to "Remux",
    "Blu-?Ray" to "BluRay",
    "UHD|UltraHD" to "UHD",
    "WEB-?DL|WEB-?RIP" to "WEB-DL",
    "HDTV" to "HDTV",
    "[Hx].?265|HEVC" to "H265",
    "[Hx].?264|AVC" to "H264",
)

private val SUBSCRIBE_RESOLUTION_OPTIONS = listOf(
    "" to "全部",
    "4K|2160p|x2160" to "4K",
    "1080[pi]|x1080" to "1080p",
    "720[pi]|x720" to "720p",
)

private val SUBSCRIBE_EFFECT_OPTIONS = listOf(
    "" to "全部",
    "Dolby[\\s.]+Vision|DOVI|[\\s.]+DV[\\s.]+" to "杜比视界",
    "Dolby[\\s.]*\\+?Atmos|Atmos" to "杜比全景声",
    "[\\s.]+HDR[\\s.]+|HDR10|HDR10\\+" to "HDR",
    "[\\s.]+SDR[\\s.]+" to "SDR",
)

private val SUBSCRIBE_AUDIO_QUALITY_OPTIONS = listOf(
    "" to "全部",
    "hires" to "Hi-Res",
    "hires|lossless" to "无损及以上",
    "lossy" to "有损",
)

private val SUBSCRIBE_AUDIO_FORMAT_OPTIONS = listOf(
    "" to "全部",
    "DSD|FLAC|ALAC|APE|WAV|AIFF|PCM" to "无损格式",
    "DSD" to "DSD",
    "FLAC" to "FLAC",
    "ALAC" to "ALAC",
    "APE" to "APE",
    "WAV" to "WAV",
    "AIFF" to "AIFF",
    "PCM" to "PCM",
    "MP3" to "MP3",
    "AAC" to "AAC",
    "OGG" to "OGG",
    "OPUS" to "OPUS",
    "WMA" to "WMA",
)

private val SUBSCRIBE_AUDIO_BITRATE_OPTIONS = listOf(
    0 to "不限",
    128000 to "128 kbps",
    192000 to "192 kbps",
    256000 to "256 kbps",
    320000 to "320 kbps",
)

private val SUBSCRIBE_AUDIO_BIT_DEPTH_OPTIONS = listOf(
    0 to "不限",
    16 to "16-bit",
    24 to "24-bit",
    32 to "32-bit",
)

private val SUBSCRIBE_AUDIO_SAMPLE_RATE_OPTIONS = listOf(
    0 to "不限",
    44100 to "44.1 kHz",
    48000 to "48 kHz",
    88200 to "88.2 kHz",
    96000 to "96 kHz",
    176400 to "176.4 kHz",
    192000 to "192 kHz",
)

@Composable
/** 构建支持预设与自定义输入的整数订阅参数选择行。 */
private fun EditorIntPickerRow(
    label: String,
    value: Int,
    options: List<Pair<Int, String>>,
    onSelect: (Int) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var expanded by remember { mutableStateOf(false) }
    val displayTitle = options.firstOrNull { it.first == value }?.second ?: value.toString()
    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable { expanded = true }
                .padding(horizontal = 16.dp, vertical = 14.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(label, color = colors.textPrimary, fontSize = 15.sp)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(displayTitle, color = colors.accent, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                Icon(Icons.Rounded.UnfoldMore, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
            }
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEach { (optionValue, optionTitle) ->
                DropdownMenuItem(text = { Text(optionTitle) }, onClick = { onSelect(optionValue); expanded = false })
            }
        }
    }
}

/** 展示可读选项标题、底层提交正则取值并支持「自定义」胶囊展开手工正则输入的订阅筛选行。 */
@Composable
private fun EditorMappedPickerRow(
    label: String,
    value: String,
    options: List<Pair<String, String>>,
    allowCustomRegex: Boolean = false,
    onSelect: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var expanded by remember { mutableStateOf(false) }
    val isPreset = options.any { it.first == value }
    var customMode by remember(label, options) { mutableStateOf(allowCustomRegex && value.isNotEmpty() && !isPreset) }
    val displayTitle = options.firstOrNull { it.first == value }?.second ?: if (value.isBlank()) "全部" else "自定义 ($value)"
    Column(modifier = Modifier.fillMaxWidth()) {
        Box {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { expanded = true }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(label, color = colors.textPrimary, fontSize = 15.sp)
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (allowCustomRegex) {
                        NativeAdaptivePill(
                            title = "自定义",
                            selected = customMode,
                            onClick = { customMode = !customMode },
                        )
                    }
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = displayTitle,
                            color = colors.accent,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Medium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = 140.dp),
                        )
                        Icon(Icons.Rounded.UnfoldMore, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
                    }
                }
            }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                options.forEach { (optionValue, optionTitle) ->
                    DropdownMenuItem(
                        text = { Text(optionTitle) },
                        onClick = {
                            onSelect(optionValue)
                            customMode = false
                            expanded = false
                        },
                    )
                }
                if (allowCustomRegex) {
                    DropdownMenuItem(
                        text = { Text("自定义正则…") },
                        onClick = {
                            customMode = true
                            expanded = false
                        },
                    )
                } else if (value.isNotEmpty() && !isPreset) {
                    DropdownMenuItem(text = { Text("自定义 ($value)") }, onClick = { expanded = false })
                }
            }
        }
        if (allowCustomRegex && customMode) {
            NativeFormInputRow(
                label = "自定义${label}正则",
                value = value,
                placeholder = "输入正则表达式",
                monospace = true,
                onValueChange = onSelect,
            )
        }
    }
}

/** 保留自定义输入，行末菜单按服务端顺序展示可选值，选中后写回标识。 */
@Composable
private fun EditorSuggestedInput(
    label: String,
    value: String,
    placeholder: String,
    options: List<Pair<String, String>>,
    onSelect: (String) -> Unit,
) {
    var expanded by remember(options) { mutableStateOf(false) }
    NativeFormInputRow(
        label = label,
        value = value,
        placeholder = placeholder,
        subtitle = options.firstOrNull { it.first == value && it.second != value }?.second,
        onValueChange = onSelect,
        trailing = {
            if (options.isNotEmpty()) {
                Box {
                    IconButton(onClick = { expanded = true }) {
                        Icon(Icons.Rounded.UnfoldMore, contentDescription = "选择" + label)
                    }
                    DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                        DropdownMenuItem(text = { Text(placeholder) }, onClick = { onSelect(""); expanded = false })
                        options.forEach { (key, title) ->
                            DropdownMenuItem(text = { Text(title) }, onClick = { onSelect(key); expanded = false })
                        }
                    }
                }
            }
        },
    )
}

/** 展示只读摘要并提示可进入明细。 */
@Composable
private fun EditorInfoRow(label: String, value: String) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = colors.textPrimary, fontSize = 15.sp)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(value, color = colors.textSecondary, fontSize = 14.sp)
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
        }
    }
}

/** 订阅表单统一使用设置页的行内输入及键盘避让。 */
@Composable
private fun EditorInlineInputRow(
    label: String,
    value: String,
    placeholder: String,
    onValueChange: (String) -> Unit,
) {
    NativeFormInputRow(
        label = label,
        value = value,
        onValueChange = onValueChange,
        placeholder = placeholder,
    )
}

/**
 * 追剧日历页面（升级为统一 `ExpressiveTintedScaffold`，接入真实 `GET /api/v1/subscribe/calendar`）：
 * 7 天周条在真实有更新的日期显示圆点指示，点击任意播映卡片直达影视详情页。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CalendarScreen(
    repository: MoviePilotRepository? = null,
    onBack: () -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit = {},
) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val today = remember { LocalDate.now() }
    var selectedDateStr by rememberSaveable { mutableStateOf(today.toString()) }
    val selectedDate = remember(selectedDateStr) {
        runCatching { LocalDate.parse(selectedDateStr) }.getOrDefault(today)
    }
    val weekStart = selectedDate.minusDays((selectedDate.dayOfWeek.value % 7).toLong())
    var calendarEntries by remember(repository, weekStart) { mutableStateOf<List<CalendarEntryDto>>(emptyList()) }
    var isLoading by remember(repository, weekStart) { mutableStateOf(true) }
    var isRefreshing by remember(repository, weekStart) { mutableStateOf(false) }
    var calendarError by remember(repository, weekStart) { mutableStateOf<String?>(null) }
    var refreshAttempt by remember(repository, weekStart) { mutableIntStateOf(0) }

    LaunchedEffect(repository, weekStart, refreshAttempt) {
        calendarError = null
        try {
            val entries = repository?.fetchSubscribeCalendar(weekStart, weekStart.plusDays(7)).orEmpty()
            currentCoroutineContext().ensureActive()
            calendarEntries = entries
        } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: Exception) {
            currentCoroutineContext().ensureActive()
            calendarError = error.message ?: "加载日历失败，请重试"
        } finally {
            isLoading = false
            isRefreshing = false
        }
    }

    val weekDates = remember(weekStart) { (0L..6L).map { weekStart.plusDays(it) } }
    val weekdayLabels = listOf("日", "一", "二", "三", "四", "五", "六")
    val dateFmt = remember { DateTimeFormatter.ofPattern("yyyy-MM-dd") }
    val entriesByDate = remember(calendarEntries) {
        calendarEntries.groupBy { it.airDate.take(10) }
    }
    val dayItems = entriesByDate[selectedDate.format(dateFmt)].orEmpty()

    val isWideCanvas = AdaptiveDeviceLayout.isWideCanvas()

    @Composable
    fun CalendarEpisodeListPane(modifier: Modifier = Modifier) {
        Column(modifier = modifier) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = margin),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "${selectedDate.format(dateFmt)} 播出",
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                )
                if (dayItems.isNotEmpty()) {
                    NativeAdaptiveBadge("${dayItems.size} 部更新", tint = colors.accent)
                }
            }
            Spacer(Modifier.height(10.dp))

            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = {
                    if (!isLoading && !isRefreshing) {
                        isRefreshing = true
                        refreshAttempt++
                    }
                },
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                if (isLoading && calendarEntries.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.PosterRow,
                        count = 4,
                        contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                    )
                } else if (dayItems.isEmpty()) {
                    LazyColumn(
                        contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        if (calendarError == null) item {
                            CinematicPanel(padding = 22.dp) {
                                Column(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Icon(Icons.Rounded.CalendarMonth, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(34.dp))
                                    Text("当日暂无订阅剧集更新", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                    Text("可切换带圆点的日期查看近期排播单集", color = colors.textMuted, fontSize = 12.sp)
                                }
                            }
                        }
                    }
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 24.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        items(dayItems, key = { "${it.id}-${it.airDate}" }) { entry ->
                            CinematicPanel(
                                padding = 14.dp,
                                modifier = Modifier.clickable { onOpenMedia(entry.toMediaCardItem()) },
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .width(66.dp)
                                            .height(98.dp)
                                            .clip(RoundedCornerShape(11.dp))
                                            .background(colors.chipFill),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        if (!entry.poster.isNullOrBlank()) {
                                            AsyncImage(
                                                model = entry.poster,
                                                contentDescription = entry.title,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        } else {
                                            Text(entry.title.take(2), color = colors.textPrimary, fontWeight = FontWeight.Bold)
                                        }
                                    }
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                            val headerTitle = if (entry.season != null) {
                                                "${entry.title} S%02d".format(entry.season)
                                            } else {
                                                entry.title
                                            }
                                            Text(
                                                text = headerTitle,
                                                color = colors.textPrimary,
                                                fontSize = 16.sp,
                                                fontWeight = FontWeight.Bold,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                            Spacer(Modifier.width(8.dp))
                                            NativeEntityLogo(
                                                kind = "datasource",
                                                value = entry.source,
                                                size = 18.dp,
                                                cornerRadius = 5.dp,
                                            )
                                        }
                                        val epLine = buildString {
                                            if (entry.episode != null) append("E%02d".format(entry.episode))
                                            if (entry.episodeTitle.isNotBlank()) {
                                                if (isNotEmpty()) append(" · ")
                                                append(entry.episodeTitle)
                                            } else if (entry.episode != null) {
                                                append(" 第 ${entry.episode} 集")
                                            }
                                        }.ifBlank { entry.type }
                                        Text(epLine, color = colors.textPrimary.copy(alpha = 0.90f), fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        Text(
                                            text = entry.airDate,
                                            color = colors.textSecondary,
                                            fontSize = 12.sp,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    ExpressiveTintedScaffold(
        title = "追剧日历 · ${selectedDate.monthValue}月",
        subtitle = if (calendarEntries.isNotEmpty()) "近期共 ${calendarEntries.size} 集待播/更新" else null,
        onBack = onBack,
        actions = {
            NativeAdaptivePill(
                title = "今天",
                selected = selectedDate == today,
                onClick = { selectedDateStr = today.toString() },
            )
        },
    ) {
        if (isWideCanvas) {
            // 平板 / 宽屏双栏分屏布局：左栏周历选择面板，右栏当日剧集排播卡片
            Row(modifier = Modifier.fillMaxSize()) {
                Column(
                    modifier = Modifier
                        .widthIn(min = 250.dp, max = 330.dp)
                        .weight(0.36f)
                        .fillMaxHeight()
                        .verticalScroll(rememberScrollState())
                        .padding(start = margin, end = 14.dp, top = 14.dp, bottom = bottomOverlayInset + 20.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    calendarError?.let {
                        Text(it, color = colors.textSecondary, fontSize = 12.sp)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        IconButton(onClick = { selectedDateStr = weekStart.minusWeeks(1).toString() }) {
                            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, contentDescription = "上一周", tint = colors.textSecondary)
                        }
                        Text(
                            text = "${weekStart.monthValue}/${weekStart.dayOfMonth} – ${weekStart.plusDays(6).monthValue}/${weekStart.plusDays(6).dayOfMonth}",
                            color = colors.textPrimary,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        IconButton(onClick = { selectedDateStr = weekStart.plusWeeks(1).toString() }) {
                            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = "下一周", tint = colors.textSecondary)
                        }
                    }
                    weekDates.forEachIndexed { idx, d ->
                        val dKey = d.format(dateFmt)
                        val isSelected = d == selectedDate
                        val isToday = d == today
                        val dayCount = entriesByDate[dKey].orEmpty().size
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .background(if (isSelected) colors.activeIndicator else colors.surfaceContainerLow)
                                .border(
                                    width = if (isSelected) 1.dp else 0.6.dp,
                                    color = if (isSelected) colors.accent.copy(alpha = 0.55f) else colors.divider,
                                    shape = RoundedCornerShape(14.dp),
                                )
                                .clickable { selectedDateStr = d.toString() }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Text(
                                    text = "${d.monthValue}/${d.dayOfMonth}",
                                    color = when {
                                        isToday -> colors.pink
                                        isSelected -> colors.accent
                                        else -> colors.textPrimary
                                    },
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold,
                                )
                                Text(
                                    text = "周${weekdayLabels[idx]}",
                                    color = if (isToday) colors.pink else colors.textSecondary,
                                    fontSize = 13.sp,
                                )
                            }
                            if (dayCount > 0) {
                                NativeAdaptiveBadge("$dayCount", tint = colors.accent)
                            }
                        }
                    }
                }
                Box(
                    modifier = Modifier
                        .fillMaxHeight()
                        .width(0.8.dp)
                        .background(colors.divider),
                )
                CalendarEpisodeListPane(
                    modifier = Modifier
                        .weight(0.64f)
                        .fillMaxHeight()
                        .padding(top = 14.dp),
                )
            }
        } else {
            Column(modifier = Modifier.fillMaxSize()) {
                calendarError?.let { Text(it, color = colors.textSecondary, modifier = Modifier.padding(horizontal = margin)) }
                Spacer(Modifier.height(10.dp))

                // 周视图日期条
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = { selectedDateStr = weekStart.minusWeeks(1).toString() }) {
                        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, contentDescription = "上一周", tint = colors.textSecondary)
                    }
                    weekDates.forEachIndexed { idx, d ->
                        val dKey = d.format(dateFmt)
                        val isSelected = d == selectedDate
                        val isToday = d == today
                        val hasAiring = !entriesByDate[dKey].isNullOrEmpty()
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(14.dp))
                                .background(if (isSelected) colors.activeIndicator else Color.Transparent)
                                .border(
                                    width = if (isSelected) 1.dp else 0.dp,
                                    color = if (isSelected) colors.accent.copy(alpha = 0.55f) else Color.Transparent,
                                    shape = RoundedCornerShape(14.dp),
                                )
                                .clickable { selectedDateStr = d.toString() }
                                .padding(vertical = 8.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(3.dp),
                        ) {
                            Text(
                                text = d.dayOfMonth.toString(),
                                color = when {
                                    isToday -> colors.pink
                                    isSelected -> colors.accent
                                    else -> colors.textPrimary
                                },
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(
                                text = weekdayLabels[idx],
                                color = if (isToday) colors.pink else colors.textSecondary,
                                fontSize = 11.sp,
                            )
                            Box(
                                modifier = Modifier
                                    .size(5.dp)
                                    .clip(CircleShape)
                                    .background(
                                        when {
                                            hasAiring && isSelected -> colors.accent
                                            hasAiring -> colors.accent.copy(alpha = 0.78f)
                                            else -> Color.Transparent
                                        },
                                    ),
                            )
                        }
                    }
                    IconButton(onClick = { selectedDateStr = weekStart.plusWeeks(1).toString() }) {
                        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = "下一周", tint = colors.textSecondary)
                    }
                }

                Spacer(Modifier.height(10.dp))
                CalendarEpisodeListPane(modifier = Modifier.weight(1f).fillMaxWidth())
            }
        }
    }
}

/**
 * 订阅广场页面（统一升级为 `ExpressiveTintedScaffold` + `ExpressivePillTabRow`）：
 * 热门电影 / 热门剧集点击直达详情页，社区分享支持真实 `POST /api/v1/subscribe/fork` 一键复用订阅。
 */
@Composable
fun SubscribeCommunityScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit = {},
) {
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val tabLabels = listOf(moviePilotText("热门电影"), moviePilotText("热门剧集"), moviePilotText("社区分享"))
    var selectedIdx by rememberSaveable { mutableIntStateOf(0) }

    ExpressiveTintedScaffold(
        title = "订阅广场",
        onBack = onBack,
        headerExtra = {
            ExpressivePillTabRow(
                tabs = tabLabels,
                selectedIndex = selectedIdx,
                onSelect = { selectedIdx = it },
                onTintedHeader = true,
            )
        },
    ) {
        SubscribeCommunityContent(
            repository = repository,
            onOpenMedia = onOpenMedia,
            externalTabIndex = selectedIdx,
            onExternalTabSelect = { selectedIdx = it },
            hideInternalTabRow = true,
            bottomPadding = 52.dp + bottomOverlayInset,
            modifier = Modifier.fillMaxSize(),
        )
    }
}

/** 订阅广场在热门电影、热门剧集与社区分享之间切换，并保持各分类的筛选。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun SubscribeCommunityContent(
    repository: MoviePilotRepository,
    onOpenMedia: (MediaCardItem) -> Unit = {},
    externalTabIndex: Int? = null,
    onExternalTabSelect: ((Int) -> Unit)? = null,
    hideInternalTabRow: Boolean = false,
    bottomPadding: androidx.compose.ui.unit.Dp = 120.dp,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    val owner = repository.session.collectAsState().value as? SessionState.Authenticated
    val authScope = repository.globalSearchSession.collectAsState().value
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val tabKeys = remember { listOf("popular_movie", "popular_tv", "shares") }
    val tabLabels = listOf(moviePilotText("热门电影"), moviePilotText("热门剧集"), moviePilotText("社区分享"))
    var internalIdx by rememberSaveable { mutableIntStateOf(0) }
    val selectedIdx = externalTabIndex ?: internalIdx
    val tab = tabKeys[selectedIdx.coerceIn(0, tabKeys.lastIndex)]
    var movieFilters by remember(authScope) { mutableStateOf(PopularSubscriptionFilters()) }
    var tvFilters by remember(authScope) { mutableStateOf(PopularSubscriptionFilters()) }
    var isLoadingShares by remember(tab, authScope) { mutableStateOf(true) }
    var shares by remember(authScope) { mutableStateOf<List<SubscribeCommunityShare>>(emptyList()) }
    var draftName by remember(authScope) { mutableStateOf("") }
    var shareLookup by remember(authScope) { mutableStateOf("") }
    var appliedName by remember(authScope) { mutableStateOf("") }
    var shareReload by remember(authScope) { mutableIntStateOf(0) }
    var shareGeneration by remember(authScope) { mutableIntStateOf(0) }
    var nextSharePage by remember(authScope) { mutableIntStateOf(2) }
    var sharesHaveMore by remember(authScope) { mutableStateOf(false) }
    var isLoadingMoreShares by remember(authScope) { mutableStateOf(false) }
    var failedSharePage by remember(authScope) { mutableStateOf<Int?>(null) }
    var repeatedShareIds by remember(authScope) { mutableStateOf<Set<Set<String>>>(emptySet()) }
    var forkedIds by rememberSaveable(owner?.serverUrl, owner?.identity?.name) { mutableStateOf<Set<String>>(emptySet()) }
    var forkingId by remember(authScope) { mutableStateOf<String?>(null) }
    var pendingForkShare by remember(authScope) { mutableStateOf<SubscribeCommunityShare?>(null) }
    val listState = key(tab, authScope, shareReload) { rememberLazyListState() }

    /** 服务端关键词与原始页码绑定，刷新或切换账号会使在途续页失效。 */
    suspend fun loadShares(first: Boolean) {
        val session = owner ?: return
        val pageSize = 30
        val page = if (first) 1 else nextSharePage
        val name = shareLookup
        if (first) {
            shareGeneration += 1
            isLoadingShares = true
            isLoadingMoreShares = false
            repeatedShareIds = emptySet()
            if (appliedName != name) {
                appliedName = name
                shares = emptyList()
                sharesHaveMore = false
            }
        } else {
            if (isLoadingShares || isLoadingMoreShares || !sharesHaveMore || failedSharePage == 1) return
            isLoadingMoreShares = true
        }
        val generation = shareGeneration
        failedSharePage = null
        try {
            val result = repository.fetchSubscribeShares(page, pageSize, name, session)
            currentCoroutineContext().ensureActive()
            if (shareGeneration != generation || name != shareLookup || repository.globalSearchSession.value !== authScope) return
            val received = result.getOrNull()
            if (received == null) {
                failedSharePage = page
                return
            }
            val existing = if (first) emptyList() else shares
            val known = existing.mapTo(mutableSetOf()) { it.id }
            val additions = received.filter { known.add(it.id) }
            shares = existing + additions
            nextSharePage = page + 1
            // 单个重叠页仍可续读，持续返回已经见过的整页时结束。
            val repeated = if (additions.isEmpty()) received.mapTo(mutableSetOf()) { it.id } else null
            sharesHaveMore = received.size >= pageSize && (repeated == null || repeated !in repeatedShareIds)
            repeatedShareIds = if (repeated == null) emptySet() else repeatedShareIds + setOf(repeated)
            if (first) listState.requestScrollToItem(0)
        } finally {
            if (shareGeneration == generation) {
                if (first) isLoadingShares = false else isLoadingMoreShares = false
            }
        }
    }

    /** 提交或清空关键词后，从服务端第一页重新开始。 */
    fun submitShareSearch() {
        shareGeneration += 1
        isLoadingShares = true
        isLoadingMoreShares = false
        shareLookup = draftName.trim()
        shareReload += 1
        focusManager.clearFocus()
    }

    LaunchedEffect(tab, authScope, owner != null, shareReload) {
        if (tab == "shares") {
            loadShares(first = true)
        } else {
            shareGeneration += 1
            isLoadingMoreShares = false
        }
    }

    val shareCols = if (AdaptiveDeviceLayout.isWideCanvas() && !AdaptiveDeviceLayout.isAccessibilityFontScale()) 2 else 1

    // Compose 滚动布局的末尾进入视口时触发，失败页只由重试按钮重新发起。
    LaunchedEffect(tab, authScope, owner != null, listState, shareCols) {
        if (tab != "shares" || owner == null) return@LaunchedEffect
        snapshotFlow {
            val layout = listState.layoutInfo
            val last = layout.visibleItemsInfo.lastOrNull()?.index ?: -1
            val expectedRows = if (shares.isEmpty()) 0 else (shares.size + shareCols - 1) / shareCols
            nextSharePage.takeIf {
                sharesHaveMore && !isLoadingShares && !isLoadingMoreShares && failedSharePage == null &&
                    expectedRows > 0 && layout.totalItemsCount == expectedRows && last >= expectedRows - 1
            }
        }.collect { page ->
            if (page != null) loadShares(first = false)
        }
    }

    Column(modifier = modifier) {
        if (!hideInternalTabRow) {
            val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
            LazyRow(
                contentPadding = PaddingValues(
                    horizontal = margin,
                    vertical = if (compactHeight) 6.dp else 10.dp,
                ),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(tabLabels.size) { idx ->
                    NativeAdaptivePill(
                        title = tabLabels[idx],
                        selected = selectedIdx == idx,
                        onClick = {
                            internalIdx = idx
                            onExternalTabSelect?.invoke(idx)
                        },
                    )
                }
            }
        } else {
            Spacer(Modifier.height(14.dp))
        }

        if (tab != "shares") {
            val television = tab == "popular_tv"
            PopularSubscriptionsContent(
                repository = repository,
                television = television,
                filters = if (television) tvFilters else movieFilters,
                onFilter = { if (television) tvFilters = it else movieFilters = it },
                onOpenMedia = onOpenMedia,
                bottomPadding = bottomPadding,
                modifier = Modifier.weight(1f),
            )
            return@Column
        }

        NativeFormSearchBar(
            value = draftName,
            onValueChange = { value ->
                draftName = value
                if (value.isEmpty() && shareLookup.isNotEmpty()) submitShareSearch()
            },
            placeholder = moviePilotText("搜索社区分享"),
            modifier = Modifier.padding(horizontal = margin, vertical = 6.dp),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { submitShareSearch() }),
            trailing = {
                TextButton(onClick = { submitShareSearch() }) { Text(moviePilotText("搜索")) }
            },
        )

        if (isLoadingShares && shares.isEmpty()) {
            NativeCardListSkeleton(
                style = SkeletonCardStyle.PosterRow,
                count = 5,
                columns = AdaptiveDeviceLayout.cardGridColumns(),
                contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomPadding),
                modifier = Modifier.weight(1f),
            )
        } else {
            PullToRefreshBox(
                isRefreshing = isLoadingShares,
                onRefresh = { scope.launch { loadShares(first = true) } },
                modifier = Modifier.weight(1f),
            ) {
                val chunkedShares = remember(shares, shareCols) { shares.chunked(shareCols) }
                LazyColumn(
                    state = listState,
                    contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomPadding),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    if (failedSharePage == 1) {
                        item {
                            Column(modifier = Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(moviePilotText("暂时无法载入订阅分享"), color = colors.textSecondary)
                                TextButton(onClick = { scope.launch { loadShares(first = true) } }) { Text("重试") }
                            }
                        }
                    } else if (shares.isEmpty()) {
                        item {
                            Text(moviePilotText("暂无匹配的订阅分享"), modifier = Modifier.padding(vertical = 24.dp), color = colors.textSecondary)
                        }
                    }
                    items(chunkedShares, key = { row -> row.joinToString("|") { it.id } }) { rowEntries ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            rowEntries.forEach { entry ->
                                val share = entry.card
                                val shareKey = entry.id
                                val isForked = shareKey in forkedIds
                                val isForking = forkingId == shareKey
                                val ruleBadges = remember(share.rawJson, share.season, share.type) {
                                    extractSubscribeShareRuleBadges(share)
                                }
                                CinematicPanel(
                                    padding = 14.dp,
                                    modifier = Modifier.weight(1f),
                                ) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Box(
                                            modifier = Modifier.width(58.dp).height(86.dp).clip(RoundedCornerShape(10.dp)).background(colors.chipFill),
                                        ) {
                                            if (!share.posterPath.isNullOrBlank()) {
                                                AsyncImage(model = share.posterPath, contentDescription = share.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                            }
                                        }
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Text(
                                                    text = share.title,
                                                    color = colors.textPrimary,
                                                    fontSize = 15.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f),
                                                )
                                                if (share.popularityCount > 0) {
                                                    Row(
                                                        modifier = Modifier
                                                            .clip(CircleShape)
                                                            .background(colors.warning.copy(alpha = if (colors.isDark) 0.18f else 0.12f))
                                                            .border(0.6.dp, colors.warning.copy(alpha = 0.34f), CircleShape)
                                                            .padding(horizontal = 7.dp, vertical = 2.5.dp),
                                                        verticalAlignment = Alignment.CenterVertically,
                                                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                                                    ) {
                                                        Icon(
                                                            imageVector = Icons.Rounded.LocalFireDepartment,
                                                            contentDescription = "复用次数",
                                                            tint = colors.warning,
                                                            modifier = Modifier.size(12.dp),
                                                        )
                                                        Text(
                                                            text = "${share.popularityCount}",
                                                            color = colors.warning,
                                                            fontSize = 11.sp,
                                                            fontWeight = FontWeight.SemiBold,
                                                        )
                                                    }
                                                }
                                            }
                                            if (ruleBadges.isNotEmpty()) {
                                                FlowRow(
                                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                                ) {
                                                    ruleBadges.forEach { (badgeLabel, isAccent) ->
                                                        NativeAdaptiveBadge(
                                                            text = badgeLabel,
                                                            tint = if (isAccent) colors.accent else null,
                                                        )
                                                    }
                                                }
                                            }
                                            if (!share.shareComment.isNullOrBlank()) {
                                                Text(share.shareComment!!, color = colors.textSecondary, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                            }
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                if (!share.shareUser.isNullOrBlank()) {
                                                    Text(
                                                        text = moviePilotText("分享者：%@", share.shareUser.orEmpty()),
                                                        color = colors.textMuted,
                                                        fontSize = 11.sp,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                        modifier = Modifier.weight(1f),
                                                    )
                                                } else {
                                                    Spacer(Modifier.weight(1f))
                                                }
                                                Spacer(Modifier.width(8.dp))
                                                NativeAdaptivePill(
                                                    title = when {
                                                        isForked -> moviePilotText("已复用")
                                                        isForking -> moviePilotText("复用中…")
                                                        else -> moviePilotText("复用订阅")
                                                    },
                                                    selected = !isForked,
                                                    onClick = {
                                                        if (!isForked && !isForking) {
                                                            pendingForkShare = entry
                                                        }
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            if (shareCols >= 2 && rowEntries.size == 1) {
                                Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                    if (isLoadingMoreShares || (failedSharePage != null && failedSharePage != 1)) {
                        item {
                            Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                if (isLoadingMoreShares) {
                                    CircularProgressIndicator(Modifier.size(24.dp))
                                } else {
                                    TextButton(onClick = { scope.launch { loadShares(first = false) } }) {
                                        Text(moviePilotText("读取失败，重试"))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    pendingForkShare?.let { entry ->
        val share = entry.card
        val shareKey = entry.id
        AlertDialog(
            onDismissRequest = { pendingForkShare = null },
            title = { Text(moviePilotText("复用订阅")) },
            text = { Text(moviePilotText("将「%@」的过滤规则添加到我的订阅列表吗？", share.title)) },
            dismissButton = {
                TextButton(onClick = { pendingForkShare = null }) {
                    Text(moviePilotText("取消"))
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingForkShare = null
                        if (shareKey !in forkedIds && forkingId != shareKey) {
                            forkingId = shareKey
                            scope.launch {
                                if (repository.globalSearchSession.value !== authScope) return@launch
                                val (ok, msg) = repository.forkSubscribeShare(share)
                                if (repository.globalSearchSession.value !== authScope) return@launch
                                forkingId = null
                                if (ok) {
                                    forkedIds = forkedIds + shareKey
                                }
                                snackbar?.showSnackbar(msg)
                            }
                        }
                    },
                ) {
                    Text(moviePilotText(moviePilotText("确认复用")))
                }
            },
        )
    }
}

/** 按媒体分类与当前筛选读取推荐，保留已显示的续页及失败页的重试入口。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PopularSubscriptionsContent(
    repository: MoviePilotRepository,
    television: Boolean,
    filters: PopularSubscriptionFilters,
    onFilter: (PopularSubscriptionFilters) -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit,
    bottomPadding: androidx.compose.ui.unit.Dp,
    modifier: Modifier = Modifier,
) {
    val owner = repository.session.collectAsState().value as? SessionState.Authenticated
    val authScope = repository.globalSearchSession.collectAsState().value
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val columns = AdaptiveDeviceLayout.posterGridColumns()
    val colors = LocalMoviePilotColors.current
    val contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomPadding)
    val genres = remember(television) { MoviePilotRepository.popularSubscriptionGenres(television) }
    val ratingOptions = (0..10).map { rating ->
        rating to if (rating == 0) moviePilotText("不限评分") else moviePilotText("评分 ≥ %d", rating)
    }

    key(authScope, television, filters) {
        val scope = rememberCoroutineScope()
        val gridState = rememberLazyGridState()
        var items by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
        var generation by remember { mutableIntStateOf(0) }
        var loadingFirst by remember { mutableStateOf(true) }
        var loadingMore by remember { mutableStateOf(false) }
        var nextPage by remember { mutableIntStateOf(2) }
        var hasMore by remember { mutableStateOf(false) }
        var failedPage by remember { mutableStateOf<Int?>(null) }
        var repeatedPageIds by remember { mutableStateOf<Set<Set<String>>>(emptySet()) }

        /** 仅按实际收到的原始页翻页，刷新和会话切换使旧请求失效。 */
        suspend fun load(first: Boolean) {
            val session = owner ?: return
            val page = if (first) 1 else nextPage
            if (first) {
                generation += 1
                loadingFirst = true
                loadingMore = false
                repeatedPageIds = emptySet()
            } else {
                if (loadingFirst || loadingMore || !hasMore || failedPage == 1) return
                loadingMore = true
            }
            val request = generation
            failedPage = null
            try {
                val type = if (television) "电视剧" else "电影"
                val result = repository.fetchSubscribePopular(type, page, filters, session).getOrNull()
                currentCoroutineContext().ensureActive()
                if (generation != request || repository.globalSearchSession.value !== authScope) return
                if (result == null) {
                    failedPage = page
                    return
                }
                val existing = if (first) emptyList() else items
                val known = existing.mapTo(mutableSetOf(), ::popularSubscriptionKey)
                val additions = result.items.filter { known.add(popularSubscriptionKey(it)) }
                items = existing + additions
                val repeated = if (additions.isEmpty()) result.items.mapTo(mutableSetOf(), ::popularSubscriptionKey) else null
                hasMore = result.hasMore && (repeated == null || repeated !in repeatedPageIds)
                repeatedPageIds = if (repeated == null) emptySet() else repeatedPageIds + setOf(repeated)
                nextPage = page + 1
                if (first) gridState.requestScrollToItem(0)
            } finally {
                if (generation == request) {
                    if (first) loadingFirst = false else loadingMore = false
                }
            }
        }

        LaunchedEffect(authScope, owner != null) { load(first = true) }

        // 网格的最后一行进入视口后自动续页，布局更新后才判断新一页的末尾。
        LaunchedEffect(gridState, owner != null) {
            if (owner == null) return@LaunchedEffect
            snapshotFlow {
                val layout = gridState.layoutInfo
                val last = layout.visibleItemsInfo.lastOrNull()?.index ?: -1
                nextPage.takeIf {
                    hasMore && !loadingFirst && !loadingMore && failedPage == null &&
                        layout.totalItemsCount == items.size && last >= items.lastIndex
                }
            }.collect { page ->
                if (page != null) load(first = false)
            }
        }

        Column(modifier = modifier) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = margin, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                item {
                    PopularSubscriptionMenu(
                        title = moviePilotText(filters.sort.label),
                        active = filters.sort != PopularSubscriptionSort.COUNT,
                        options = PopularSubscriptionSort.entries.map { it to moviePilotText(it.label) },
                        onSelect = { onFilter(filters.copy(sort = it)) },
                    )
                }
                item {
                    PopularSubscriptionMenu(
                        title = moviePilotText(genres.firstOrNull { it.first == filters.genreId }?.second ?: "全部类型"),
                        active = filters.genreId != null,
                        options = (listOf(null to "全部类型") + genres).map { (id, label) -> id to moviePilotText(label) },
                        onSelect = { onFilter(filters.copy(genreId = it)) },
                    )
                }
                item {
                    PopularSubscriptionMenu(
                        title = ratingOptions[filters.minRating].second,
                        active = filters.minRating > 0,
                        options = ratingOptions,
                        onSelect = { onFilter(filters.copy(minRating = it)) },
                    )
                }
            }

            if (loadingFirst && items.isEmpty()) {
                NativePosterGridSkeleton(
                    columns = columns,
                    contentPadding = contentPadding,
                    modifier = Modifier.weight(1f),
                )
            } else {
                PullToRefreshBox(
                    isRefreshing = loadingFirst,
                    onRefresh = { scope.launch { load(first = true) } },
                    modifier = Modifier.weight(1f),
                ) {
                    LazyVerticalGrid(
                        state = gridState,
                        columns = GridCells.Fixed(columns),
                        contentPadding = contentPadding,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        if (failedPage == 1 || (items.isEmpty() && !hasMore)) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                Column(Modifier.fillMaxWidth().padding(vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                    Text(
                                        moviePilotText(if (failedPage == 1) "暂时无法载入热门推荐" else "暂无热门推荐"),
                                        color = colors.textSecondary,
                                    )
                                    if (failedPage == 1) {
                                        TextButton(onClick = { scope.launch { load(first = true) } }) { Text("重试") }
                                    }
                                }
                            }
                        }
                        items(items, key = ::popularSubscriptionKey) { item ->
                            val hotText = when {
                                item.popularityCount >= 1000 -> "🔥 ${String.format("%.1fk", item.popularityCount / 1000.0)}"
                                item.popularityCount > 0 -> "🔥 ${item.popularityCount}"
                                else -> null
                            }
                            NativePosterCard(
                                title = item.title,
                                year = item.year,
                                posterUrl = item.posterPath,
                                voteAverage = item.voteAverage,
                                inLibrary = item.inLibrary,
                                bottomBadgeText = hotText,
                                onClick = { onOpenMedia(item) },
                            )
                        }
                        if (loadingMore || (failedPage != null && failedPage != 1)) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                    if (loadingMore) {
                                        CircularProgressIndicator(Modifier.size(24.dp))
                                    } else {
                                        TextButton(onClick = { scope.launch { load(first = false) } }) {
                                            Text(moviePilotText("读取失败，重试"))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** 展示当前筛选和系统菜单，沿用订阅广场的胶囊样式。 */
@Composable
private fun <T> PopularSubscriptionMenu(
    title: String,
    active: Boolean,
    options: List<Pair<T, String>>,
    onSelect: (T) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        NativeAdaptivePill(
            title = title,
            selected = active,
            onClick = { expanded = true },
            icon = Icons.Rounded.UnfoldMore,
        )
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEach { (value, label) ->
                DropdownMenuItem(text = { Text(label) }, onClick = {
                    expanded = false
                    onSelect(value)
                })
            }
        }
    }
}

/** 同一来源的同一媒体与季只显示一次，保留无法取得业务编号的不同年份条目。 */
private fun popularSubscriptionKey(item: MediaCardItem): String {
    val identity = item.mediaId ?: item.tmdbId?.toString() ?: item.doubanId ?: item.bangumiId?.toString()
    return listOf(item.source, identity ?: "${item.title}/${item.year}", item.type, item.season).joinToString("|")
}


private fun detectResolutionBadge(raw: String): String? {
    val lower = raw.lowercase()
    return when {
        "2160p" in lower -> "2160P"
        "4k" in lower || "uhd" in lower || "3840x" in lower -> "4K"
        "1080p" in lower || "1920x" in lower -> "1080P"
        "720p" in lower || "1280x" in lower -> "720P"
        "480p" in lower -> "480P"
        else -> null
    }
}

/**
 * 订阅关联文件详情半屏弹窗（对应 `GET /api/v1/subscribe/files/{subscribe_id}`）：
 * 支持竖屏与紧凑横屏自适应滚动，完整呈现汇总统计、下载/媒体库模式页签、分集状态筛选、路径复制与媒体库直放/详情跳转。
 *
 * @param onOpenMediaDetail 点击顶部汇总卡进入影片详情页的回调；为 `null` 时汇总卡不可点击（如弹窗本身从影片详情页打开）。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SubscribeFilesSheet(
    subscribeId: Int,
    seedSubscribe: SubscribeItemDto? = null,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
    onPlayMedia: ((MediaPlaybackRequest) -> Unit)? = null,
    onOpenServerItem: ((itemId: String, server: String, fallbackTitle: String) -> Unit)? = null,
    onOpenMediaDetail: (() -> Unit)? = null,
    onEditRules: (() -> Unit)? = null,
    onSearchNow: (() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()

    var filesInfo by remember(subscribeId) { mutableStateOf<SubscribeFilesInfoDto?>(null) }
    var fileStorages by remember(subscribeId) { mutableStateOf<List<StorageConfigDto>>(emptyList()) }
    var loading by remember(subscribeId) { mutableStateOf(true) }
    var modeTab by rememberSaveable(subscribeId) { mutableIntStateOf(0) } // 0: 下载文件, 1: 媒体库文件
    var statusFilter by rememberSaveable(subscribeId) { mutableStateOf("all") } // all | library | downloaded | missing
    var inlineFeedback by remember { mutableStateOf<String?>(null) }

    var filesGeneration by remember(subscribeId) { mutableLongStateOf(0L) }
    /** 文件详情同时读取公开实例名称，代次阻止重复刷新回执逆序覆盖。 */
    suspend fun reloadFiles() {
        val generation = ++filesGeneration
        loading = true
        try {
            coroutineScope {
                val files = async { repository.fetchSubscribeFilesInfo(subscribeId) }
                val catalog = async { repository.fetchStorages() }
                val result = files.await()
                val storages = catalog.await()
                if (generation == filesGeneration) {
                    filesInfo = result
                    fileStorages = storages
                }
            }
        } finally {
            if (generation == filesGeneration) loading = false
        }
    }

    LaunchedEffect(subscribeId) {
        reloadFiles()
    }

    val sub = filesInfo?.subscribe ?: seedSubscribe
    val isTv = MoviePilotRepository.isTvType(sub?.type)

    val allGroups = remember(filesInfo, sub, isTv) {
        val rawGroups = filesInfo?.episodes.orEmpty()
        if (isTv) {
            val byKey = rawGroups.associateBy { it.episodeKey }.toMutableMap()
            val totalEp = sub?.totalEpisode ?: 0
            val startEp = (sub?.startEpisode ?: 1).coerceAtLeast(1)
            if (totalEp > 0) {
                for (ep in startEp..totalEp) {
                    byKey.putIfAbsent(ep, SubscribeEpisodeFileGroupDto(episodeKey = ep))
                }
            }
            byKey.values.sortedBy { it.episodeKey }
        } else {
            rawGroups.ifEmpty {
                listOf(
                    SubscribeEpisodeFileGroupDto(
                        episodeKey = 0,
                        title = sub?.name.orEmpty(),
                    ),
                )
            }
        }
    }

    val totalCount = remember(allGroups, sub, isTv) {
        if (isTv) maxOf(allGroups.size, sub?.totalEpisode ?: 0).coerceAtLeast(1) else allGroups.size.coerceAtLeast(1)
    }
    val downloadedCount = remember(allGroups) {
        allGroups.count { it.download.isNotEmpty() || it.library.isNotEmpty() }
    }
    val libraryCount = remember(allGroups) {
        allGroups.count { it.library.isNotEmpty() }
    }
    val missingCount = (totalCount - downloadedCount).coerceAtLeast(0)

    val totalDownloadFiles = remember(allGroups) { allGroups.sumOf { it.download.size } }
    val totalLibraryFiles = remember(allGroups) { allGroups.sumOf { it.library.size } }

    fun episodeStatusKey(group: SubscribeEpisodeFileGroupDto): String = when {
        group.library.isNotEmpty() -> "library"
        group.download.isNotEmpty() -> "downloaded"
        else -> "missing"
    }

    val filteredGroups = remember(allGroups, statusFilter) {
        when (statusFilter) {
            "library" -> allGroups.filter { episodeStatusKey(it) == "library" }
            "downloaded" -> allGroups.filter { episodeStatusKey(it) == "downloaded" }
            "missing" -> allGroups.filter { episodeStatusKey(it) == "missing" }
            else -> allGroups
        }
    }

    fun copyPathToClipboard(path: String) {
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        cm?.setPrimaryClip(ClipData.newPlainText("MoviePilot 文件路径", path))
        inlineFeedback = "已复制路径：$path"
        scope.launch {
            snackbar?.showSnackbar("已复制文件路径")
        }
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        // 顶部固定导航栏（紧凑高度友好）
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            NativeAdaptivePill("关闭", selected = false, onClick = onDismiss)
            Text(
                text = "订阅文件详情",
                color = colors.textPrimary,
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).padding(horizontal = 8.dp),
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.size(36.dp))
        }

        val isInitialFilesLoading = loading && filesInfo == null

        ProvideSkeletonShimmer {
        PullToRefreshBox(
            isRefreshing = loading && filesInfo != null,
            onRefresh = { scope.launch { reloadFiles() } },
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false),
        ) {
        LazyColumn(
            modifier = Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // 1. 顶部汇总卡片（海报 + 标题/季/年/状态胶囊 + 三枚进度统计卡片）
            item(key = "sub_files_summary") {
                CinematicPanel(padding = 14.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .then(
                                    if (onOpenMediaDetail != null) {
                                        Modifier
                                            .clip(RoundedCornerShape(10.dp))
                                            .clickable(onClickLabel = "查看影视详情", onClick = onOpenMediaDetail)
                                    } else {
                                        Modifier
                                    },
                                ),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Box(
                                modifier = Modifier
                                    .width(if (compactHeight) 54.dp else 66.dp)
                                    .height(if (compactHeight) 80.dp else 98.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(Brush.linearGradient(listOf(colors.accent.copy(alpha = 0.35f), Color(0xFF28203A)))),
                                contentAlignment = Alignment.Center,
                            ) {
                                val poster = sub?.poster
                                if (!poster.isNullOrBlank()) {
                                    AsyncImage(
                                        model = poster,
                                        contentDescription = sub.name,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                } else {
                                    Text((sub?.name ?: "MP").take(2), color = Color.White, fontWeight = FontWeight.Bold)
                                }
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = sub?.name?.ifBlank { "订阅 #$subscribeId" } ?: "订阅 #$subscribeId",
                                    color = colors.textPrimary,
                                    fontSize = 18.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    if (isTv && (sub?.season ?: -1) >= 0) {
                                        NativeAdaptiveBadge("S%02d".format(sub!!.season), tint = colors.accent)
                                    }
                                    if (!sub?.year.isNullOrBlank()) {
                                        NativeAdaptiveBadge(sub!!.year)
                                    }
                                    if (!sub?.type.isNullOrBlank()) {
                                        NativeAdaptiveBadge(sub!!.type)
                                    }
                                    val isPaused = sub?.state == "S"
                                    NativeAdaptiveBadge(
                                        text = if (isPaused) "已暂停" else "订阅中",
                                        tint = if (isPaused) colors.warning else Color(0xFF1F9D55),
                                    )
                                }
                            }
                            if (onOpenMediaDetail != null) {
                                Icon(
                                    Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                                    contentDescription = null,
                                    tint = colors.textMuted,
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        }

                        if (onEditRules != null || onSearchNow != null || onOpenMediaDetail != null) {
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                if (onEditRules != null) {
                                    NativeAdaptivePill(
                                        title = "编辑规则",
                                        selected = false,
                                        icon = Icons.Rounded.Edit,
                                        onClick = onEditRules,
                                    )
                                }
                                if (onSearchNow != null) {
                                    NativeAdaptivePill(
                                        title = "立即搜索",
                                        selected = true,
                                        icon = Icons.Rounded.Search,
                                        tint = colors.accent,
                                        onClick = onSearchNow,
                                    )
                                }
                                if (onOpenMediaDetail != null) {
                                    NativeAdaptivePill(
                                        title = "媒体详情",
                                        selected = false,
                                        icon = Icons.Rounded.VideoLibrary,
                                        onClick = onOpenMediaDetail,
                                    )
                                }
                            }
                        }

                        // 三枚进度统计小卡：已下载 / 已入库 / 缺失
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            if (isInitialFilesLoading) {
                                listOf("已下载", "已入库", "缺失").forEach { statLabel ->
                                    Column(
                                        modifier = Modifier
                                            .weight(1f)
                                            .clip(RoundedCornerShape(12.dp))
                                            .background(colors.chipFill.copy(alpha = 0.72f))
                                            .border(0.6.dp, colors.divider, RoundedCornerShape(12.dp))
                                            .padding(horizontal = 10.dp, vertical = 9.dp),
                                        verticalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            Text(statLabel, color = colors.textMuted, fontSize = 12.sp)
                                            NativeSkeletonBlock(
                                                cornerRadius = 4.dp,
                                                role = SkeletonSurfaceRole.Bar,
                                                modifier = Modifier.size(width = 28.dp, height = 12.dp),
                                            )
                                        }
                                        NativeSkeletonBlock(
                                            cornerRadius = 4.dp,
                                            role = SkeletonSurfaceRole.Bar,
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .height(4.dp),
                                        )
                                    }
                                }
                            } else {
                                SubscribeProgressStatCard(
                                    label = "已下载",
                                    valueText = "$downloadedCount/$totalCount",
                                    ratio = downloadedCount.toFloat() / totalCount.toFloat(),
                                    tint = colors.info,
                                    modifier = Modifier.weight(1f),
                                )
                                SubscribeProgressStatCard(
                                    label = "已入库",
                                    valueText = "$libraryCount/$totalCount",
                                    ratio = libraryCount.toFloat() / totalCount.toFloat(),
                                    tint = Color(0xFF1F9D55),
                                    modifier = Modifier.weight(1f),
                                )
                                SubscribeProgressStatCard(
                                    label = "缺失",
                                    valueText = "$missingCount",
                                    ratio = missingCount.toFloat() / totalCount.toFloat(),
                                    tint = colors.warning,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }
                }
            }

            // 2. 模式切换页签（下载文件 / 媒体库文件） + 状态过滤芯片
            item(key = "sub_files_controls") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    NativeSegmentedControl(
                        options = if (isInitialFilesLoading) {
                            listOf("下载文件", "媒体库文件")
                        } else {
                            listOf("下载文件 ($totalDownloadFiles)", "媒体库文件 ($totalLibraryFiles)")
                        },
                        selectedIndex = modeTab,
                        onSelect = { modeTab = it },
                    )
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        val filters = if (isInitialFilesLoading) {
                            listOf(
                                "all" to "全部",
                                "library" to "已入库",
                                "downloaded" to "已下载",
                                "missing" to "待入库",
                            )
                        } else {
                            listOf(
                                "all" to "全部 (${allGroups.size})",
                                "library" to "已入库 ($libraryCount)",
                                "downloaded" to "已下载 (${allGroups.count { episodeStatusKey(it) == "downloaded" }})",
                                "missing" to "待入库 ($missingCount)",
                            )
                        }
                        items(filters) { (key, title) ->
                            NativeAdaptivePill(
                                title = title,
                                selected = statusFilter == key,
                                onClick = { statusFilter = key },
                            )
                        }
                    }
                    inlineFeedback?.let { tip ->
                        Text(
                            text = tip,
                            color = colors.success,
                            fontSize = 12.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            // 3. 分集文件详情卡片列表
            if (isInitialFilesLoading) {
                item(key = "sub_files_loading") {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.FormPanel,
                        count = 3,
                        contentPadding = PaddingValues(0.dp),
                        scrollable = false,
                    )
                }
            } else if (filteredGroups.isEmpty()) {
                item(key = "sub_files_empty") {
                    CinematicPanel(padding = 20.dp, showsShadow = false) {
                        Text(
                            text = "当前筛选条件下暂无匹配的分集记录",
                            color = colors.textMuted,
                            fontSize = 14.sp,
                        )
                    }
                }
            } else {
                items(filteredGroups, key = { "ep_group_${it.episodeKey}" }) { group ->
                    val statusKey = episodeStatusKey(group)
                    val (statusLabel, statusColor) = when (statusKey) {
                        "library" -> "已入库" to Color(0xFF1F9D55)
                        "downloaded" -> "已下载" to colors.info
                        else -> "待入库" to colors.warning
                    }
                    val epCode = if (group.episodeKey <= 0 && !isTv) {
                        if (sub?.type == "电影") "电影" else "正片"
                    } else if (group.episodeKey <= 0) {
                        "正片"
                    } else {
                        "E%02d".format(group.episodeKey)
                    }
                    val epTitle = group.title.ifBlank {
                        if (group.episodeKey <= 0) (sub?.name?.ifBlank { "正片" } ?: "正片") else "第 ${group.episodeKey} 集"
                    }

                    CinematicPanel(padding = 14.dp, showsShadow = false) {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                NativeAdaptiveBadge(epCode, tint = colors.accent)
                                Text(
                                    text = epTitle,
                                    color = colors.textPrimary,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                NativeAdaptiveBadge(statusLabel, tint = statusColor)
                            }

                            if (group.description.isNotBlank()) {
                                Text(
                                    text = group.description,
                                    color = colors.textMuted,
                                    fontSize = 12.sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }

                            if (modeTab == 0) {
                                if (group.download.isEmpty()) {
                                    Text(
                                        text = if (group.library.isNotEmpty()) {
                                            "已完成整理入库（共 ${group.library.size} 个媒体库文件，可切换至「媒体库文件」查看）"
                                        } else {
                                            "暂无下载任务文件"
                                        },
                                        color = colors.textMuted,
                                        fontSize = 12.sp,
                                    )
                                } else {
                                    group.download.forEachIndexed { idx, dl ->
                                        if (idx > 0) HorizontalDivider(color = colors.divider)
                                        DownloadFileEntryCard(
                                            dl = dl,
                                            onCopyPath = ::copyPathToClipboard,
                                        )
                                    }
                                }
                            } else {
                                if (group.library.isEmpty()) {
                                    Text(
                                        text = if (group.download.isNotEmpty()) {
                                            "已下载 ${group.download.size} 个文件，等待整理入库"
                                        } else {
                                            "暂未入库媒体文件"
                                        },
                                        color = colors.textMuted,
                                        fontSize = 12.sp,
                                    )
                                } else {
                                    group.library.forEachIndexed { idx, lib ->
                                        if (idx > 0) HorizontalDivider(color = colors.divider)
                                        key(lib.storage, lib.filePath, lib.itemid) {
                                            LibraryFileEntryCard(
                                                lib = lib,
                                                fallbackTitle = epTitle,
                                                artworkUrl = group.backdrop ?: sub?.poster,
                                                repository = repository,
                                                storages = fileStorages,
                                                onCopyPath = ::copyPathToClipboard,
                                                onOpenBrowser = { url ->
                                                    runCatching {
                                                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                                                    }
                                                },
                                                onPlayMedia = onPlayMedia,
                                                onOpenServerItem = onOpenServerItem,
                                                onFeedback = { inlineFeedback = it },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            item(key = "sub_files_bottom_spacer") {
                Spacer(Modifier.height(18.dp))
            }
        }
        }
        }
    }
}

@Composable
private fun SubscribeProgressStatCard(
    label: String,
    valueText: String,
    ratio: Float,
    tint: Color,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(12.dp))
            .background(colors.chipFill.copy(alpha = 0.72f))
            .border(0.6.dp, colors.divider, RoundedCornerShape(12.dp))
            .padding(horizontal = 10.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(label, color = colors.textMuted, fontSize = 12.sp)
            Text(valueText, color = colors.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(4.dp)
                .clip(CircleShape)
                .background(colors.divider),
        ) {
            if (ratio > 0f) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(ratio.coerceIn(0.06f, 1f))
                        .height(4.dp)
                        .clip(CircleShape)
                        .background(tint),
                )
            }
        }
    }
}


@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DownloadFileEntryCard(
    dl: SubscribeDownloadFileDto,
    onCopyPath: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val resBadge = remember(dl.torrentTitle, dl.filePath) {
        detectResolutionBadge("${dl.torrentTitle} ${dl.filePath}")
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (resBadge != null) {
                NativeAdaptiveBadge(resBadge, tint = colors.accent)
            }
            if (dl.siteName.isNotBlank()) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.chipFill)
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    NativeEntityLogo("site", dl.siteName, size = 14.dp, cornerRadius = 3.dp)
                    Text(dl.siteName, color = colors.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            val dlName = dl.downloader.ifBlank { "默认下载器" }
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.chipFill)
                    .padding(horizontal = 8.dp, vertical = 3.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                NativeEntityLogo("downloader", dl.downloader.ifBlank { "default" }, size = 14.dp, cornerRadius = 3.dp)
                Text(dlName, color = colors.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
            }
        }

        if (dl.torrentTitle.isNotBlank()) {
            Text(
                text = dl.torrentTitle,
                color = colors.textPrimary,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                lineHeight = 18.sp,
            )
        }
        if (dl.hash.isNotBlank()) {
            Text(
                text = "Hash: ${dl.hash}",
                color = colors.textMuted,
                fontSize = 11.sp,
                fontFamily = FontFamily.Monospace,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (dl.filePath.isNotBlank()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(9.dp))
                    .background(colors.surfaceContainerHigh.copy(alpha = 0.65f))
                    .padding(horizontal = 10.dp, vertical = 7.dp),
            ) {
                Text(
                    text = dl.filePath,
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace,
                    lineHeight = 16.sp,
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                NativeAdaptivePill(
                    title = "复制路径",
                    selected = false,
                    icon = Icons.Rounded.ContentCopy,
                    onClick = { onCopyPath(dl.filePath) },
                )
            }
        }
    }
}


/** 订阅文件卡片以实例名称展示，播放请求继续传递完整的不透明引用。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LibraryFileEntryCard(
    lib: SubscribeLibraryFileDto,
    fallbackTitle: String,
    artworkUrl: String?,
    repository: MoviePilotRepository,
    storages: List<StorageConfigDto>,
    onCopyPath: (String) -> Unit,
    onOpenBrowser: (String) -> Unit,
    onPlayMedia: ((MediaPlaybackRequest) -> Unit)?,
    onOpenServerItem: ((itemId: String, server: String, fallbackTitle: String) -> Unit)?,
    onFeedback: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var isDownloadingStorage by remember(lib.storage, lib.filePath) { mutableStateOf(false) }
    val resBadge = remember(lib.filePath) { detectResolutionBadge(lib.filePath) }
    val isServerBacked = !lib.server.isNullOrBlank()
    val entityKind = if (isServerBacked) "mediaserver" else "storage"
    val storageOption = StorageIdentity.find(storages, lib.storage.ifBlank { "local" })
    val entityVal = if (isServerBacked) (lib.serverType ?: lib.server!!) else storageOption?.type ?: lib.storage
    val entityTitle = lib.server ?: storageOption?.name ?: lib.storage.ifBlank { "local" }
    val isHttpUrl = lib.filePath.startsWith("http://", ignoreCase = true) ||
        lib.filePath.startsWith("https://", ignoreCase = true)
    val storagePlayableKind = remember(lib.filePath, isHttpUrl) {
        if (lib.filePath.isNotBlank()) RustCoreBridge.detectMediaKind(lib.filePath, isHttpUrl) else null
    }

    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (resBadge != null) {
                NativeAdaptiveBadge(resBadge, tint = Color(0xFF1F9D55))
            }
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.chipFill)
                    .padding(horizontal = 8.dp, vertical = 3.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                NativeEntityLogo(entityKind, entityVal, size = 14.dp, cornerRadius = 3.dp)
                Text(entityTitle, color = colors.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
            }
        }

        if (lib.filePath.isNotBlank()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(9.dp))
                    .background(colors.surfaceContainerHigh.copy(alpha = 0.65f))
                    .padding(horizontal = 10.dp, vertical = 7.dp),
            ) {
                Text(
                    text = lib.filePath,
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace,
                    lineHeight = 16.sp,
                )
            }
        }

        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (lib.filePath.isNotBlank()) {
                NativeAdaptivePill(
                    title = "复制路径",
                    selected = false,
                    icon = Icons.Rounded.ContentCopy,
                    onClick = { onCopyPath(lib.filePath) },
                )
                if (isHttpUrl) {
                    NativeAdaptivePill(
                        title = "打开链接",
                        selected = false,
                        icon = Icons.Rounded.OpenInBrowser,
                        onClick = { onOpenBrowser(lib.filePath) },
                    )
                }
            }

            if (!lib.server.isNullOrBlank() && !lib.itemid.isNullOrBlank()) {
                if (onPlayMedia != null) {
                    NativeAdaptivePill(
                        title = "立即播放",
                        selected = true,
                        icon = Icons.Rounded.PlayArrow,
                        tint = colors.accent,
                        onClick = {
                            scope.launch {
                                val manifest = repository.fetchVideoStreamInfo(lib.itemid!!, lib.server)
                                if (manifest != null) {
                                    val lrc = manifest.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                    onPlayMedia(
                                        MediaPlaybackRequest(
                                            url = manifest.contentUrl,
                                            title = manifest.title.ifBlank { fallbackTitle },
                                            subtitle = lib.server!!,
                                            artworkUrl = artworkUrl,
                                            isAudio = manifest.mediaType == "audio",
                                            lyricsLrc = lrc,
                                            headers = manifest.headers,
                                            sameOriginHeaders = manifest.sameOriginHeaders,
                                            streamHeaders = manifest.streamHeaders,
                                            proxyFallbackUrl = manifest.proxyFallbackUrl,
                                            activeRouteKind = manifest.activeRouteKind,
                                            fallbackRoutes = manifest.fallbackRoutes,
                                            originUrl = manifest.originUrl,
                                            itemId = manifest.itemId,
                                            server = manifest.server,
                                            serverType = manifest.serverType,
                                            mediaSourceId = manifest.mediaSourceId.orEmpty(),
                                            playSessionId = manifest.playSessionId, playbackLease = manifest.playbackLease,
                                            progressSyncMode = manifest.progressSyncMode,
                                            resumePositionMs = manifest.resumePositionMs,
                                            chapters = manifest.chapters,
                                            subtitles = manifest.subtitles.map {
                                                SubtitleTrackItem(it.subtitleId, it.title, it.language, it.url)
                                            },
                                        ),
                                    )
                                } else {
                                    onFeedback("暂无法从 ${lib.server} 获取播放流")
                                }
                            }
                        },
                    )
                }
                if (onOpenServerItem != null) {
                    NativeAdaptivePill(
                        title = "媒体库详情",
                        selected = false,
                        icon = Icons.Rounded.VideoLibrary,
                        onClick = { onOpenServerItem(lib.itemid!!, lib.server!!, fallbackTitle) },
                    )
                }
            } else if (lib.itemid.isNullOrBlank() && storagePlayableKind != null && onPlayMedia != null) {
                // 当无媒体库 itemid 时，回退为远程存储下载缓存直放或 HTTP 直链播放
                NativeAdaptivePill(
                    title = if (isDownloadingStorage) "拉取中…" else "立即播放",
                    selected = true,
                    icon = Icons.Rounded.PlayArrow,
                    tint = colors.accent,
                    onClick = {
                        if (isDownloadingStorage) return@NativeAdaptivePill
                        if (isHttpUrl) {
                            onPlayMedia(
                                MediaPlaybackRequest(
                                    url = lib.filePath,
                                    title = fallbackTitle,
                                    subtitle = entityTitle,
                                    artworkUrl = artworkUrl,
                                    isAudio = storagePlayableKind == "audio",
                                    headers = repository.buildPlaybackHeaders(lib.filePath),
                                ),
                            )
                        } else {
                            scope.launch {
                                isDownloadingStorage = true
                                val targetStorage = lib.storage.ifBlank { "local" }
                                val fileName = lib.filePath.substringAfterLast('/').ifBlank { fallbackTitle }
                                val safeName = fileName.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fa5]"), "_")
                                val cacheDir = java.io.File(context.cacheDir, "mp_storage_playback").apply { mkdirs() }
                                val destFile = java.io.File(cacheDir, "${java.util.UUID.randomUUID()}_$safeName")
                                val resolved = repository.resolveStoragePlayback(
                                    storage = targetStorage,
                                    path = lib.filePath,
                                    destFile = destFile,
                                    fallbackKind = storagePlayableKind,
                                )
                                currentCoroutineContext().ensureActive()
                                isDownloadingStorage = false
                                if (resolved != null) {
                                    val lrc = resolved.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                                    currentCoroutineContext().ensureActive()
                                    onPlayMedia(
                                        MediaPlaybackRequest(
                                            url = resolved.url,
                                            title = fallbackTitle.ifBlank { fileName.substringBeforeLast('.').ifBlank { fileName } },
                                            subtitle = "$targetStorage · ${lib.filePath}",
                                            artworkUrl = artworkUrl,
                                            isAudio = resolved.isAudio,
                                            lyricsLrc = lrc,
                                            headers = resolved.headers,
                                            sameOriginHeaders = resolved.sameOriginHeaders,
                                            streamHeaders = resolved.streamHeaders,
                                            originUrl = resolved.originUrl,
                                            proxyFallbackUrl = resolved.proxyFallbackUrl,
                                            activeRouteKind = resolved.activeRouteKind,
                                            fallbackRoutes = resolved.fallbackRoutes,
                                            itemId = resolved.itemId,
                                            isSessionBound = !resolved.isStrmDirect,
                                            fileName = resolved.fileName,
                                            isoHint = com.moviepilot.media.bluray.isIsoTarget(resolved.strmUrl),
                                            probeDisc = resolved.strmUrl != null,
                                            tempFilePath = resolved.tempFilePath,
                                        ),
                                    )
                                } else {
                                    onFeedback("无法从存储（$targetStorage）拉取该媒体文件")
                                }
                            }
                        }
                    },
                )
            }
        }
    }
}

// ==================== 订阅历史（对齐 Web SubscribeHistoryDialog） ====================

private val SUBSCRIBE_HISTORY_TYPES = listOf("电影", "电视剧", "音乐")
private const val SUBSCRIBE_HISTORY_PAGE_SIZE = 30

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SubscribeHistoryScreen(
    repository: MoviePilotRepository,
    initialType: String = "电影",
    onBack: () -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit = {},
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val haptic = LocalHapticFeedback.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val cardCols = AdaptiveDeviceLayout.cardGridColumns()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    val historyTypes = SUBSCRIBE_HISTORY_TYPES.filter { repository.allowsMediaType(it) }
    var selectedType by rememberSaveable(initialType) {
        mutableStateOf(if (initialType in historyTypes) initialType else "电影")
    }
    var items by remember { mutableStateOf<List<SubscribeItemDto>>(emptyList()) }
    var currentPage by remember { mutableIntStateOf(1) }
    var hasMore by remember { mutableStateOf(false) }
    var isLoading by remember { mutableStateOf(true) }
    var isRefreshing by remember { mutableStateOf(false) }
    var isLoadingMore by remember { mutableStateOf(false) }
    var loadFailed by remember { mutableStateOf(false) }
    var reloadTrigger by remember { mutableIntStateOf(0) }
    var generation by remember { mutableIntStateOf(0) }
    var reSubscribingId by remember { mutableIntStateOf(-1) }
    var confirmDeleteItem by remember { mutableStateOf<SubscribeItemDto?>(null) }

    /** 音乐策略改变时退出保留的历史页签并废弃旧请求。 */
    LaunchedEffect(musicFeatureEnabled) {
        if (!musicFeatureEnabled && selectedType == "音乐") { selectedType = "电影"; items = emptyList(); generation += 1 }
    }
    suspend fun loadFirstPage(targetType: String, showSkeleton: Boolean) {
        if (!repository.allowsMediaType(targetType)) { selectedType = "电影"; return }
        generation += 1
        val myGen = generation
        if (showSkeleton) isLoading = true
        isLoadingMore = false
        loadFailed = false
        val result = repository.fetchSubscribeHistory(
            mtype = targetType,
            page = 1,
            count = SUBSCRIBE_HISTORY_PAGE_SIZE,
        )
        if (myGen != generation) return
        result.fold(
            onSuccess = { loaded ->
                items = loaded
                currentPage = 2
                hasMore = loaded.size >= SUBSCRIBE_HISTORY_PAGE_SIZE
                loadFailed = false
            },
            onFailure = {
                if (items.isEmpty()) loadFailed = true
            },
        )
        isLoading = false
        isRefreshing = false
    }

    suspend fun loadNextPageIfNeeded() {
        if (!hasMore || isLoading || isLoadingMore) return
        val myGen = generation
        val targetType = selectedType
        val targetPage = currentPage
        isLoadingMore = true
        val result = repository.fetchSubscribeHistory(
            mtype = targetType,
            page = targetPage,
            count = SUBSCRIBE_HISTORY_PAGE_SIZE,
        )
        if (myGen != generation) return
        result.onSuccess { pageItems ->
            if (pageItems.isEmpty()) {
                hasMore = false
            } else {
                val existingIds = items.asSequence().map { it.id }.toHashSet()
                val appended = pageItems.filter { it.id !in existingIds }
                items = items + appended
                currentPage = targetPage + 1
                hasMore = pageItems.size >= SUBSCRIBE_HISTORY_PAGE_SIZE && appended.isNotEmpty()
            }
        }
        isLoadingMore = false
    }

    LaunchedEffect(selectedType, reloadTrigger) {
        items = emptyList()
        loadFirstPage(targetType = selectedType, showSkeleton = true)
    }

    ExpressiveTintedScaffold(
        title = "订阅历史",
        onBack = onBack,
        headerExtra = {
            ExpressivePillTabRow(
                tabs = historyTypes,
                selectedIndex = historyTypes.indexOf(selectedType).coerceAtLeast(0),
                onSelect = { idx -> selectedType = historyTypes[idx] },
                onTintedHeader = true,
            )
        },
    ) {
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = {
                isRefreshing = true
                scope.launch { loadFirstPage(targetType = selectedType, showSkeleton = false) }
            },
            modifier = Modifier.fillMaxSize(),
        ) {
            when {
                isLoading && items.isEmpty() -> {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.PosterRow,
                        count = 5,
                        columns = cardCols,
                        contentPadding = PaddingValues(
                            start = margin,
                            end = margin,
                            top = 12.dp,
                            bottom = bottomOverlayInset + 20.dp,
                        ),
                    )
                }

                loadFailed && items.isEmpty() -> {
                    SubscribeHistoryStatusList(
                        margin = margin,
                        bottomPadding = bottomOverlayInset + 20.dp,
                        headline = "暂时无法载入订阅历史",
                        description = "请检查网络连接或稍后重试。",
                        retryLabel = "重试",
                        onRetry = { reloadTrigger += 1 },
                    )
                }

                items.isEmpty() -> {
                    SubscribeHistoryStatusList(
                        margin = margin,
                        bottomPadding = bottomOverlayInset + 20.dp,
                        headline = "没有已完成的订阅",
                        description = "完成的订阅会显示在这里",
                    )
                }

                else -> {
                    LazyColumn(
                        contentPadding = PaddingValues(
                            start = margin,
                            end = margin,
                            top = 12.dp,
                            bottom = bottomOverlayInset + 24.dp,
                        ),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        items(items, key = { "${selectedType}-${it.id}" }) { sub ->
                            if (sub.id == items.lastOrNull()?.id && hasMore) {
                                LaunchedEffect(sub.id, items.size) {
                                    loadNextPageIfNeeded()
                                }
                            }
                            SubscribeHistoryItemCard(
                                item = sub,
                                isReSubscribing = reSubscribingId == sub.id,
                                busy = reSubscribingId != -1,
                                onOpenDetail = {
                                    sub.toHistoryMediaCardOrNull()?.let(onOpenMedia)
                                },
                                onReSubscribe = {
                                    if (reSubscribingId != -1) return@SubscribeHistoryItemCard
                                    reSubscribingId = sub.id
                                    scope.launch {
                                        val (ok, msg) = repository.reSubscribeFromHistory(
                                            item = sub,
                                            fallbackType = selectedType,
                                        )
                                        reSubscribingId = -1
                                        snackbar?.showSnackbar(msg)
                                    }
                                },
                                onDelete = { confirmDeleteItem = sub },
                            )
                        }
                        if (isLoadingMore) {
                            item(key = "history-loading-more") {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(vertical = 8.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text("正在加载更多…", color = colors.textSecondary, fontSize = 12.sp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    confirmDeleteItem?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDeleteItem = null },
            title = { Text("删除订阅历史") },
            text = { Text("确认删除「${target.historyDisplayTitle()}」的订阅历史记录吗？") },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDeleteItem = null
                        scope.launch {
                            val ok = repository.deleteSubscribeHistory(target.id)
                            if (ok) {
                                items = items.filterNot { it.id == target.id }
                                generation += 1
                                currentPage = (items.size / SUBSCRIBE_HISTORY_PAGE_SIZE) + 1
                                snackbar?.showSnackbar("已删除「${target.historyDisplayTitle()}」的订阅历史记录")
                            } else {
                                snackbar?.showSnackbar("删除订阅历史失败，请稍后重试")
                            }
                        }
                    },
                ) {
                    Text("删除", color = colors.danger, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmDeleteItem = null }) {
                    Text("取消")
                }
            },
        )
    }
}

@Composable
private fun SubscribeHistoryStatusList(
    margin: androidx.compose.ui.unit.Dp,
    bottomPadding: androidx.compose.ui.unit.Dp,
    headline: String,
    description: String,
    retryLabel: String? = null,
    onRetry: (() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    LazyColumn(
        contentPadding = PaddingValues(
            start = margin,
            end = margin,
            top = 12.dp,
            bottom = bottomPadding,
        ),
        modifier = Modifier.fillMaxSize(),
    ) {
        item {
            CinematicPanel(padding = 28.dp, showsShadow = false) {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.History,
                        contentDescription = null,
                        tint = colors.textMuted,
                        modifier = Modifier.size(36.dp),
                    )
                    Text(
                        text = headline,
                        color = colors.textPrimary,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = description,
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                        textAlign = TextAlign.Center,
                    )
                    if (retryLabel != null && onRetry != null) {
                        NativeAdaptivePill(
                            title = retryLabel,
                            selected = true,
                            icon = Icons.Rounded.Refresh,
                            tint = colors.accent,
                            onClick = onRetry,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SubscribeHistoryItemCard(
    item: SubscribeItemDto,
    isReSubscribing: Boolean,
    busy: Boolean,
    onOpenDetail: () -> Unit,
    onReSubscribe: () -> Unit,
    onDelete: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val isMusic = item.type == "音乐"
    val canOpenDetail = item.toHistoryMediaCardOrNull() != null

    CinematicPanel(
        padding = 14.dp,
        modifier = if (canOpenDetail) Modifier.clickable(onClick = onOpenDetail) else Modifier,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Box(
                modifier = Modifier
                    .width(68.dp)
                    .height(if (isMusic) 68.dp else 102.dp)
                    .clip(RoundedCornerShape(11.dp))
                    .background(Brush.linearGradient(listOf(colors.accent.copy(alpha = 0.32f), Color(0xFF28203A)))),
                contentAlignment = Alignment.Center,
            ) {
                if (!item.poster.isNullOrBlank()) {
                    AsyncImage(
                        model = item.poster,
                        contentDescription = item.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Text(item.name.take(2), color = Color.White, fontWeight = FontWeight.Bold)
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = item.name,
                        color = colors.textPrimary,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (item.type == "电视剧" && (item.season ?: -1) >= 0) {
                        NativeAdaptiveBadge(
                            text = "第 ${item.season} 季",
                            tint = colors.accent,
                        )
                    }
                }

                val metaText = listOfNotNull(
                    item.date.takeIf(String::isNotBlank),
                    item.year.takeIf(String::isNotBlank),
                ).joinToString(" · ")
                if (metaText.isNotBlank() || item.vote > 0.0) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (metaText.isNotBlank()) {
                            Text(
                                text = metaText,
                                color = colors.textSecondary,
                                fontSize = 12.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (item.vote > 0.0) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(
                                    Icons.Rounded.Star,
                                    contentDescription = null,
                                    tint = Color(0xFFFFC845),
                                    modifier = Modifier.size(12.dp),
                                )
                                Text(
                                    text = " ${String.format("%.1f", item.vote)}",
                                    color = colors.warning,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }
                    }
                }

                if (item.description.isNotBlank()) {
                    Text(
                        text = item.description,
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    NativeAdaptivePill(
                        title = if (isReSubscribing) "重新订阅中…" else "重新订阅",
                        selected = false,
                        icon = Icons.Rounded.Replay,
                        tint = colors.accent,
                        onClick = { if (!busy) onReSubscribe() },
                    )
                    Spacer(Modifier.weight(1f))
                    Box(
                        modifier = Modifier
                            .minimumInteractiveComponentSize()
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(colors.danger.copy(alpha = if (colors.isDark) 0.16f else 0.11f))
                            .clickable(enabled = !busy, onClick = onDelete),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Delete,
                            contentDescription = "删除订阅历史",
                            tint = colors.danger,
                            modifier = Modifier.size(17.dp),
                        )
                    }
                }
            }
        }
    }
}

/** 历史记录保留明确指定的第零季，未指定时仅展示片名。 */
private fun SubscribeItemDto.historyDisplayTitle(): String =
    if (type == "电视剧" && (season ?: -1) >= 0) "$name 第 $season 季" else name

/** 订阅是否具备进入影片详情页所需的媒体身份（音乐订阅与缺少数据源 ID 的旧订阅不支持）。 */
private fun SubscribeItemDto.canOpenMediaDetail(): Boolean =
    type != "音乐" && mediaId.isNotBlank()

/** 把订阅条目转成影片详情页入参，卡片菜单「查看影视详情」与文件详情弹窗汇总卡共用。 */
private fun SubscribeItemDto.toDetailMediaCard(): MediaCardItem = MediaCardItem(
    title = name,
    year = year,
    type = type,
    posterPath = poster,
    backdropPath = backdrop,
    voteAverage = vote,
    source = mediaSource,
    mediaId = mediaId,
    season = season,
)

private fun SubscribeItemDto.toHistoryMediaCardOrNull(): MediaCardItem? {
    if (type == "音乐") return null
    val rawId = mediaId.trim()
    if (rawId.isEmpty()) return null
    val src = mediaSource.ifBlank { "themoviedb" }
    val tmdb = if (src == "themoviedb" || src == "tmdb") rawId.removePrefix("tmdb:").toIntOrNull() else null
    val douban = if (src == "douban") rawId.removePrefix("douban:") else null
    val bangumi = if (src == "bangumi") rawId.removePrefix("bangumi:").toIntOrNull() else null
    return MediaCardItem(
        title = name,
        year = year,
        type = type.ifBlank { "电影" },
        overview = description,
        posterPath = poster,
        backdropPath = backdrop ?: poster,
        voteAverage = vote,
        source = src,
        tmdbId = tmdb,
        doubanId = douban,
        bangumiId = bangumi,
        mediaId = rawId,
        season = season,
    )
}

/** 从社区订阅分享的原始 JSON 与字段中提取 2~3 枚精简规则摘要徽标（分辨率/画质、洗版、总集数或季号）。 */
private fun extractSubscribeShareRuleBadges(share: MediaCardItem): List<Pair<String, Boolean>> {
    val obj = share.rawJson.takeIf { it.isNotBlank() }?.let { raw ->
        runCatching { org.json.JSONObject(raw) }.getOrNull()
    }
    fun str(key: String): String =
        obj?.optString(key, "")?.trim()?.takeUnless { it.equals("null", ignoreCase = true) }.orEmpty()

    val badges = mutableListOf<Pair<String, Boolean>>()
    val rawRes = str("resolution")
    if (rawRes.isNotEmpty()) {
        val normRes = MoviePilotRepository.normalizeSubscribeFilterOption("resolution", rawRes)
        val resLabel = SUBSCRIBE_RESOLUTION_OPTIONS.firstOrNull { it.first == normRes }?.second
            ?.takeIf { it != "全部" }
            ?: rawRes.take(12)
        badges += resLabel to true
    } else {
        val rawQuality = str("quality")
        if (rawQuality.isNotEmpty()) {
            val normQ = MoviePilotRepository.normalizeSubscribeFilterOption("quality", rawQuality)
            val qLabel = SUBSCRIBE_QUALITY_OPTIONS.firstOrNull { it.first == normQ }?.second
                ?.takeIf { it != "全部" }
                ?: rawQuality.take(12)
            badges += qLabel to true
        }
    }

    val bestVersion = obj?.let {
        it.optBoolean("best_version", false) || it.optInt("best_version", 0) == 1
    } == true
    if (bestVersion) {
        badges += "洗版" to true
    }

    val totalEpisode = obj?.optInt("total_episode", 0) ?: 0
    if (totalEpisode > 0) {
        badges += "共 ${totalEpisode} 集" to false
    } else if (share.season != null && MoviePilotRepository.isTvType(share.type)) {
        badges += "S%02d".format(share.season) to false
    } else if (share.year.isNotBlank() && badges.size < 2) {
        badges += share.year to false
    }

    if (badges.size < 3) {
        val rawEffect = str("effect")
        if (rawEffect.isNotEmpty()) {
            val normEff = MoviePilotRepository.normalizeSubscribeFilterOption("effect", rawEffect)
            val effLabel = SUBSCRIBE_EFFECT_OPTIONS.firstOrNull { it.first == normEff }?.second
                ?.takeIf { it != "全部" }
                ?: rawEffect.take(10)
            badges += effLabel to false
        }
    }
    return badges.take(3)
}
