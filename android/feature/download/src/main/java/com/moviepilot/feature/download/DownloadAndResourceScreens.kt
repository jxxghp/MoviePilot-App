package com.moviepilot.feature.download

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.FilterList
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.SwapVert
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Tv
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
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormSection
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeInlineChipRowSkeleton
import com.moviepilot.designsystem.NativeNetworkEntityLogo
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.DirectoryConfigDto
import com.moviepilot.rustbridge.DownloadTaskDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.ResourceFilterResultDto
import com.moviepilot.rustbridge.ResourceGroupDto
import com.moviepilot.rustbridge.ResourceItemDto
import com.moviepilot.rustbridge.ResourceSearchBusinessException
import com.moviepilot.rustbridge.ResourceSearchStreamProgress
import com.moviepilot.rustbridge.ServiceConfigDto
import com.moviepilot.rustbridge.SiteItemDto
import com.moviepilot.rustbridge.StorageConfigDto
import com.moviepilot.rustbridge.StorageIdentity
import java.io.InterruptedIOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * 站点资源搜索与浏览页（统一升级为 `ExpressiveTintedScaffold`）：
 * - 搜索胶囊内嵌真实站点 Favicon 多选器与搜索/浏览按钮
 * - Rust `filter_and_group_resources` 9 维级联筛选与同规格分组
 * - 下载确认弹窗真实读取系统下载器与目录映射、支持同组任意种子源切换、展示下载器/存储品牌图标并真实调用 `POST /api/v1/download/add`
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun ResourceSearchScreen(
    repository: MoviePilotRepository,
    initialKeyword: String = "",
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val snackbar = LocalSnackbarHostState.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()
    val keyboardController = LocalSoftwareKeyboardController.current

    var keyword by rememberSaveable { mutableStateOf(initialKeyword) }
    var sites by remember { mutableStateOf<List<SiteItemDto>>(emptyList()) }
    val siteIcons = remember { mutableStateMapOf<Int, String>() }
    val siteIconsByName = remember { mutableStateMapOf<String, String>() }
    var siteScopeMode by rememberSaveable { mutableStateOf("default") } // default | all | custom
    var selectedBrowseSiteIds by rememberSaveable { mutableStateOf<Set<Int>>(emptySet()) }
    var showSiteMenu by remember { mutableStateOf(false) }
    var showSitePickerSheet by remember { mutableStateOf(false) }

    var rawItems by remember { mutableStateOf<List<ResourceItemDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var currentPage by remember { mutableIntStateOf(1) }
    var hasMorePages by remember { mutableStateOf(false) }
    var isLoadingMore by remember { mutableStateOf(false) }
    var isStreamingSearch by remember { mutableStateOf(false) }
    var streamProgressText by remember { mutableStateOf<String?>(null) }
    var streamProgressValue by remember { mutableStateOf<Double?>(null) }
    var streamTotalCount by remember { mutableStateOf(0) }
    var streamFilteredEmptyMessage by remember { mutableStateOf<String?>(null) }
    var searchError by remember { mutableStateOf<String?>(null) }
    var searchJob by remember { mutableStateOf<Job?>(null) }
    var sortMode by rememberSaveable { mutableStateOf("seeders") } // seeders | size_desc | size_asc | group_count
    var showSortMenu by remember { mutableStateOf(false) }
    var showAllFiltersSheet by remember { mutableStateOf(false) }

    // 9 维 + 季集全多选状态（点击选项保持菜单展开连续勾选，点击清空自动收起，对齐 #67）
    var selectedSitesFilter by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedResolutions by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedPromotions by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedVideoEncodes by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedEditions by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedResourceTypes by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedAudioEncodes by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedTeams by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedLabels by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selectedSeasons by remember { mutableStateOf<Set<String>>(emptySet()) }
    var openFacetMenuKey by remember { mutableStateOf<String?>(null) }

    var selectedGroupForDownload by remember { mutableStateOf<ResourceGroupDto?>(null) }
    var downloadToast by remember { mutableStateOf<Pair<Boolean, String>?>(null) }

    val sortLabels = remember {
        listOf(
            "seeders" to "做种最多",
            "size_desc" to "体积最大",
            "size_asc" to "体积最小",
            "group_count" to "同源最多",
        )
    }

    val activeSites = remember(sites) { sites.filter { it.isActive } }

    fun resolvedSearchSiteIds(
        mode: String = siteScopeMode,
        customIds: Set<Int> = selectedBrowseSiteIds,
    ): List<Int> = when (mode) {
        "all" -> activeSites.map { it.id }
        "custom" -> customIds.sorted()
        else -> emptyList()
    }

    fun clearAllFacetFilters() {
        selectedSitesFilter = emptySet()
        selectedResolutions = emptySet()
        selectedPromotions = emptySet()
        selectedVideoEncodes = emptySet()
        selectedEditions = emptySet()
        selectedResourceTypes = emptySet()
        selectedAudioEncodes = emptySet()
        selectedTeams = emptySet()
        selectedLabels = emptySet()
        selectedSeasons = emptySet()
    }

    /** 只接受最后一次搜索的结果；关键词搜索优先通过 SSE 边搜边渲染，网络异常自动回退普通接口，失败且未收到新结果时保留此前结果。 */
    fun triggerSearch(
        mode: String = siteScopeMode,
        customIds: Set<Int> = selectedBrowseSiteIds,
    ) {
        val term = keyword
        val idsList = resolvedSearchSiteIds(mode, customIds)
        val useStream = term.isNotBlank()
        val previousItems = rawItems
        searchJob?.cancel()
        isLoading = true
        currentPage = 1
        hasMorePages = false
        isLoadingMore = false
        isStreamingSearch = useStream
        streamProgressText = if (useStream) "正在搜索站点资源…" else null
        streamProgressValue = null
        streamTotalCount = 0
        streamFilteredEmptyMessage = null
        searchError = null
        if (useStream) {
            rawItems = emptyList()
        }
        searchJob = scope.launch {
            var receivedAnyUpdate = false
            try {
                if (useStream) {
                    val finalResults = repository.streamSearchResources(term, idsList) { snapshot: ResourceSearchStreamProgress ->
                        if (!isActive) return@streamSearchResources
                        receivedAnyUpdate = receivedAnyUpdate || snapshot.items.isNotEmpty() || snapshot.finalResultApplied
                        rawItems = snapshot.items
                        streamProgressText = snapshot.progressText ?: streamProgressText
                        streamProgressValue = snapshot.progressValue ?: streamProgressValue
                        streamTotalCount = maxOf(snapshot.totalItems, snapshot.items.size)
                        streamFilteredEmptyMessage = snapshot.filteredEmptyMessage
                    }
                    if (isActive) {
                        rawItems = finalResults
                        streamTotalCount = maxOf(streamTotalCount, finalResults.size)
                        hasMorePages = finalResults.size >= 20
                    }
                } else {
                    val fetched = repository.searchResources(term, idsList, page = 1)
                    val first = sites.firstOrNull { it.isActive }
                    val results = if (fetched.isEmpty() && idsList.isEmpty() && first != null) {
                        repository.searchResources("", listOf(first.id), page = 1)
                    } else {
                        fetched
                    }
                    if (isActive) {
                        rawItems = results
                        hasMorePages = results.size >= 15
                    }
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (business: ResourceSearchBusinessException) {
                if (isActive) {
                    searchError = business.message ?: "资源搜索失败"
                }
            } catch (_: InterruptedIOException) {
                if (isActive) {
                    if (useStream && !receivedAnyUpdate && rawItems.isEmpty()) rawItems = previousItems
                    searchError = "资源搜索超时，请重试"
                }
            } catch (_: Exception) {
                if (isActive) {
                    if (useStream && !receivedAnyUpdate && rawItems.isEmpty()) rawItems = previousItems
                    searchError = "资源搜索失败，请重试"
                }
            } finally {
                if (isActive) {
                    isLoading = false
                    isStreamingSearch = false
                }
            }
        }
    }

    LaunchedEffect(Unit) {
        val loadedSites = repository.fetchSites(includeUserData = false)
        sites = loadedSites
        if (searchJob == null) triggerSearch()
        val iconSemaphore = kotlinx.coroutines.sync.Semaphore(4)
        loadedSites.forEach { s ->
            repository.resolveImageUrl(s.iconUrl)?.let {
                siteIcons[s.id] = it
                siteIconsByName[s.name] = it
            }
            if (!siteIcons.containsKey(s.id)) {
                launch {
                    iconSemaphore.acquire()
                    try {
                        repository.fetchSiteIcon(s.id)?.let { raw ->
                            val resolved = repository.resolveImageUrl(raw) ?: raw
                            siteIcons[s.id] = resolved
                            siteIconsByName[s.name] = resolved
                        }
                    } finally {
                        iconSemaphore.release()
                    }
                }
            }
        }
    }

    val seasonOptions = remember(rawItems) {
        rawItems.mapNotNull { it.seasonEpisode.trim().takeIf { s -> s.isNotEmpty() } }
            .distinct()
            .sorted()
    }

    val seasonFilteredRawItems = remember(rawItems, selectedSeasons) {
        if (selectedSeasons.isEmpty()) {
            rawItems
        } else {
            rawItems.filter { item ->
                val se = item.seasonEpisode.trim()
                se.isNotEmpty() && selectedSeasons.any { it.equals(se, ignoreCase = true) }
            }
        }
    }

    val filterResult: ResourceFilterResultDto = remember(
        seasonFilteredRawItems,
        selectedSitesFilter,
        selectedResolutions,
        selectedPromotions,
        selectedVideoEncodes,
        selectedEditions,
        selectedResourceTypes,
        selectedAudioEncodes,
        selectedTeams,
        selectedLabels,
    ) {
        // 使用严格 camelCase 键构造 Rust 9 维多选筛选 JSON；不把远端搜索关键词再次传入本地子串过滤，避免误杀英文标题种子（#59）
        val criteriaObj = kotlinx.serialization.json.buildJsonObject {
            if (selectedSitesFilter.isNotEmpty()) {
                put("sites", kotlinx.serialization.json.JsonArray(selectedSitesFilter.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedResolutions.isNotEmpty()) {
                put("resolutions", kotlinx.serialization.json.JsonArray(selectedResolutions.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedPromotions.isNotEmpty()) {
                put("promotions", kotlinx.serialization.json.JsonArray(selectedPromotions.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedVideoEncodes.isNotEmpty()) {
                put("videoEncodes", kotlinx.serialization.json.JsonArray(selectedVideoEncodes.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedEditions.isNotEmpty()) {
                put("editions", kotlinx.serialization.json.JsonArray(selectedEditions.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedResourceTypes.isNotEmpty()) {
                put("resourceTypes", kotlinx.serialization.json.JsonArray(selectedResourceTypes.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedAudioEncodes.isNotEmpty()) {
                put("audioEncodes", kotlinx.serialization.json.JsonArray(selectedAudioEncodes.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedTeams.isNotEmpty()) {
                put("teams", kotlinx.serialization.json.JsonArray(selectedTeams.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
            if (selectedLabels.isNotEmpty()) {
                put("labels", kotlinx.serialization.json.JsonArray(selectedLabels.map { kotlinx.serialization.json.JsonPrimitive(it) }))
            }
        }
        repository.filterResourcesWithRust(seasonFilteredRawItems, criteriaObj.toString())
    }

    val displayedGroups = remember(filterResult.groups, sortMode) {
        when (sortMode) {
            "size_desc" -> filterResult.groups.sortedByDescending { it.primary.size }
            "size_asc" -> filterResult.groups.sortedBy { it.primary.size }
            "group_count" -> filterResult.groups.sortedByDescending { it.items.size }
            else -> filterResult.groups.sortedByDescending { it.totalSeeders }
        }
    }

    val activeFilterCount = selectedSitesFilter.size +
        selectedResolutions.size +
        selectedPromotions.size +
        selectedVideoEncodes.size +
        selectedEditions.size +
        selectedResourceTypes.size +
        selectedAudioEncodes.size +
        selectedTeams.size +
        selectedLabels.size +
        selectedSeasons.size

    val hasNonDefaultSiteScope = siteScopeMode != "default" &&
        (siteScopeMode == "all" || selectedBrowseSiteIds.isNotEmpty())
    val browseSiteLabel = when (siteScopeMode) {
        "all" -> "全站"
        "custom" -> when (selectedBrowseSiteIds.size) {
            0 -> "默认"
            1 -> sites.firstOrNull { it.id == selectedBrowseSiteIds.first() }?.name ?: "1站"
            else -> "${selectedBrowseSiteIds.size}站"
        }
        else -> "默认"
    }
    val currentSortLabel = sortLabels.firstOrNull { it.first == sortMode }?.second ?: "做种最多"

    @Composable
    fun FacetMultiSelectMenuPill(
        menuKey: String,
        title: String,
        options: List<String>,
        selection: Set<String>,
        onSelectionChange: (Set<String>) -> Unit,
        showSiteLogo: Boolean = false,
    ) {
        if (options.isEmpty() && selection.isEmpty()) return
        val mergedOptions = remember(options, selection) {
            (options + selection).distinct()
        }
        val count = selection.size
        val pillTitle = if (count > 0) "$title $count" else title
        Box {
            NativeAdaptivePill(
                title = pillTitle,
                selected = count > 0 || openFacetMenuKey == menuKey,
                onClick = { openFacetMenuKey = if (openFacetMenuKey == menuKey) null else menuKey },
            )
            DropdownMenu(
                expanded = openFacetMenuKey == menuKey,
                onDismissRequest = { if (openFacetMenuKey == menuKey) openFacetMenuKey = null },
                modifier = Modifier.heightIn(max = 360.dp),
            ) {
                mergedOptions.forEach { opt ->
                    val chosen = opt in selection
                    DropdownMenuItem(
                        leadingIcon = if (showSiteLogo) {
                            {
                                NativeNetworkEntityLogo(
                                    imageUrl = siteIconsByName[opt],
                                    kind = "site",
                                    value = opt,
                                    size = 16.dp,
                                    cornerRadius = 4.dp,
                                )
                            }
                        } else null,
                        text = {
                            Text(
                                opt,
                                fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal,
                            )
                        },
                        trailingIcon = if (chosen) {
                            { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                        } else null,
                        onClick = {
                            // 保持菜单展开以支持连续多选（#67）
                            onSelectionChange(if (chosen) selection - opt else selection + opt)
                        },
                    )
                }
                if (count > 0) {
                    HorizontalDivider()
                    DropdownMenuItem(
                        text = { Text("清空$title", color = colors.danger) },
                        onClick = {
                            onSelectionChange(emptySet())
                            openFacetMenuKey = null
                        },
                    )
                }
            }
        }
    }

    ExpressiveTintedScaffold(
        title = if (filterResult.filteredCount > 0) "站点资源 (${filterResult.filteredCount})" else "站点资源",
        onBack = onBack,
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Spacer(Modifier.height(14.dp))

            // 搜索与多选站点浏览输入栏
            CinematicPanel(padding = 8.dp, cornerRadius = 24.dp, showsShadow = false, modifier = Modifier.padding(horizontal = margin)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.padding(start = 8.dp, end = 2.dp),
                ) {
                    Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                    Box(modifier = Modifier.weight(1f)) {
                        if (keyword.isEmpty()) Text("输入关键词，留空可浏览站点", color = colors.textMuted, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        BasicTextField(
                            value = keyword,
                            onValueChange = { keyword = it },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                            keyboardActions = KeyboardActions(
                                onSearch = {
                                    keyboardController?.hide()
                                    triggerSearch()
                                },
                            ),
                            textStyle = TextStyle(color = colors.textPrimary, fontSize = 14.sp),
                            cursorBrush = SolidColor(colors.accent),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (keyword.isNotEmpty()) {
                        Box(
                            modifier = Modifier
                                .size(28.dp)
                                .clip(CircleShape)
                                .clickable { keyword = "" },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.Close, contentDescription = "清空关键词", tint = colors.textMuted, modifier = Modifier.size(16.dp))
                        }
                    }
                    Box {
                        Row(
                            modifier = Modifier
                                .heightIn(min = 30.dp)
                                .clip(CircleShape)
                                .background(if (hasNonDefaultSiteScope) colors.activeIndicator else colors.chipFill)
                                .border(0.7.dp, if (hasNonDefaultSiteScope) colors.accent else colors.borderSubtle.copy(alpha = 0.55f), CircleShape)
                                .clickable { showSiteMenu = true }
                                .padding(horizontal = 9.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            val singleSiteId = if (siteScopeMode == "custom") selectedBrowseSiteIds.singleOrNull() else null
                            NativeNetworkEntityLogo(
                                imageUrl = singleSiteId?.let { siteIcons[it] },
                                kind = "site",
                                value = browseSiteLabel,
                                size = 14.dp,
                                cornerRadius = 4.dp,
                            )
                            Text(browseSiteLabel, color = colors.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.Medium, maxLines = 1)
                            Icon(Icons.Rounded.KeyboardArrowDown, contentDescription = "选择站点", tint = colors.textSecondary, modifier = Modifier.size(14.dp))
                        }
                        DropdownMenu(
                            expanded = showSiteMenu,
                            onDismissRequest = { showSiteMenu = false },
                            modifier = Modifier.heightIn(max = 380.dp),
                        ) {
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        "默认（系统设置）",
                                        fontWeight = if (siteScopeMode == "default") FontWeight.Bold else FontWeight.Normal,
                                    )
                                },
                                trailingIcon = if (siteScopeMode == "default") {
                                    { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                                } else null,
                                onClick = {
                                    siteScopeMode = "default"
                                    selectedBrowseSiteIds = emptySet()
                                    showSiteMenu = false
                                },
                            )
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        "全部站点",
                                        fontWeight = if (siteScopeMode == "all") FontWeight.Bold else FontWeight.Normal,
                                    )
                                },
                                trailingIcon = if (siteScopeMode == "all") {
                                    { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                                } else null,
                                onClick = {
                                    siteScopeMode = "all"
                                    selectedBrowseSiteIds = emptySet()
                                    showSiteMenu = false
                                },
                            )
                            if (activeSites.isNotEmpty()) {
                                HorizontalDivider()
                                activeSites.forEach { s ->
                                    val picked = siteScopeMode == "custom" && s.id in selectedBrowseSiteIds
                                    DropdownMenuItem(
                                        leadingIcon = {
                                            NativeNetworkEntityLogo(
                                                imageUrl = siteIcons[s.id],
                                                kind = "site",
                                                value = s.name,
                                                size = 16.dp,
                                                cornerRadius = 4.dp,
                                            )
                                        },
                                        text = {
                                            Text(
                                                s.name,
                                                fontWeight = if (picked) FontWeight.SemiBold else FontWeight.Normal,
                                            )
                                        },
                                        trailingIcon = if (picked) {
                                            { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                                        } else null,
                                        onClick = {
                                            // 保持菜单展开以支持连续多选站点（#67）
                                            val next = if (siteScopeMode != "custom") {
                                                setOf(s.id)
                                            } else if (s.id in selectedBrowseSiteIds) {
                                                selectedBrowseSiteIds - s.id
                                            } else {
                                                selectedBrowseSiteIds + s.id
                                            }
                                            selectedBrowseSiteIds = next
                                            siteScopeMode = if (next.isEmpty()) "default" else "custom"
                                        },
                                    )
                                }
                                HorizontalDivider()
                                DropdownMenuItem(
                                    text = { Text("打开站点网格面板…", color = colors.textSecondary, fontSize = 13.sp) },
                                    onClick = {
                                        showSiteMenu = false
                                        showSitePickerSheet = true
                                    },
                                )
                            }
                        }
                    }
                    Box(
                        modifier = Modifier
                            .heightIn(min = 32.dp)
                            .clip(CircleShape)
                            .background(colors.accent)
                            .clickable { triggerSearch() }
                            .padding(horizontal = 12.dp, vertical = 5.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(if (keyword.isBlank()) "浏览" else "搜索", color = colors.primaryButtonFg, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            Spacer(Modifier.height(10.dp))

            // 排序 + 多维连续勾选筛选胶囊行
            LazyRow(contentPadding = PaddingValues(horizontal = margin), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                item {
                    Box {
                        NativeAdaptivePill(
                            title = "排序 · $currentSortLabel",
                            selected = sortMode != "seeders",
                            icon = Icons.Rounded.SwapVert,
                            onClick = { showSortMenu = true },
                        )
                        DropdownMenu(expanded = showSortMenu, onDismissRequest = { showSortMenu = false }) {
                            sortLabels.forEach { (key, label) ->
                                DropdownMenuItem(
                                    text = { Text(label, fontWeight = if (sortMode == key) FontWeight.Bold else FontWeight.Normal) },
                                    trailingIcon = if (sortMode == key) {
                                        { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                                    } else null,
                                    onClick = {
                                        sortMode = key
                                        showSortMenu = false
                                    },
                                )
                            }
                        }
                    }
                }
                item {
                    NativeAdaptivePill(
                        title = if (activeFilterCount > 0) "全部筛选 ($activeFilterCount)" else "全部筛选",
                        selected = activeFilterCount > 0,
                        icon = Icons.Rounded.Tune,
                        onClick = { showAllFiltersSheet = true },
                    )
                }
                if (activeFilterCount > 0) {
                    item {
                        NativeAdaptivePill(
                            title = "重置",
                            selected = false,
                            icon = Icons.Rounded.Close,
                            onClick = { clearAllFacetFilters() },
                        )
                    }
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "site",
                        title = "站点",
                        options = filterResult.options.sites,
                        selection = selectedSitesFilter,
                        onSelectionChange = { selectedSitesFilter = it },
                        showSiteLogo = true,
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "promo",
                        title = "促销",
                        options = filterResult.options.promotions,
                        selection = selectedPromotions,
                        onSelectionChange = { selectedPromotions = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "res",
                        title = "分辨率",
                        options = filterResult.options.resolutions,
                        selection = selectedResolutions,
                        onSelectionChange = { selectedResolutions = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "label",
                        title = "字幕/标签",
                        options = filterResult.options.labels,
                        selection = selectedLabels,
                        onSelectionChange = { selectedLabels = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "edition",
                        title = "版本",
                        options = filterResult.options.editions,
                        selection = selectedEditions,
                        onSelectionChange = { selectedEditions = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "encode",
                        title = "编码",
                        options = filterResult.options.videoEncodes,
                        selection = selectedVideoEncodes,
                        onSelectionChange = { selectedVideoEncodes = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "season",
                        title = "季集",
                        options = seasonOptions,
                        selection = selectedSeasons,
                        onSelectionChange = { selectedSeasons = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "type",
                        title = "来源",
                        options = filterResult.options.resourceTypes,
                        selection = selectedResourceTypes,
                        onSelectionChange = { selectedResourceTypes = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "audio",
                        title = "音轨",
                        options = filterResult.options.audioEncodes,
                        selection = selectedAudioEncodes,
                        onSelectionChange = { selectedAudioEncodes = it },
                    )
                }
                item {
                    FacetMultiSelectMenuPill(
                        menuKey = "team",
                        title = "制作组",
                        options = filterResult.options.teams,
                        selection = selectedTeams,
                        onSelectionChange = { selectedTeams = it },
                    )
                }
            }

            downloadToast?.let { (ok, msg) ->
                Text(
                    text = msg,
                    color = if (ok) colors.success else colors.warning,
                    fontSize = 13.sp,
                    modifier = Modifier.padding(horizontal = margin, vertical = 6.dp),
                )
            }

            Spacer(Modifier.height(10.dp))

            if (isLoading && isStreamingSearch) {
                val discoveredCount = maxOf(streamTotalCount, rawItems.size)
                val progressFraction = streamProgressValue?.let { (it / 100.0).coerceIn(0.0, 1.0).toFloat() }
                CinematicPanel(
                    padding = 12.dp,
                    cornerRadius = 18.dp,
                    showsShadow = false,
                    modifier = Modifier.padding(horizontal = margin),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(14.dp),
                                strokeWidth = 2.dp,
                                color = colors.accent,
                            )
                            Text(
                                text = streamProgressText?.takeIf { it.isNotBlank() } ?: "正在搜索站点资源…",
                                color = colors.textPrimary,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            if (discoveredCount > 0) {
                                NativeAdaptiveBadge("已找到 $discoveredCount 个", tint = colors.accent)
                            }
                            streamProgressValue?.let { pct ->
                                Text(
                                    text = "${pct.roundToInt().coerceIn(0, 100)}%",
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }
                        if (progressFraction != null) {
                            LinearProgressIndicator(
                                progress = { progressFraction },
                                modifier = Modifier.fillMaxWidth().height(4.dp).clip(CircleShape),
                                color = colors.accent,
                                trackColor = colors.chipFill,
                            )
                        } else {
                            LinearProgressIndicator(
                                modifier = Modifier.fillMaxWidth().height(4.dp).clip(CircleShape),
                                color = colors.accent,
                                trackColor = colors.chipFill,
                            )
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
            }

            val error = searchError
            if (error != null && displayedGroups.isNotEmpty()) {
                Text(error, color = colors.warning, modifier = Modifier.padding(horizontal = margin))
            }
            val isTabletResources = LocalConfiguration.current.screenWidthDp >= 600
            if (isLoading && rawItems.isEmpty()) {
                NativeCardListSkeleton(
                    style = SkeletonCardStyle.ResourceCard,
                    count = 5,
                    columns = if (isTabletResources) 2 else 1,
                    contentPadding = PaddingValues(start = margin, end = margin, bottom = 56.dp + bottomOverlayInset),
                    modifier = Modifier.weight(1f),
                )
            } else if (displayedGroups.isEmpty()) {
                Box(modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = margin), contentAlignment = Alignment.TopCenter) {
                    CinematicPanel(padding = 28.dp, showsShadow = false) {
                        Column(modifier = Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(38.dp))
                            Text(
                                error ?: streamFilteredEmptyMessage ?: "暂无匹配的站点资源",
                                color = colors.textPrimary,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Bold,
                                textAlign = TextAlign.Center,
                            )
                            if (error != null) {
                                TextButton(onClick = { triggerSearch() }) { Text("重试") }
                            } else if (streamFilteredEmptyMessage != null) {
                                Text("可放宽系统过滤规则或调整搜索关键词后重试。", color = colors.textSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
                            } else {
                                Text("可输入关键词搜索，或选择具体站点后点击「浏览」查看最新种子。", color = colors.textSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
                            }
                        }
                    }
                }
            } else {
                val resourceGridState = rememberLazyGridState()
                LazyVerticalGrid(
                    state = resourceGridState,
                    columns = GridCells.Fixed(if (isTabletResources) 2 else 1),
                    contentPadding = PaddingValues(start = margin, end = margin, bottom = 56.dp + bottomOverlayInset),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    gridItems(displayedGroups, key = { it.key + it.primary.id }) { group ->
                        val item = group.primary
                        CinematicPanel(
                            padding = 15.dp,
                            showsShadow = false,
                            modifier = Modifier.clickable { selectedGroupForDownload = group },
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                                if (item.mediaTitle.isNotBlank() || item.mediaType.isNotBlank()) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp), modifier = Modifier.weight(1f)) {
                                            Icon(
                                                if (item.mediaType == "电视剧") Icons.Rounded.Tv else Icons.Rounded.Movie,
                                                contentDescription = item.mediaType.ifBlank { "影视资源" },
                                                tint = colors.accent,
                                                modifier = Modifier.size(16.dp),
                                            )
                                            if (item.mediaTitle.isNotBlank()) {
                                                Text(item.mediaTitle, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            }
                                            if (item.mediaYear.isNotBlank()) {
                                                Text(item.mediaYear, color = colors.textMuted, fontSize = 12.sp)
                                            }
                                        }
                                        if (item.mediaType.isNotBlank()) {
                                            NativeAdaptiveBadge(item.mediaType, tint = colors.textSecondary)
                                        }
                                    }
                                }

                                // 首部微标限制最多 4 枚，统一走 NativeAdaptiveBadge 紧凑尺寸；次要规格折叠到标题下方单行摘要
                                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    NativeAdaptiveBadge(
                                        text = item.siteName,
                                        leadingContent = {
                                            NativeNetworkEntityLogo(
                                                imageUrl = siteIconsByName[item.siteName],
                                                kind = "site",
                                                value = item.siteName,
                                                size = 13.dp,
                                                cornerRadius = 3.dp,
                                            )
                                        },
                                    )
                                    var extraBadgeCount = 0
                                    if (item.resourcePix.isNotBlank() && extraBadgeCount < 3) {
                                        NativeAdaptiveBadge(item.resourcePix, tint = colors.info)
                                        extraBadgeCount++
                                    }
                                    if (item.downloadvolumefactor == 0.0 && extraBadgeCount < 3) {
                                        NativeAdaptiveBadge("免费", tint = colors.success)
                                        extraBadgeCount++
                                    }
                                    if (group.items.size > 1 && extraBadgeCount < 3) {
                                        NativeAdaptiveBadge("同规格 ${group.items.size} 源", tint = colors.pink)
                                        extraBadgeCount++
                                    }
                                    if (item.seasonEpisode.isNotBlank() && extraBadgeCount < 3) {
                                        NativeAdaptiveBadge(item.seasonEpisode, tint = colors.brand)
                                        extraBadgeCount++
                                    }
                                    if (item.edition.isNotBlank() && extraBadgeCount < 3) {
                                        NativeAdaptiveBadge(item.edition, tint = colors.textSecondary)
                                        extraBadgeCount++
                                    }
                                }

                                Text(
                                    text = item.title,
                                    color = colors.textPrimary,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                    lineHeight = 20.sp,
                                )
                                val compactMeta = buildList {
                                    if (item.videoEncode.isNotBlank()) add(item.videoEncode)
                                    if (item.edition.isNotBlank()) add(item.edition)
                                    item.labels.take(2).forEach { if (it.isNotBlank()) add(it) }
                                }.joinToString(" · ")
                                if (compactMeta.isNotBlank()) {
                                    Text(
                                        text = compactMeta,
                                        color = colors.textMuted,
                                        fontSize = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (item.description.isNotBlank()) {
                                    Text(
                                        text = item.description,
                                        color = colors.textSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                        lineHeight = 17.sp,
                                    )
                                }
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                            Icon(Icons.Rounded.Storage, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(13.dp))
                                            Text(formatBytes(item.size.toDouble()), color = colors.textSecondary, fontSize = 12.sp)
                                        }
                                        Text("↑ ${group.totalSeeders}", color = colors.success, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    if (item.resourceTeam.isNotBlank()) {
                                        Text(item.resourceTeam, color = colors.textMuted, fontSize = 12.sp)
                                    }
                                }
                            }
                        }
                    }
                    if (hasMorePages && !isLoading) {
                        item(key = "load_more_resources") {
                            Box(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (isLoadingMore) {
                                    CircularProgressIndicator(
                                        modifier = Modifier.size(22.dp),
                                        strokeWidth = 2.dp,
                                        color = colors.accent,
                                    )
                                } else {
                                    TextButton(
                                        onClick = {
                                            if (isLoadingMore) return@TextButton
                                            val nextPage = currentPage + 1
                                            val idsList = resolvedSearchSiteIds(siteScopeMode, selectedBrowseSiteIds)
                                            scope.launch {
                                                isLoadingMore = true
                                                try {
                                                    val more = repository.searchResources(keyword, idsList, page = nextPage)
                                                    val existingKeys = rawItems.map { "${it.siteName}|${it.id}|${it.enclosure}" }.toHashSet()
                                                    val appended = more.filter { existingKeys.add("${it.siteName}|${it.id}|${it.enclosure}") }
                                                    if (appended.isNotEmpty()) {
                                                        rawItems = rawItems + appended
                                                        currentPage = nextPage
                                                        hasMorePages = more.size >= 15
                                                    } else {
                                                        hasMorePages = false
                                                    }
                                                } catch (_: Exception) {
                                                    searchError = "加载下一页失败，请重试"
                                                } finally {
                                                    isLoadingMore = false
                                                }
                                            }
                                        },
                                    ) {
                                        Text("加载下一页（第 ${currentPage + 1} 页）", color = colors.accent, fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // 真实分组下载确认弹窗（动态读取下载器与保存目录、支持同组多站点种子源多选批量下载 #60、真实提交 POST /api/v1/download/add）
    selectedGroupForDownload?.let { group ->
        val variants = remember(group) { group.items.ifEmpty { listOf(group.primary) } }
        /** 同规格资源源保留独立身份。 */
        fun variantKey(v: ResourceItemDto, idx: Int): String = "${v.siteName}|${v.id}|${v.enclosure}|$idx"
        var selectedVariantKeys by remember(group) { mutableStateOf(setOf(variantKey(variants.first(), 0))) }
        val selectedVariants = remember(variants, selectedVariantKeys) {
            variants.mapIndexedNotNull { idx, v -> v.takeIf { variantKey(v, idx) in selectedVariantKeys } }
                .ifEmpty { listOf(variants.first()) }
        }
        val leadVariant = selectedVariants.first()
        var configuredDownloaders by remember { mutableStateOf<List<ServiceConfigDto>>(emptyList()) }
        var configuredDirs by remember { mutableStateOf<List<DirectoryConfigDto>>(emptyList()) }
        var configuredStorages by remember { mutableStateOf<List<StorageConfigDto>>(emptyList()) }
        var isLoadingOptions by remember(group) { mutableStateOf(true) }
        var selectedDownloader by remember { mutableStateOf("默认下载器") }
        var saveDir by remember { mutableStateOf("") }
        var isSubmitting by remember { mutableStateOf(false) }

        LaunchedEffect(group) {
            isLoadingOptions = true
            coroutineScope {
                val dlsDeferred = async { repository.fetchDownloaders().filter { it.enabled } }
                val dirsDeferred = async { repository.fetchDirectories() }
                val storageDeferred = async { repository.fetchStorages() }
                val dls = dlsDeferred.await()
                configuredDownloaders = dls
                dls.firstOrNull { it.isDefault }?.let { selectedDownloader = it.name }
                configuredDirs = dirsDeferred.await()
                configuredStorages = storageDeferred.await()
                if (configuredStorages.isEmpty()) configuredDirs = emptyList()
            }
            isLoadingOptions = false
        }

        NativeGlassSheet(onDismissRequest = { if (!isSubmitting) selectedGroupForDownload = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text("确认添加下载", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Text(leadVariant.title, color = colors.textSecondary, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)

                if (variants.size > 1) {
                    val allSelected = selectedVariantKeys.size == variants.size
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "选择同规格站点源（已选 ${selectedVariants.size}/${variants.size}）",
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        NativeAdaptivePill(
                            title = if (allSelected) "仅选主源" else "全选",
                            selected = allSelected,
                            onClick = {
                                selectedVariantKeys = if (allSelected) {
                                    setOf(variantKey(variants.first(), 0))
                                } else {
                                    variants.mapIndexed { idx, v -> variantKey(v, idx) }.toSet()
                                }
                            },
                        )
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        variants.forEachIndexed { idx, variant ->
                            val key = variantKey(variant, idx)
                            val isSelected = key in selectedVariantKeys
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(if (isSelected) colors.activeIndicator else colors.surfaceContainerLow)
                                    .border(
                                        width = 0.8.dp,
                                        color = if (isSelected) colors.accent else colors.borderSubtle.copy(alpha = 0.45f),
                                        shape = RoundedCornerShape(14.dp),
                                    )
                                    .clickable {
                                        selectedVariantKeys = if (isSelected) {
                                            if (selectedVariantKeys.size > 1) selectedVariantKeys - key else selectedVariantKeys
                                        } else {
                                            selectedVariantKeys + key
                                        }
                                    }
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                NativeNetworkEntityLogo(
                                    imageUrl = siteIconsByName[variant.siteName],
                                    kind = "site",
                                    value = variant.siteName,
                                    size = 22.dp,
                                    cornerRadius = 6.dp,
                                )
                                Column(modifier = Modifier.weight(1f)) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text(variant.siteName, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                                        if (variant.downloadvolumefactor == 0.0) {
                                            NativeAdaptiveBadge("免费", tint = colors.success)
                                        }
                                        Text("↑ ${variant.seeders}", color = colors.success, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                        Text(formatBytes(variant.size.toDouble()), color = colors.textSecondary, fontSize = 12.sp)
                                    }
                                    Text(variant.title, color = colors.textMuted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                if (isSelected) {
                                    Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                    }
                }

                Text("选择下载器", color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                if (isLoadingOptions && configuredDownloaders.isEmpty()) {
                    NativeInlineChipRowSkeleton(
                        widths = listOf(96.dp, 88.dp, 82.dp),
                        height = 34.dp,
                        role = SkeletonSurfaceRole.Bar,
                    )
                } else {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        NativeAdaptivePill(
                            title = "默认下载器",
                            leadingContent = {
                                NativeEntityLogo("downloader", "default", size = 16.dp, cornerRadius = 4.dp)
                            },
                            selected = selectedDownloader == "默认下载器",
                            onClick = { selectedDownloader = "默认下载器" },
                        )
                        configuredDownloaders.forEach { dl ->
                            NativeAdaptivePill(
                                title = dl.name,
                                leadingContent = {
                                    NativeEntityLogo("downloader", dl.type.ifBlank { dl.name }, size = 16.dp, cornerRadius = 4.dp)
                                },
                                selected = selectedDownloader == dl.name,
                                onClick = { selectedDownloader = dl.name },
                            )
                        }
                    }
                }

                if (isLoadingOptions && configuredDirs.isEmpty()) {
                    Text("常用下载目录预设", color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    NativeInlineChipRowSkeleton(
                        widths = listOf(104.dp, 132.dp, 112.dp),
                        height = 34.dp,
                        role = SkeletonSurfaceRole.Bar,
                    )
                } else if (configuredDirs.any { it.downloadPath.isNotBlank() }) {
                    Text("常用下载目录预设", color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        NativeAdaptivePill(
                            title = "自动匹配目录",
                            leadingContent = {
                                NativeEntityLogo("storage", "local", size = 16.dp, cornerRadius = 4.dp)
                            },
                            selected = saveDir.isBlank(),
                            onClick = { saveDir = "" },
                        )
                        configuredDirs.filter { it.downloadPath.isNotBlank() }.forEach { dir ->
                            val directoryValue = StorageIdentity.directoryUri(configuredStorages, dir.storage, dir.downloadPath.trim())
                            val account = StorageIdentity.find(configuredStorages, dir.storage)
                            NativeAdaptivePill(
                                title = "${dir.name} · ${account?.name ?: dir.storage} (${dir.downloadPath})",
                                leadingContent = {
                                    NativeEntityLogo("storage", account?.type ?: dir.storage, size = 16.dp, cornerRadius = 4.dp)
                                },
                                selected = saveDir == directoryValue,
                                onClick = { saveDir = directoryValue },
                            )
                        }
                    }
                }

                NativeFormSection {
                    NativeFormInputRow(
                        label = "保存目录",
                        value = saveDir,
                        onValueChange = { saveDir = it },
                        placeholder = "留空按目录规则自动匹配",
                        monospace = true,
                    )
                }
                Button(
                    enabled = !isSubmitting,
                    onClick = {
                        isSubmitting = true
                        scope.launch {
                            val targets = selectedVariants
                            var okCount = 0
                            var lastMsg = ""
                            for (targetVariant in targets) {
                                val (ok, msg) = repository.addDownload(
                                    item = targetVariant,
                                    downloader = selectedDownloader.takeIf { it != "默认下载器" },
                                    savePath = saveDir.trim().takeIf { it.isNotBlank() },
                                )
                                if (ok) okCount++
                                if (msg.isNotBlank()) lastMsg = msg
                            }
                            isSubmitting = false
                            val allOk = okCount == targets.size
                            val summaryMsg = when {
                                targets.size == 1 -> lastMsg.ifBlank { if (allOk) "已提交下载任务" else "添加下载失败" }
                                allOk -> "已批量提交 $okCount 个源至下载队列"
                                okCount > 0 -> "已成功提交 $okCount/${targets.size} 个源，部分提交失败"
                                else -> lastMsg.ifBlank { "批量添加下载失败" }
                            }
                            downloadToast = (okCount > 0) to summaryMsg
                            if (okCount > 0) {
                                selectedGroupForDownload = null
                            }
                            snackbar?.showSnackbar(summaryMsg)
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                ) {
                    if (isSubmitting) {
                        CircularProgressIndicator(color = colors.primaryButtonFg, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("正在提交下载…", fontWeight = FontWeight.SemiBold)
                    } else {
                        Icon(Icons.Rounded.Download, contentDescription = null)
                        Spacer(Modifier.width(6.dp))
                        Text(
                            if (selectedVariants.size > 1) "批量下载 (${selectedVariants.size} 个源)" else "开始下载",
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }

    // 多选站点面板（真实加载 `/api/v1/site/icon/{id}` 站点图标 + `logo_site` 兜底）
    if (showSitePickerSheet) {
        NativeGlassSheet(onDismissRequest = { showSitePickerSheet = false }) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column {
                        Text("选择搜索站点（支持多选）", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text(
                            when (siteScopeMode) {
                                "all" -> "当前：全部站点（覆盖系统默认搜索范围）"
                                "custom" -> "已选 ${selectedBrowseSiteIds.size} 个站点"
                                else -> "当前：默认（遵循系统设置范围）"
                            },
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        NativeAdaptivePill(
                            "默认",
                            selected = siteScopeMode == "default",
                            onClick = {
                                siteScopeMode = "default"
                                selectedBrowseSiteIds = emptySet()
                            },
                        )
                        NativeAdaptivePill(
                            "全站",
                            selected = siteScopeMode == "all",
                            onClick = {
                                siteScopeMode = "all"
                                selectedBrowseSiteIds = emptySet()
                            },
                        )
                    }
                }
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    item {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            activeSites.forEach { s ->
                                val picked = siteScopeMode == "custom" && s.id in selectedBrowseSiteIds
                                NativeAdaptivePill(
                                    title = s.name,
                                    leadingContent = {
                                        NativeNetworkEntityLogo(
                                            imageUrl = siteIcons[s.id],
                                            kind = "site",
                                            value = s.name,
                                            size = 16.dp,
                                            cornerRadius = 4.dp,
                                        )
                                    },
                                    selected = picked,
                                    onClick = {
                                        val next = if (siteScopeMode != "custom") {
                                            setOf(s.id)
                                        } else if (picked) {
                                            selectedBrowseSiteIds - s.id
                                        } else {
                                            selectedBrowseSiteIds + s.id
                                        }
                                        selectedBrowseSiteIds = next
                                        siteScopeMode = if (next.isEmpty()) "default" else "custom"
                                    },
                                )
                            }
                        }
                    }
                }
                Button(
                    onClick = {
                        showSitePickerSheet = false
                        triggerSearch()
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                ) {
                    Text(if (keyword.isBlank()) "应用并浏览" else "应用并搜索", fontWeight = FontWeight.Bold)
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }

    // 「全部筛选」多维多选筛选面板
    if (showAllFiltersSheet) {
        @Composable
        fun MultiSelectSheetSection(
            title: String,
            options: List<String>,
            selection: Set<String>,
            onSelectionChange: (Set<String>) -> Unit,
            showSiteLogo: Boolean = false,
        ) {
            val merged = remember(options, selection) { (options + selection).distinct() }
            if (merged.isEmpty()) return
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("$title（可多选）", color = colors.textSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    if (selection.isNotEmpty()) {
                        Text(
                            text = "清空 (${selection.size})",
                            color = colors.danger,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier.clickable { onSelectionChange(emptySet()) },
                        )
                    }
                }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    merged.forEach { opt ->
                        val picked = opt in selection
                        NativeAdaptivePill(
                            title = opt,
                            leadingContent = if (showSiteLogo) {
                                {
                                    NativeNetworkEntityLogo(
                                        imageUrl = siteIconsByName[opt],
                                        kind = "site",
                                        value = opt,
                                        size = 16.dp,
                                        cornerRadius = 4.dp,
                                    )
                                }
                            } else null,
                            selected = picked,
                            onClick = {
                                onSelectionChange(if (picked) selection - opt else selection + opt)
                            },
                        )
                    }
                }
            }
        }

        NativeGlassSheet(onDismissRequest = { showAllFiltersSheet = false }) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("全部筛选条件", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    NativeAdaptivePill(
                        title = "清空全部",
                        selected = false,
                        onClick = { clearAllFacetFilters() },
                    )
                }
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    item {
                        MultiSelectSheetSection(
                            title = "结果站点",
                            options = filterResult.options.sites,
                            selection = selectedSitesFilter,
                            onSelectionChange = { selectedSitesFilter = it },
                            showSiteLogo = true,
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "促销优惠",
                            options = filterResult.options.promotions,
                            selection = selectedPromotions,
                            onSelectionChange = { selectedPromotions = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "分辨率",
                            options = filterResult.options.resolutions,
                            selection = selectedResolutions,
                            onSelectionChange = { selectedResolutions = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "字幕与标签",
                            options = filterResult.options.labels,
                            selection = selectedLabels,
                            onSelectionChange = { selectedLabels = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "质量版本",
                            options = filterResult.options.editions,
                            selection = selectedEditions,
                            onSelectionChange = { selectedEditions = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "视频编码",
                            options = filterResult.options.videoEncodes,
                            selection = selectedVideoEncodes,
                            onSelectionChange = { selectedVideoEncodes = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "季集",
                            options = seasonOptions,
                            selection = selectedSeasons,
                            onSelectionChange = { selectedSeasons = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "资源来源",
                            options = filterResult.options.resourceTypes,
                            selection = selectedResourceTypes,
                            onSelectionChange = { selectedResourceTypes = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "音频编码",
                            options = filterResult.options.audioEncodes,
                            selection = selectedAudioEncodes,
                            onSelectionChange = { selectedAudioEncodes = it },
                        )
                    }
                    item {
                        MultiSelectSheetSection(
                            title = "制作组",
                            options = filterResult.options.teams,
                            selection = selectedTeams,
                            onSelectionChange = { selectedTeams = it },
                        )
                    }
                    if (filterResult.options.sites.isEmpty() && filterResult.options.resolutions.isEmpty() && activeFilterCount == 0) {
                        item {
                            Text("当前暂无可筛选结果，请先输入关键词或选择站点浏览。", color = colors.textMuted, fontSize = 13.sp)
                        }
                    }
                }
                Button(
                    onClick = { showAllFiltersSheet = false },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                ) {
                    Text("查看 ${filterResult.filteredCount} 条结果", fontWeight = FontWeight.Bold)
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }
}

/**
 * 正在下载管理页（统一升级为 `ExpressiveTintedScaffold` + 3s 实时轮询 + 真实启停/删除/下载器筛选）：
 * - 真实对接 `GET /api/v1/download/`、`GET /api/v1/download/start/{hash}`、`GET /api/v1/download/stop/{hash}` 与 `DELETE /api/v1/download/{hash}`；
 * - 展示 qBittorrent / Transmission / rTorrent 下载器品牌图标；
 * - 页面前台可见期间每 3 秒自动无感轮询进度与速度。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class, ExperimentalFoundationApi::class)
@Composable
fun DownloadsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onOpenMedia: ((MediaCardItem) -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val snackbar = LocalSnackbarHostState.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val isTabletDownloads = LocalConfiguration.current.screenWidthDp >= 600
    val downloadGridState = rememberLazyGridState()

    var tasks by remember { mutableStateOf<List<DownloadTaskDto>>(emptyList()) }
    var downloaders by remember { mutableStateOf<List<ServiceConfigDto>>(emptyList()) }
    var selectedDownloaderFilter by rememberSaveable { mutableStateOf<String?>(null) }
    var statusFilter by rememberSaveable { mutableStateOf("全部") }
    var sortMode by rememberSaveable { mutableStateOf("默认") }
    var showSortMenu by remember { mutableStateOf(false) }
    var showFilterSheet by remember { mutableStateOf(false) }
    var confirmDeleteTask by remember { mutableStateOf<DownloadTaskDto?>(null) }
    var actionSheetTask by remember { mutableStateOf<DownloadTaskDto?>(null) }
    var settingsTask by remember { mutableStateOf<DownloadTaskDto?>(null) }
    var isResolvingMedia by remember { mutableStateOf(false) }

    val displayedTasks = remember(tasks, statusFilter, sortMode) {
        val filtered = when (statusFilter) {
            "下载中" -> tasks.filter { it.state.equals("downloading", ignoreCase = true) }
            "已暂停" -> tasks.filter { !it.state.equals("downloading", ignoreCase = true) }
            else -> tasks
        }
        when (sortMode) {
            "进度优先" -> filtered.sortedByDescending { it.progress }
            "速度优先" -> filtered.sortedByDescending { parseDownloadSpeedBytesPerSec(it.dlspeed) }
            "大小优先" -> filtered.sortedByDescending { it.size }
            else -> filtered
        }
    }
    // 同一下载器的 hash 才构成任务身份；忙碌状态同步写入，防止下一次重组前重复点按。
    val pendingTaskActions = remember { mutableStateMapOf<Pair<String, String>, String>() }
    /** 轮询更新不会改变同一实例中的任务身份。 */
    fun taskKey(task: DownloadTaskDto) = task.downloader to task.hash
    /** 对当前快照发一次启停请求，读取回执后更新卡片。 */
    fun toggleTask(target: DownloadTaskDto) {
        val key = taskKey(target)
        if (pendingTaskActions.containsKey(key)) return
        pendingTaskActions[key] = "toggle"
        scope.launch {
            val message = try {
                val paused = target.state != "downloading"
                val (ok, msg) = if (paused) repository.startDownload(target.hash, target.downloader)
                    else repository.stopDownload(target.hash, target.downloader)
                if (ok) tasks = tasks.map {
                    if (taskKey(it) == key) it.copy(state = if (paused) "downloading" else "paused") else it
                }
                msg
            } finally {
                pendingTaskActions.remove(key)
            }
            snackbar?.showSnackbar(message)
        }
    }
    var isLoading by remember { mutableStateOf(true) }
    var isRefreshing by remember { mutableStateOf(false) }

    /** 首次加载和用户刷新复用同一下载器筛选。 */
    suspend fun reloadTasks(showSpinner: Boolean = false) {
        if (showSpinner) isLoading = true
        tasks = repository.fetchDownloads(selectedDownloaderFilter)
        isLoading = false
        isRefreshing = false
    }

    LaunchedEffect(Unit) {
        downloaders = repository.fetchDownloaders().filter { it.enabled }
    }

    LaunchedEffect(selectedDownloaderFilter, lifecycleOwner) {
        reloadTasks(showSpinner = tasks.isEmpty())
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                delay(3_000L)
                tasks = repository.fetchDownloads(selectedDownloaderFilter)
            }
        }
    }

    ExpressiveTintedScaffold(
        title = if (tasks.isEmpty()) moviePilotText("正在下载") else moviePilotText("正在下载 (%d)", tasks.size),
        subtitle = selectedDownloaderFilter?.let { moviePilotText("当前筛选：%@", it) },
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.FilterList,
                contentDescription = moviePilotText("筛选下载器"),
                onClick = { showFilterSheet = true },
            )
        },
    ) {
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = {
                isRefreshing = true
                scope.launch { reloadTasks(showSpinner = false) }
            },
            modifier = Modifier.fillMaxSize(),
        ) {
            if (isLoading && tasks.isEmpty()) {
                NativeCardListSkeleton(
                    style = SkeletonCardStyle.DownloadTaskCard,
                    count = 5,
                    columns = AdaptiveDeviceLayout.cardGridColumns(),
                    contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = 84.dp + bottomOverlayInset),
                )
            } else if (tasks.isEmpty()) {
                LazyColumn(
                    contentPadding = PaddingValues(start = margin, end = margin, top = 16.dp, bottom = 64.dp + bottomOverlayInset),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    item {
                        CinematicPanel(padding = 34.dp, cornerRadius = 24.dp, showsShadow = false) {
                            Column(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(48.dp)
                                        .clip(CircleShape)
                                        .border(2.2.dp, colors.textMuted.copy(alpha = 0.72f), CircleShape),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(Icons.Rounded.ArrowDownward, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(26.dp))
                                }
                                Text(moviePilotText("当前没有正在下载的任务"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                                Text(
                                    selectedDownloaderFilter?.let {
                                        moviePilotText("下载器「%@」暂无活动种子，可右上角切换为全部下载器。", it)
                                    } ?: moviePilotText("新添加的种子或订阅下载会实时显示在这里（每 3 秒自动刷新）。"),
                                    color = colors.textSecondary,
                                    fontSize = 13.sp,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                }
            } else {
                val downloadingCount = tasks.count { it.state.equals("downloading", ignoreCase = true) }
                val pausedCount = tasks.size - downloadingCount
                LazyVerticalGrid(
                    state = downloadGridState,
                    columns = GridCells.Fixed(if (isTabletDownloads) 2 else 1),
                    contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = 84.dp + bottomOverlayInset),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    item(key = "downloads_filter_sort_bar", span = { GridItemSpan(maxLineSpan) }) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            LazyRow(
                                modifier = Modifier.weight(1f),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                val statusItems = listOf(
                                    "全部" to tasks.size,
                                    "下载中" to downloadingCount,
                                    "已暂停" to pausedCount,
                                )
                                items(statusItems) { (label, count) ->
                                    NativeAdaptivePill(
                                        title = "${moviePilotText(label)} ($count)",
                                        selected = statusFilter == label,
                                        onClick = { statusFilter = label },
                                    )
                                }
                            }
                            Spacer(Modifier.width(8.dp))
                            Box {
                                NativeAdaptivePill(
                                    title = sortMode,
                                    selected = sortMode != "默认",
                                    icon = Icons.Rounded.SwapVert,
                                    onClick = { showSortMenu = true },
                                )
                                DropdownMenu(
                                    expanded = showSortMenu,
                                    onDismissRequest = { showSortMenu = false },
                                ) {
                                    listOf("默认", "进度优先", "速度优先", "大小优先").forEach { mode ->
                                        DropdownMenuItem(
                                            text = { Text(mode) },
                                            trailingIcon = if (sortMode == mode) {
                                                { Icon(Icons.Rounded.Check, contentDescription = null) }
                                            } else null,
                                            onClick = {
                                                sortMode = mode
                                                showSortMenu = false
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                    if (displayedTasks.isEmpty()) {
                        item(key = "downloads_filtered_empty", span = { GridItemSpan(maxLineSpan) }) {
                            CinematicPanel(padding = 20.dp, showsShadow = false) {
                                Text(
                                    moviePilotText("当前状态筛选下暂无下载任务"),
                                    color = colors.textSecondary,
                                    fontSize = 13.sp,
                                )
                            }
                        }
                    } else {
                        gridItems(displayedTasks, key = { "${it.downloader}-${it.hash}-${it.title}" }) { task ->
                            val pending = pendingTaskActions[taskKey(task)]
                            DownloadTaskCard(
                                task = task,
                                onToggle = { toggleTask(task) },
                                onSettings = { if (pending == null) settingsTask = task },
                                onDelete = { if (pending == null) confirmDeleteTask = task },
                                actionPending = pending != null,
                                togglePending = pending == "toggle",
                                deletePending = pending == "delete",
                                modifier = Modifier.clickable { actionSheetTask = task },
                            )
                        }
                    }
                }
            }
        }
    }

    // 下载器筛选底部面板（展示各下载器品牌图标）
    if (showFilterSheet) {
        NativeGlassSheet(onDismissRequest = { showFilterSheet = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(moviePilotText("按下载器筛选"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    NativeAdaptivePill(
                        title = moviePilotText("全部下载器"),
                        leadingContent = {
                            NativeEntityLogo("downloader", "default", size = 18.dp, cornerRadius = 5.dp)
                        },
                        selected = selectedDownloaderFilter == null,
                        onClick = {
                            selectedDownloaderFilter = null
                            showFilterSheet = false
                        },
                    )
                    downloaders.forEach { dl ->
                        NativeAdaptivePill(
                            title = dl.name,
                            leadingContent = {
                                NativeEntityLogo("downloader", dl.type.ifBlank { dl.name }, size = 18.dp, cornerRadius = 5.dp)
                            },
                            selected = selectedDownloaderFilter == dl.name,
                            onClick = {
                                selectedDownloaderFilter = dl.name
                                showFilterSheet = false
                            },
                        )
                    }
                }
                Spacer(Modifier.height(20.dp))
            }
        }
    }

    // 下载任务快捷操作底部菜单（点击或长按任务卡片呼出）
    actionSheetTask?.let { selectedTask ->
        val target = tasks.firstOrNull { taskKey(it) == taskKey(selectedTask) } ?: selectedTask
        val paused = target.state != "downloading"
        val actionPending = pendingTaskActions.containsKey(taskKey(target))
        val displayTitle = target.name.ifBlank { target.title }
        val copiedTitleMessage = moviePilotText("已复制任务标题")
        NativeGlassSheet(onDismissRequest = { actionSheetTask = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(displayTitle, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(
                    listOfNotNull(target.downloader.takeIf(String::isNotBlank), formatBytes(target.size), "${String.format("%.1f", target.progress)}%").joinToString(" · "),
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                )
                Spacer(Modifier.height(4.dp))
                CinematicPanel(padding = 4.dp, showsShadow = false) {
                    Column {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !isResolvingMedia) {
                                    val queryTitle = target.media?.title?.takeIf { it.isNotBlank() } ?: displayTitle
                                    scope.launch {
                                        isResolvingMedia = true
                                        val recognized = runCatching { repository.recognizeMediaTitle(queryTitle) }.getOrNull()
                                        isResolvingMedia = false
                                        actionSheetTask = null
                                        if (recognized != null && onOpenMedia != null) {
                                            onOpenMedia(recognized.toMediaCardItem())
                                        } else if (recognized != null) {
                                            val info = listOfNotNull(
                                                recognized.recognizedTitle.ifBlank { recognized.cnName.ifBlank { queryTitle } },
                                                recognized.year.takeIf { it.isNotBlank() },
                                                recognized.tmdbId?.let { "TMDB #$it" },
                                            ).joinToString(" · ")
                                            snackbar?.showSnackbar("识别结果：$info")
                                        } else if (onOpenMedia != null && !target.media?.title.isNullOrBlank()) {
                                            onOpenMedia(
                                                MediaCardItem(
                                                    title = target.media!!.title,
                                                    year = target.year,
                                                    type = target.media!!.type.ifBlank { "电影" },
                                                    posterPath = target.media!!.poster ?: target.poster,
                                                ),
                                            )
                                        } else {
                                            snackbar?.showSnackbar("未能识别该任务的影视详情")
                                        }
                                    }
                                }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(
                                if (target.media?.type == "电视剧") Icons.Rounded.Tv else Icons.Rounded.Movie,
                                contentDescription = moviePilotText("查看影视详情"),
                                tint = colors.accent,
                                modifier = Modifier.size(20.dp),
                            )
                            Text(
                                if (isResolvingMedia) moviePilotText("正在识别影视信息…") else moviePilotText("查看影视详情"),
                                color = colors.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Medium,
                            )
                        }
                        HorizontalDivider(color = colors.divider)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !actionPending && target.hash.isNotEmpty()) {
                                    actionSheetTask = null
                                    settingsTask = target
                                }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(DownloadTaskIcons.Settings, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(20.dp))
                            Text(moviePilotText("任务设置"), color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                        }
                        HorizontalDivider(color = colors.divider)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    actionSheetTask = null
                                    runCatching {
                                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                        cm?.setPrimaryClip(ClipData.newPlainText("torrent_title", displayTitle))
                                    }
                                    scope.launch { snackbar?.showSnackbar(copiedTitleMessage) }
                                }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(20.dp))
                            Text(moviePilotText("复制任务名称"), color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                        }
                        HorizontalDivider(color = colors.divider)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !actionPending) {
                                    actionSheetTask = null
                                    confirmDeleteTask = target
                                }
                                .padding(horizontal = 14.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger, modifier = Modifier.size(20.dp))
                            Text(moviePilotText("删除下载任务"), color = colors.danger, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                Spacer(Modifier.height(14.dp))
            }
        }
    }

    settingsTask?.let { target ->
        DownloadTaskSettingsDialog(
            task = target,
            repository = repository,
            onDismiss = { settingsTask = null },
            onSaved = {
                settingsTask = null
                scope.launch { reloadTasks() }
            },
        )
    }

    // 删除下载任务二次确认弹窗
    confirmDeleteTask?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDeleteTask = null },
            title = { Text(moviePilotText("确认删除下载任务及文件")) },
            text = { Text(moviePilotText(
                "确定要从下载器「%@」中删除任务「%@」及其源文件吗？此操作不可撤销。",
                target.downloader, target.name.ifBlank { target.title },
            )) },
            dismissButton = {
                TextButton(onClick = { confirmDeleteTask = null }) { Text(moviePilotText("取消")) }
            },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDeleteTask = null
                    val key = taskKey(deleting)
                    if (pendingTaskActions.containsKey(key)) return@TextButton
                    pendingTaskActions[key] = "delete"
                    scope.launch {
                        val message = try {
                            val (ok, msg) = repository.removeDownload(deleting.hash, deleting.downloader)
                            if (ok) tasks = tasks.filterNot { taskKey(it) == key }
                            msg
                        } finally {
                            pendingTaskActions.remove(key)
                        }
                        snackbar?.showSnackbar(message)
                    }
                }) {
                    Text(moviePilotText("确认删除"), color = colors.danger)
                }
            },
        )
    }
}

fun formatBytes(bytes: Double): String {
    if (bytes <= 0) return "0 B"
    val units = arrayOf("B", "KB", "MB", "GB", "TB")
    var v = bytes
    var idx = 0
    while (v >= 1024 && idx < units.lastIndex) {
        v /= 1024
        idx++
    }
    return String.format("%.2f %s", v, units[idx])
}

/** 将下载速率字符串（如 `12.5 MB/s` / `820 KB/s`）解析为字节每秒用于排序。 */
private fun parseDownloadSpeedBytesPerSec(raw: String): Double {
    val clean = raw.trim().uppercase()
    if (clean.isEmpty()) return 0.0
    val match = Regex("""(\d+(?:\.\d+)?)\s*(T|G|M|K)?I?B?""").find(clean) ?: return 0.0
    val value = match.groupValues[1].toDoubleOrNull() ?: return 0.0
    val multiplier = when (match.groupValues[2]) {
        "T" -> 1024.0 * 1024.0 * 1024.0 * 1024.0
        "G" -> 1024.0 * 1024.0 * 1024.0
        "M" -> 1024.0 * 1024.0
        "K" -> 1024.0
        else -> 1.0
    }
    return value * multiplier
}
