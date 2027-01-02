package com.moviepilot.feature.automation

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ShowChart
import androidx.compose.material.icons.rounded.AccountTree
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.FitScreen
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.RestartAlt
import androidx.compose.material.icons.rounded.Save
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.WifiTethering
import androidx.compose.material.icons.rounded.ZoomIn
import androidx.compose.material.icons.rounded.ZoomOut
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
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormMultilineRow
import com.moviepilot.designsystem.NativeFormSearchBar
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeFormToggleRow
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.key
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicCircleButton
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeGlassFab
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeNetworkEntityLogo
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.designsystem.skeletonRootSemantics
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.RustCoreBridge
import com.moviepilot.rustbridge.SiteEditor
import com.moviepilot.rustbridge.SitePolicy
import com.moviepilot.rustbridge.SiteFormOptions
import com.moviepilot.rustbridge.SiteItemDto
import com.moviepilot.rustbridge.SiteUserDataPointDto
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.WorkflowActionCatalogDto
import com.moviepilot.rustbridge.WorkflowActionDto
import com.moviepilot.rustbridge.WorkflowFlowEdgeDto
import com.moviepilot.rustbridge.WorkflowItemDto
import com.moviepilot.rustbridge.WorkflowShareDto
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import java.util.UUID
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

private val workflowJson = Json { ignoreUnknownKeys = true; isLenient = true }

private fun workflowStateMeta(state: String): Pair<String, String> = when (state.uppercase()) {
    "R" -> "运行中" to "info"
    "S" -> "已完成" to "success"
    "F" -> "失败" to "danger"
    "P" -> "已停用" to "warning"
    else -> "待触发" to "accent"
}

private fun workflowTriggerSummary(wf: WorkflowItemDto): String = when (wf.triggerType.lowercase()) {
    "event" -> "事件 · ${wf.eventType.ifBlank { "未设置" }}"
    "manual" -> "手动触发"
    else -> if (wf.timer.isBlank()) "手动触发" else RustCoreBridge.analyzeCron(wf.timer).descriptionZh
}

private fun parseActionDataMap(dataJson: String): Map<String, JsonElement> {
    if (dataJson.isBlank()) return emptyMap()
    return runCatching { workflowJson.parseToJsonElement(dataJson).jsonObject.toMap() }.getOrDefault(emptyMap())
}

/**
 * Android Material 3 工作流中心（全面对齐 iOS `NativeWorkflowsPage`）：
 * - 支持新增/编辑工作流（名称、描述、定时/事件/手动触发）、完整五态徽章、从头/继续运行、启停、分享到社区、重置状态、删除与社区一键复用。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun WorkflowsScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
    onOpenCanvas: (WorkflowItemDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val haptic = LocalHapticFeedback.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val pagerState = rememberPagerState(initialPage = 0, pageCount = { 2 })
    val authScope by repository.globalSearchSession.collectAsState()
    val session by repository.session.collectAsState()
    val focusManager = LocalFocusManager.current
    val shareListState = rememberLazyListState()

    var workflows by remember(authScope) { mutableStateOf<List<WorkflowItemDto>>(emptyList()) }
    var shares by remember(authScope) { mutableStateOf<List<WorkflowShareDto>>(emptyList()) }
    var shareDraft by remember(authScope) { mutableStateOf("") }
    var shareName by remember(authScope) { mutableStateOf("") }
    var appliedShareName by remember(authScope) { mutableStateOf("") }
    var shareReload by remember(authScope) { mutableStateOf(0) }
    var shareGeneration by remember(authScope) { mutableStateOf(0) }
    var sharesHaveMore by remember(authScope) { mutableStateOf(false) }
    var loadingMoreShares by remember(authScope) { mutableStateOf(false) }
    var nextSharePage by remember(authScope) { mutableStateOf(1) }
    var failedSharePage by remember(authScope) { mutableStateOf<Int?>(null) }
    var isLoadingMy by remember(authScope) { mutableStateOf(true) }
    var isLoadingShares by remember(authScope) { mutableStateOf(true) }
    var isRefreshing by remember { mutableStateOf(false) }
    var showCreateSheet by remember { mutableStateOf(false) }
    var editingWorkflow by remember { mutableStateOf<WorkflowItemDto?>(null) }
    var editingBaseline by remember { mutableStateOf<WorkflowItemDto?>(null) }
    var editReadError by remember { mutableStateOf<String?>(null) }
    var isLoadingEdit by remember { mutableStateOf(false) }
    var isSavingEdit by remember { mutableStateOf(false) }
    var editReadTicket by remember { mutableStateOf(0) }
    var myReadError by remember { mutableStateOf<String?>(null) }
    var myReadTicket by remember(authScope) { mutableStateOf(0) }
    var confirmResetWorkflow by remember { mutableStateOf<WorkflowItemDto?>(null) }
    var confirmDeleteWorkflow by remember { mutableStateOf<WorkflowItemDto?>(null) }
    var forkedShareIds by remember(authScope) { mutableStateOf<Set<Int>>(emptySet()) }
    var forkingShareId by remember(authScope) { mutableStateOf<Int?>(null) }

    /** 从服务器第一页或下一页读取，续页失败保留当前列表。 */
    suspend fun loadSharePage(reset: Boolean) {
        val owner = session as? SessionState.Authenticated ?: return
        val name = shareName
        if (reset) {
            shareGeneration++
            isLoadingShares = true
            loadingMoreShares = false
            if (appliedShareName != name) {
                appliedShareName = name
                shares = emptyList()
                sharesHaveMore = false
            }
        } else {
            if (isLoadingShares || loadingMoreShares || !sharesHaveMore || failedSharePage == 1) return
            loadingMoreShares = true
        }
        val ticket = shareGeneration
        val page = if (reset) 1 else nextSharePage
        failedSharePage = null
        try {
            val result = repository.fetchWorkflowSharePage(page, 30, name, owner)
            if (ticket != shareGeneration || name != shareName || repository.globalSearchSession.value !== authScope) return
            result.fold(
                onSuccess = { batch ->
                    val existing = if (reset) emptyList() else shares
                    val known = existing.mapTo(mutableSetOf()) { it.listKey }
                    shares = existing + batch.items.filter { known.add(it.listKey) }
                    sharesHaveMore = batch.hasMore
                    nextSharePage = page + 1
                    if (reset) shareListState.requestScrollToItem(0)
                },
                onFailure = { failedSharePage = page },
            )
        } finally {
            if (ticket == shareGeneration) {
                if (reset) isLoadingShares = false else loadingMoreShares = false
            }
        }
    }

    /** 提交名称搜索，清空焦点并从第一页刷新。 */
    fun submitShareSearch() {
        shareName = shareDraft.trim()
        shareReload++
        focusManager.clearFocus()
    }

    /** 失败保留已有列表；只有最新请求才能结束加载和更新错误状态。 */
    suspend fun loadPage(page: Int) {
        if (page == 1) {
            loadSharePage(reset = true)
            return
        }
        val ticket = ++myReadTicket
        try {
            val result = repository.fetchWorkflows()
            if (ticket == myReadTicket) result.fold(
                onSuccess = { workflows = it; myReadError = null },
                onFailure = { myReadError = "工作流读取失败，请重试" },
            )
        } finally {
            if (ticket == myReadTicket) {
                isLoadingMy = false
                isRefreshing = false
            }
        }
    }

    /** 元数据编辑同样必须先取得完整详情，不能拿列表旧快照整体保存。 */
    fun openWorkflowEditor(target: WorkflowItemDto) {
        val ticket = ++editReadTicket
        editingWorkflow = target
        editingBaseline = null
        editReadError = null
        isLoadingEdit = true
        scope.launch {
            try {
                val result = repository.fetchWorkflowDetail(target.id)
                if (ticket == editReadTicket && editingWorkflow?.id == target.id) result.fold(
                    onSuccess = { editingBaseline = it },
                    onFailure = { editReadError = "完整工作流详情读取失败，请重试" },
                )
            } finally { if (ticket == editReadTicket) isLoadingEdit = false }
        }
    }

    LaunchedEffect(authScope) { loadPage(0) }
    LaunchedEffect(authScope, shareReload) { loadSharePage(reset = true) }

    val myTabTitle = if (isLoadingMy && workflows.isEmpty()) "我的工作流" else "我的工作流 (${workflows.size})"
    val sharesReadError = if (failedSharePage == 1) "社区分享读取失败，请重试" else null

    ExpressiveTintedScaffold(
        title = "工作流",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Add,
                contentDescription = "新增工作流",
                onClick = { showCreateSheet = true },
            )
        },
        headerExtra = {
            ExpressivePillTabRow(
                tabs = listOf(myTabTitle, "社区分享"),
                selectedIndex = pagerState.currentPage,
                onSelect = { idx -> scope.launch { pagerState.animateScrollToPage(idx) } },
                onTintedHeader = true,
            )
            if (pagerState.currentPage == 1) {
                NativeFormSearchBar(
                    value = shareDraft,
                    onValueChange = { value ->
                        shareDraft = value
                        if (value.trim().isEmpty() && shareName.isNotEmpty()) submitShareSearch()
                    },
                    placeholder = "搜索社区工作流",
                    modifier = Modifier.padding(horizontal = margin),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { submitShareSearch() }),
                    trailing = { TextButton(onClick = { submitShareSearch() }) { Text("搜索") } },
                )
            }
        },
    ) {
        HorizontalPager(state = pagerState, modifier = Modifier.fillMaxSize()) { pageIdx ->
            PullToRefreshBox(
                isRefreshing = if (pageIdx == 0) isRefreshing else isLoadingShares && shares.isNotEmpty(),
                onRefresh = {
                    if (pageIdx == 0) isRefreshing = true
                    scope.launch { loadPage(pageIdx) }
                },
                modifier = Modifier.fillMaxSize(),
            ) {
                val pageInitialLoading = if (pageIdx == 0) {
                    isLoadingMy && workflows.isEmpty()
                } else {
                    isLoadingShares && shares.isEmpty()
                }
                if (pageInitialLoading) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.WorkflowCard,
                        count = 4,
                        contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = 96.dp + bottomOverlayInset),
                    )
                } else {
                    LazyColumn(
                        state = if (pageIdx == 0) rememberLazyListState() else shareListState,
                        contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = 96.dp + bottomOverlayInset),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        val readError = if (pageIdx == 0) myReadError else sharesReadError
                        if (readError != null) {
                            item {
                                CinematicPanel(padding = 16.dp, showsShadow = false) {
                                    Column {
                                        Text(readError, color = colors.danger)
                                        TextButton(onClick = { scope.launch { loadPage(pageIdx) } }) { Text("重试读取") }
                                    }
                                }
                            }
                        }
                        if (pageIdx == 0) {
                            if (workflows.isEmpty() && myReadError == null) {
                                item {
                                    CinematicPanel(padding = 28.dp, showsShadow = false) {
                                        Column(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalAlignment = Alignment.CenterHorizontally,
                                            verticalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            Icon(Icons.Rounded.AccountTree, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(38.dp))
                                            Text("当前暂无自动化工作流", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                            Text(
                                                "点击右上角「+」新建自动化工作流，或切换至「社区分享」一键复用热门模板。",
                                                color = colors.textSecondary,
                                                fontSize = 13.sp,
                                                textAlign = TextAlign.Center,
                                            )
                                            NativeAdaptivePill(
                                                title = "新建工作流",
                                                selected = true,
                                                icon = Icons.Rounded.Add,
                                                onClick = { showCreateSheet = true },
                                            )
                                        }
                                    }
                                }
                            } else {
                                items(workflows, key = { it.id }) { wf ->
                                    val triggerDesc = remember(wf.triggerType, wf.timer, wf.eventType) {
                                        workflowTriggerSummary(wf)
                                    }
                                    val (stateLabel, stateTone) = workflowStateMeta(wf.state)
                                    val stateColor = when (stateTone) {
                                        "info" -> colors.info
                                        "success" -> colors.success
                                        "danger" -> colors.danger
                                        "warning" -> colors.warning
                                        else -> colors.accent
                                    }
                                    val isPaused = wf.state.equals("P", ignoreCase = true)
                                    var rowMenuOpen by remember { mutableStateOf(false) }

                                    CinematicPanel(
                                        padding = 16.dp,
                                        modifier = Modifier.clickable { onOpenCanvas(wf) },
                                    ) {
                                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Text(
                                                    text = wf.name,
                                                    color = colors.textPrimary,
                                                    fontSize = 16.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f),
                                                )
                                                Spacer(Modifier.width(8.dp))
                                                NativeAdaptiveBadge(text = stateLabel, tint = stateColor)
                                                Box {
                                                    IconButton(onClick = { rowMenuOpen = true }) {
                                                        Icon(Icons.Rounded.MoreVert, contentDescription = "更多操作", tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                                    }
                                                    DropdownMenu(expanded = rowMenuOpen, onDismissRequest = { rowMenuOpen = false }) {
                                                        DropdownMenuItem(
                                                            text = { Text("编辑工作流") },
                                                            leadingIcon = { Icon(Icons.Rounded.Edit, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                openWorkflowEditor(wf)
                                                            },
                                                        )
                                                        DropdownMenuItem(
                                                            text = { Text("继续运行") },
                                                            leadingIcon = { Icon(Icons.Rounded.PlayArrow, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                scope.launch {
                                                                    val (ok, msg) = repository.runWorkflow(wf.id, fromBegin = false)
                                                                    if (ok) loadPage(0)
                                                                    snackbar?.showSnackbar(msg)
                                                                }
                                                            },
                                                        )
                                                        DropdownMenuItem(
                                                            text = { Text(if (isPaused) "启用工作流" else "停用工作流") },
                                                            leadingIcon = { Icon(if (isPaused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                scope.launch {
                                                                    val (ok, msg) = if (isPaused) {
                                                                        repository.startWorkflow(wf.id)
                                                                    } else {
                                                                        repository.pauseWorkflow(wf.id)
                                                                    }
                                                                    if (ok) loadPage(0)
                                                                    snackbar?.showSnackbar(msg)
                                                                }
                                                            },
                                                        )
                                                        DropdownMenuItem(
                                                            text = { Text("分享到社区") },
                                                            leadingIcon = { Icon(Icons.Rounded.Share, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                scope.launch {
                                                                    val (ok, msg) = repository.shareWorkflow(wf)
                                                                    if (ok) loadPage(1)
                                                                    snackbar?.showSnackbar(msg)
                                                                }
                                                            },
                                                        )
                                                        DropdownMenuItem(
                                                            text = { Text("重置状态") },
                                                            leadingIcon = { Icon(Icons.Rounded.RestartAlt, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                confirmResetWorkflow = wf
                                                            },
                                                        )
                                                        DropdownMenuItem(
                                                            text = { Text("删除工作流", color = colors.danger) },
                                                            leadingIcon = { Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                confirmDeleteWorkflow = wf
                                                            },
                                                        )
                                                    }
                                                }
                                            }
                                            if (wf.description.isNotBlank()) {
                                                Text(wf.description, color = colors.textSecondary, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                            }
                                            if (wf.result.isNotBlank()) {
                                                Text(
                                                    text = "最近结果：${wf.result}",
                                                    color = if (wf.state.equals("F", ignoreCase = true)) colors.danger else colors.textMuted,
                                                    fontSize = 12.sp,
                                                    maxLines = 2,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Text(
                                                    text = "${wf.actions.size} 节点 · 已执行 ${wf.runCount} 次 · $triggerDesc",
                                                    color = colors.textMuted,
                                                    fontSize = 12.sp,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f),
                                                )
                                                Spacer(Modifier.width(8.dp))
                                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                    NativeAdaptivePill(
                                                        title = "运行",
                                                        selected = false,
                                                        icon = Icons.Rounded.PlayArrow,
                                                        onClick = {
                                                            scope.launch {
                                                                val (ok, msg) = repository.runWorkflow(wf.id, fromBegin = true)
                                                                if (ok) loadPage(0)
                                                                snackbar?.showSnackbar(msg)
                                                            }
                                                        },
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                            if (shares.isEmpty() && sharesReadError == null) {
                                item {
                                    CinematicPanel(padding = 26.dp, showsShadow = false) {
                                        Text("暂无匹配的社区工作流", color = colors.textSecondary, fontSize = 14.sp)
                                    }
                                }
                            } else {
                                items(shares, key = { it.listKey }) { sh ->
                                    val isForked = sh.id in forkedShareIds
                                    val isForking = forkingShareId == sh.id
                                    CinematicPanel(padding = 16.dp, showsShadow = false) {
                                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Text(
                                                    text = sh.shareTitle.ifBlank { sh.name },
                                                    color = colors.textPrimary,
                                                    fontSize = 16.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    modifier = Modifier.weight(1f),
                                                )
                                                Spacer(Modifier.width(8.dp))
                                                NativeAdaptiveBadge("🔥 ${sh.count}", tint = colors.warning)
                                            }
                                            if (sh.shareComment.isNotBlank() || sh.description.isNotBlank()) {
                                                Text(
                                                    text = sh.shareComment.ifBlank { sh.description },
                                                    color = colors.textSecondary,
                                                    fontSize = 13.sp,
                                                    maxLines = 2,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Column(modifier = Modifier.weight(1f)) {
                                                    Text("作者：${sh.shareUser.ifBlank { "社区用户" }}", color = colors.textMuted, fontSize = 12.sp)
                                                    if (sh.date.isNotBlank()) {
                                                        Text(sh.date.take(10), color = colors.textMuted, fontSize = 11.sp)
                                                    }
                                                }
                                                NativeAdaptivePill(
                                                    title = when {
                                                        isForked -> "已复用"
                                                        isForking -> "复用中…"
                                                        else -> "复用工作流"
                                                    },
                                                    selected = !isForked,
                                                    icon = Icons.Rounded.Add,
                                                    onClick = {
                                                        val owner = session as? SessionState.Authenticated
                                                        if (owner != null && !isForked && !isForking) {
                                                            forkingShareId = sh.id
                                                            scope.launch {
                                                                val (ok, msg) = repository.forkWorkflowShare(sh, owner)
                                                                if (repository.globalSearchSession.value !== authScope) return@launch
                                                                forkingShareId = null
                                                                if (ok) {
                                                                    forkedShareIds = forkedShareIds + sh.id
                                                                    loadPage(0)
                                                                }
                                                                snackbar?.showSnackbar(msg)
                                                            }
                                                        }
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            if (sharesHaveMore && !isLoadingShares && failedSharePage != 1) {
                                item {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.Center,
                                    ) {
                                        if (loadingMoreShares) {
                                            CircularProgressIndicator(modifier = Modifier.size(24.dp))
                                        } else {
                                            TextButton(onClick = { scope.launch { loadSharePage(reset = false) } }) {
                                                Text(if (failedSharePage != null) "读取失败，重试" else "加载更多")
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

    if (editingWorkflow != null && editingBaseline == null) {
        NativeGlassSheet(onDismissRequest = { if (!isSavingEdit) { editingWorkflow = null; editReadTicket++ } }) {
            Column(modifier = Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("读取完整工作流", color = colors.textPrimary, fontWeight = FontWeight.Bold)
                if (isLoadingEdit) CircularProgressIndicator(color = colors.accent)
                editReadError?.let { Text(it, color = colors.danger) }
                TextButton(onClick = { editingWorkflow?.let(::openWorkflowEditor) }, enabled = !isLoadingEdit) { Text("重试读取") }
            }
        }
    }
    if (showCreateSheet || editingBaseline != null) {
        WorkflowEditorSheet(
            existing = editingBaseline,
            isSaving = isSavingEdit,
            onDismiss = {
                if (!isSavingEdit) {
                    showCreateSheet = false
                    editingWorkflow = null
                    editingBaseline = null
                    editReadTicket++
                }
            },
            onSave = { name, desc, triggerType, timer, eventType ->
                val target = editingBaseline
                if (!isSavingEdit) scope.launch {
                    isSavingEdit = true
                    try {
                        val (ok, msg) = if (target == null) {
                            repository.createWorkflow(name, desc, triggerType, timer, eventType)
                        } else {
                            repository.updateWorkflow(
                                target.copy(
                                    name = name,
                                    description = desc,
                                    triggerType = triggerType,
                                    timer = if (triggerType == "timer") timer else "",
                                    eventType = if (triggerType == "event") eventType else "",
                                ),
                                baseline = target,
                            ).let { it.success to it.message }
                        }
                        if (ok) {
                            showCreateSheet = false
                            editingWorkflow = null
                            editingBaseline = null
                            loadPage(0)
                        }
                        snackbar?.showSnackbar(msg)
                    } finally { isSavingEdit = false }
                }
            },
        )
    }

    confirmResetWorkflow?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmResetWorkflow = null },
            title = { Text("重置工作流状态") },
            text = { Text("确定要重置工作流「${target.name}」的运行状态和上下文进度吗？") },
            dismissButton = {
                TextButton(onClick = { confirmResetWorkflow = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(onClick = {
                    val resetting = target
                    confirmResetWorkflow = null
                    scope.launch {
                        val (ok, msg) = repository.resetWorkflow(resetting.id)
                        if (ok) loadPage(0)
                        snackbar?.showSnackbar(msg)
                    }
                }) {
                    Text("确认重置", color = colors.warning)
                }
            },
        )
    }

    confirmDeleteWorkflow?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmDeleteWorkflow = null },
            title = { Text("确认删除工作流") },
            text = { Text("确定要永久删除工作流「${target.name}」吗？") },
            dismissButton = {
                TextButton(onClick = { confirmDeleteWorkflow = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(onClick = {
                    val deleting = target
                    confirmDeleteWorkflow = null
                    scope.launch {
                        val (ok, msg) = repository.deleteWorkflow(deleting.id)
                        if (ok) {
                            workflows = workflows.filterNot { it.id == deleting.id }
                        }
                        snackbar?.showSnackbar(msg)
                    }
                }) {
                    Text("确认删除", color = colors.danger)
                }
            },
        )
    }
}

/** 完整详情就绪后编辑元数据，保存期间冻结草稿并按回执决定是否关闭。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WorkflowEditorSheet(
    existing: WorkflowItemDto?,
    isSaving: Boolean,
    onDismiss: () -> Unit,
    onSave: (name: String, description: String, triggerType: String, timer: String, eventType: String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember(existing) { mutableStateOf(existing?.name ?: "") }
    var description by remember(existing) { mutableStateOf(existing?.description ?: "") }
    var triggerType by remember(existing) { mutableStateOf(existing?.triggerType?.ifBlank { "timer" } ?: "timer") }
    var timer by remember(existing) { mutableStateOf(existing?.timer?.ifBlank { "0 */6 * * *" } ?: "0 */6 * * *") }
    var eventType by remember(existing) { mutableStateOf(existing?.eventType ?: "") }

    NativeGlassSheet(onDismissRequest = { if (!isSaving) onDismiss() }) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = if (existing == null) "新增工作流" else "编辑工作流",
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                )
                TextButton(onClick = onDismiss, enabled = !isSaving) { Text("取消") }
            }

            NativeFormSection(title = "基本信息") {
                NativeFormInputRow(
                    label = "工作流名称 *",
                    value = name,
                    onValueChange = { if (!isSaving) name = it },
                    placeholder = "输入工作流名称",
                )
                NativeFormDivider()
                NativeFormMultilineRow(
                    label = "描述",
                    value = description,
                    onValueChange = { if (!isSaving) description = it },
                    placeholder = "可选描述说明",
                    minLines = 2,
                    maxLines = 4,
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("触发方式", color = colors.textSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("timer" to "定时调度", "event" to "事件触发", "manual" to "仅手动").forEach { (id, label) ->
                        NativeAdaptivePill(
                            title = label,
                            selected = triggerType == id,
                            onClick = { if (!isSaving) triggerType = id },
                        )
                    }
                }
            }

            if (triggerType == "timer") {
                NativeFormSection(
                    title = "定时配置",
                    footer = timer.takeIf { it.isNotBlank() }?.let { RustCoreBridge.analyzeCron(it).descriptionZh },
                ) {
                    NativeFormInputRow(
                        label = "Cron 表达式",
                        value = timer,
                        onValueChange = { if (!isSaving) timer = it },
                        placeholder = "0 */6 * * *",
                        monospace = true,
                    )
                }
            } else if (triggerType == "event") {
                NativeFormSection(title = "事件配置") {
                    NativeFormInputRow(
                        label = "事件标识",
                        value = eventType,
                        onValueChange = { if (!isSaving) eventType = it },
                        placeholder = "transfer.complete",
                        monospace = true,
                    )
                }
            }

            Button(
                onClick = { onSave(name.trim(), description.trim(), triggerType, timer.trim(), eventType.trim()) },
                enabled = !isSaving && name.trim().isNotEmpty(),
                colors = ButtonDefaults.buttonColors(
                    containerColor = colors.accent,
                    contentColor = colors.primaryButtonFg,
                ),
                modifier = Modifier.fillMaxWidth().height(46.dp),
            ) {
                Text(if (existing == null) "创建工作流" else "保存修改", color = colors.primaryButtonFg, fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

/**
 * 纯 Compose 原生可编辑工作流画布（全面对齐 iOS `NativeWorkflowCanvasPage`）：
 * - 加载最新 `/api/v1/workflow/{id}` 详情与 `/api/v1/workflow/actions` 动作目录；
 * - 支持双指缩放平移、单节点拖拽重排、带方向箭头贝塞尔连线、添加/删除节点、动态节点参数编辑、连线管理与保存回写 `PUT /api/v1/workflow/{id}`。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WorkflowCanvasScreen(
    workflow: WorkflowItemDto,
    onBack: () -> Unit,
    repository: MoviePilotRepository? = null,
) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val isWideCanvas = AdaptiveDeviceLayout.isWideCanvas()
    val compactHeight = AdaptiveDeviceLayout.isCompactHeight()
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val nodeWidthDp = 176f
    val nodeHeightDp = 92f
    val nodeWidthPx = with(density) { nodeWidthDp.dp.toPx() }
    val nodeHeightPx = with(density) { nodeHeightDp.dp.toPx() }

    var activeWorkflow by remember(workflow.id) { mutableStateOf(workflow) }
    var nodes by remember(workflow.id) { mutableStateOf(if (repository == null) resolveNonOverlappingNodes(workflow.actions) else emptyList()) }
    var edges by remember(workflow.id) { mutableStateOf(if (repository == null) workflow.flows else emptyList()) }
    var actionCatalog by remember { mutableStateOf<List<WorkflowActionCatalogDto>>(emptyList()) }
    var isLoadingDetail by remember(workflow.id) { mutableStateOf(repository != null && workflow.id > 0) }
    var isSaving by remember { mutableStateOf(false) }
    var baseline by remember(workflow.id) { mutableStateOf<WorkflowItemDto?>(null) }
    var detailError by remember(workflow.id) { mutableStateOf<String?>(null) }
    var catalogError by remember(workflow.id) { mutableStateOf<String?>(null) }
    var catalogLoaded by remember(workflow.id) { mutableStateOf(false) }
    var isLoadingCatalog by remember(workflow.id) { mutableStateOf(false) }
    var hasUnsavedChanges by remember(workflow.id) { mutableStateOf(false) }
    var showDiscardChangesDialog by remember(workflow.id) { mutableStateOf(false) }
    var canvasSizePx by remember { mutableStateOf(IntSize.Zero) }

    var scale by remember { mutableFloatStateOf(0.86f) }
    var panX by remember { mutableFloatStateOf(with(density) { 18.dp.toPx() }) }
    var panY by remember { mutableFloatStateOf(with(density) { (if (compactHeight) 18.dp else 42.dp).toPx() }) }
    var selectedNodeId by remember(workflow.id) { mutableStateOf<String?>(null) }

    fun requestNavigateBack() {
        if (hasUnsavedChanges) {
            showDiscardChangesDialog = true
        } else {
            onBack()
        }
    }

    /** 将画布所有节点居中并自动缩放以完整适配当前视口。 */
    fun fitNodesToViewport() {
        if (nodes.isEmpty() || canvasSizePx.width <= 0 || canvasSizePx.height <= 0) {
            scale = 0.86f
            panX = with(density) { 18.dp.toPx() }
            panY = with(density) { (if (compactHeight) 18.dp else 42.dp).toPx() }
            return
        }
        val minX = nodes.minOf { with(density) { it.x.dp.toPx() } }
        val minY = nodes.minOf { with(density) { it.y.dp.toPx() } }
        val maxX = nodes.maxOf { with(density) { it.x.dp.toPx() } + nodeWidthPx }
        val maxY = nodes.maxOf { with(density) { it.y.dp.toPx() } + nodeHeightPx }
        val contentW = (maxX - minX).coerceAtLeast(nodeWidthPx)
        val contentH = (maxY - minY).coerceAtLeast(nodeHeightPx)
        val pad = with(density) { 36.dp.toPx() }
        val availW = (canvasSizePx.width - pad * 2f).coerceAtLeast(1f)
        val availH = (canvasSizePx.height - pad * 2f).coerceAtLeast(1f)
        val fitScale = minOf(availW / contentW, availH / contentH).coerceIn(0.45f, 1.35f)
        scale = fitScale
        panX = (canvasSizePx.width - contentW * fitScale) * 0.5f - minX * fitScale
        panY = (canvasSizePx.height - contentH * fitScale) * 0.5f - minY * fitScale
    }

    BackHandler(enabled = hasUnsavedChanges) {
        showDiscardChangesDialog = true
    }

    var showAddNodeSheet by remember { mutableStateOf(false) }
    var showNodeEditorSheet by remember { mutableStateOf(false) }
    var showLinkSheet by remember { mutableStateOf(false) }

    /** 完整详情成功前不展示列表快照为可编辑画布。 */
    suspend fun loadDetail() {
        val repo = repository ?: return
        if (baseline != null) return
        isLoadingDetail = true
        try {
            repo.fetchWorkflowDetail(workflow.id).fold(
                onSuccess = { detail ->
                    activeWorkflow = detail
                    baseline = detail
                    nodes = resolveNonOverlappingNodes(detail.actions)
                    edges = detail.flows
                    hasUnsavedChanges = false
                    detailError = null
                },
                onFailure = { detailError = "完整工作流详情读取失败，请重试" },
            )
        } finally { isLoadingDetail = false }
    }

    /** 动作目录重试仅更新目录，保留画布中尚未保存的编辑。 */
    suspend fun loadCatalog() {
        val repo = repository ?: return
        if (isLoadingCatalog) return
        isLoadingCatalog = true
        try {
            repo.fetchWorkflowActionCatalog().fold(
                onSuccess = { actionCatalog = it; catalogLoaded = true; catalogError = null },
                onFailure = { catalogError = "动作目录读取失败，请重试" },
            )
        } finally { isLoadingCatalog = false }
    }

    LaunchedEffect(workflow.id, repository) {
        if (repository != null && workflow.id > 0) coroutineScope {
            launch { loadDetail() }
            launch { loadCatalog() }
        }
    }
    val canEdit = repository != null && baseline != null && !isLoadingDetail && !isSaving

    val selectedNode = nodes.firstOrNull { it.id == selectedNodeId }
    val (stateLabel, stateTone) = workflowStateMeta(activeWorkflow.state)
    val stateColor = when (stateTone) {
        "info" -> colors.info
        "success" -> colors.success
        "danger" -> colors.danger
        "warning" -> colors.warning
        else -> colors.accent
    }
    val isPaused = activeWorkflow.state.equals("P", ignoreCase = true)

    /** 只有完整详情基线与实际编辑同时存在时才整体保存；失败保留当前草稿。 */
    fun saveCanvas() {
        val repo = repository ?: return
        val original = baseline ?: return
        if (activeWorkflow.id <= 0 || !canEdit || !hasUnsavedChanges) return
        isSaving = true
        scope.launch {
            try {
                val payload = activeWorkflow.copy(actions = nodes, flows = edges)
                val result = repo.updateWorkflow(payload, baseline = original)
                if (result.success) {
                    val saved = payload.copy(definitionRevision = result.definitionRevision)
                    activeWorkflow = saved
                    baseline = saved
                    hasUnsavedChanges = false
                }
                snackbar?.showSnackbar(result.message)
            } finally { isSaving = false }
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        ExpressiveTintedScaffold(
            title = activeWorkflow.name,
            subtitle = "${nodes.size} 节点 · ${edges.size} 连线",
            onBack = { requestNavigateBack() },
            actions = {
                if (repository != null && activeWorkflow.id > 0) {
                    if (canEdit && catalogLoaded) ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Add,
                        contentDescription = "添加动作节点",
                        onClick = { showAddNodeSheet = true },
                    )
                    if (canEdit && hasUnsavedChanges) ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Save,
                        contentDescription = "保存画布",
                        onClick = { saveCanvas() },
                    )
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.PlayCircle,
                        contentDescription = "从头运行",
                        onClick = {
                            scope.launch {
                                val (_, msg) = repository.runWorkflow(activeWorkflow.id, fromBegin = true)
                                snackbar?.showSnackbar(msg)
                            }
                        },
                    )
                }
            },
        ) {
            Column(modifier = Modifier.fillMaxSize()) {
                if (catalogError != null) {
                    Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(catalogError!!, color = colors.danger, modifier = Modifier.weight(1f))
                        TextButton(onClick = { scope.launch { loadCatalog() } }, enabled = !isLoadingCatalog) { Text("重试目录") }
                    }
                }
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = if (compactHeight) 4.dp else 8.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        NativeAdaptiveBadge(text = stateLabel, tint = stateColor)
                        if (hasUnsavedChanges) {
                            NativeAdaptiveBadge(text = "未保存", tint = colors.warning)
                        }
                        if (repository != null && activeWorkflow.id > 0) {
                            NativeAdaptivePill(
                                title = if (isPaused) "启用" else "停用",
                                selected = false,
                                icon = if (isPaused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                                onClick = {
                                    scope.launch {
                                        val (ok, msg) = if (isPaused) {
                                            repository.startWorkflow(activeWorkflow.id)
                                        } else {
                                            repository.pauseWorkflow(activeWorkflow.id)
                                        }
                                        if (ok) {
                                            activeWorkflow = activeWorkflow.copy(state = if (isPaused) "W" else "P")
                                        }
                                        snackbar?.showSnackbar(msg)
                                    }
                                },
                            )
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        IconButton(onClick = { scale = (scale - 0.12f).coerceAtLeast(0.45f) }) {
                            Icon(Icons.Rounded.ZoomOut, contentDescription = "缩小", tint = colors.textPrimary, modifier = Modifier.size(18.dp))
                        }
                        Box(
                            modifier = Modifier.clickable {
                                scale = 0.86f
                                panX = with(density) { 18.dp.toPx() }
                                panY = with(density) { (if (compactHeight) 18.dp else 42.dp).toPx() }
                            },
                        ) {
                            NativeAdaptiveBadge("${(scale * 100).roundToInt()}%")
                        }
                        IconButton(onClick = { scale = (scale + 0.12f).coerceAtMost(1.8f) }) {
                            Icon(Icons.Rounded.ZoomIn, contentDescription = "放大", tint = colors.textPrimary, modifier = Modifier.size(18.dp))
                        }
                        NativeAdaptivePill(
                            title = "居中适配",
                            selected = false,
                            icon = Icons.Rounded.FitScreen,
                            onClick = { fitNodesToViewport() },
                        )
                    }
                }

                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .onSizeChanged { canvasSizePx = it }
                        .pointerInput(Unit) {
                            detectTapGestures(onTap = { selectedNodeId = null })
                        }
                        .pointerInput(Unit) {
                            detectTransformGestures { _, pan, zoom, _ ->
                                scale = (scale * zoom).coerceIn(0.45f, 1.8f)
                                panX += pan.x
                                panY += pan.y
                            }
                        },
                ) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val step = 28.dp.toPx() * scale
                        if (step > 8f) {
                            val dotColor = if (colors.isDark) Color.White.copy(alpha = 0.12f) else Color.Black.copy(alpha = 0.10f)
                            var x = ((panX % step) + step) % step
                            while (x < size.width) {
                                var y = ((panY % step) + step) % step
                                while (y < size.height) {
                                    drawCircle(dotColor, radius = 1.6f, center = Offset(x, y))
                                    y += step
                                }
                                x += step
                            }
                        }

                        val nodeMap = nodes.associateBy { it.id }
                        edges.forEach { edge ->
                            val src = nodeMap[edge.source] ?: return@forEach
                            val dst = nodeMap[edge.target] ?: return@forEach
                            val isHighlighted = selectedNodeId != null && (edge.source == selectedNodeId || edge.target == selectedNodeId)
                            val isHorizontal = dst.x > src.x + nodeWidthDp * 0.55f
                            val sx: Float
                            val sy: Float
                            val ex: Float
                            val ey: Float
                            val c1x: Float
                            val c1y: Float
                            val c2x: Float
                            val c2y: Float
                            if (isHorizontal) {
                                sx = (src.x.dp.toPx() + nodeWidthPx) * scale + panX
                                sy = (src.y.dp.toPx() + nodeHeightPx * 0.48f) * scale + panY
                                ex = dst.x.dp.toPx() * scale + panX
                                ey = (dst.y.dp.toPx() + nodeHeightPx * 0.48f) * scale + panY
                                val ctrlSpan = ((ex - sx) * 0.48f).coerceAtLeast(48.dp.toPx() * scale)
                                c1x = sx + ctrlSpan; c1y = sy
                                c2x = ex - ctrlSpan; c2y = ey
                            } else {
                                sx = (src.x.dp.toPx() + nodeWidthPx * 0.5f) * scale + panX
                                sy = (src.y.dp.toPx() + nodeHeightPx * 0.94f) * scale + panY
                                ex = (dst.x.dp.toPx() + nodeWidthPx * 0.5f) * scale + panX
                                ey = dst.y.dp.toPx() * scale + panY
                                val ctrlSpan = ((ey - sy) * 0.52f).coerceAtLeast(36.dp.toPx() * scale)
                                c1x = sx; c1y = sy + ctrlSpan
                                c2x = ex; c2y = ey - ctrlSpan
                            }
                            val path = Path().apply {
                                moveTo(sx, sy)
                                cubicTo(c1x, c1y, c2x, c2y, ex, ey)
                            }
                            val edgeBrush = if (isHighlighted || selectedNodeId == null) {
                                Brush.linearGradient(listOf(colors.accent, colors.pink), start = Offset(sx, sy), end = Offset(ex, ey))
                            } else {
                                Brush.linearGradient(
                                    listOf(colors.textMuted.copy(alpha = 0.45f), colors.textMuted.copy(alpha = 0.45f)),
                                    start = Offset(sx, sy),
                                    end = Offset(ex, ey),
                                )
                            }
                            drawPath(
                                path = path,
                                brush = edgeBrush,
                                style = Stroke(width = (if (isHighlighted) 3.4f else 2.6f).dp.toPx() * scale, cap = StrokeCap.Round),
                            )
                            val angle = atan2((ey - c2y).toDouble(), (ex - c2x).toDouble())
                            val arrowLen = 9.dp.toPx() * scale
                            val arrowSpread = 0.45
                            val ax1 = ex - (arrowLen * cos(angle - arrowSpread)).toFloat()
                            val ay1 = ey - (arrowLen * sin(angle - arrowSpread)).toFloat()
                            val ax2 = ex - (arrowLen * cos(angle + arrowSpread)).toFloat()
                            val ay2 = ey - (arrowLen * sin(angle + arrowSpread)).toFloat()
                            val arrowColor = if (isHighlighted || selectedNodeId == null) colors.pink else colors.textMuted.copy(alpha = 0.55f)
                            drawLine(arrowColor, Offset(ex, ey), Offset(ax1, ay1), strokeWidth = 2.4.dp.toPx() * scale, cap = StrokeCap.Round)
                            drawLine(arrowColor, Offset(ex, ey), Offset(ax2, ay2), strokeWidth = 2.4.dp.toPx() * scale, cap = StrokeCap.Round)
                            drawCircle(colors.accent, radius = 4.dp.toPx() * scale, center = Offset(sx, sy))
                        }
                    }

                    if (detailError != null && baseline == null && !isLoadingDetail) {
                        CinematicPanel(padding = 24.dp, modifier = Modifier.align(Alignment.Center).padding(24.dp)) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(detailError!!, color = colors.danger)
                                TextButton(onClick = { scope.launch { loadDetail() } }) { Text("重试读取详情") }
                            }
                        }
                    } else if (isLoadingDetail && nodes.isEmpty()) {
                        CircularProgressIndicator(
                            color = colors.accent,
                            modifier = Modifier.align(Alignment.Center),
                        )
                    } else if (nodes.isEmpty()) {
                        CinematicPanel(
                            padding = 24.dp,
                            modifier = Modifier.align(Alignment.Center).padding(horizontal = 24.dp),
                        ) {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Icon(Icons.Rounded.AccountTree, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(36.dp))
                                Text("当前工作流还没有节点", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                Text(
                                    "点击右上角「+」添加动作节点并自动编排连线，拖动节点即可调整布局。",
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                    textAlign = TextAlign.Center,
                                )
                                if (canEdit && catalogLoaded) {
                                    NativeAdaptivePill(
                                        title = "添加动作节点",
                                        selected = true,
                                        icon = Icons.Rounded.Add,
                                        onClick = { showAddNodeSheet = true },
                                    )
                                }
                            }
                        }
                    }

                    nodes.forEach { node ->
                        val isSelected = selectedNodeId == node.id
                        Box(
                            modifier = Modifier
                                .offset {
                                    IntOffset(
                                        (with(density) { node.x.dp.toPx() } * scale + panX).roundToInt(),
                                        (with(density) { node.y.dp.toPx() } * scale + panY).roundToInt(),
                                    )
                                }
                                .graphicsLayer {
                                    transformOrigin = TransformOrigin(0f, 0f)
                                    scaleX = scale
                                    scaleY = scale
                                }
                                .width(nodeWidthDp.dp)
                                .clip(RoundedCornerShape(16.dp))
                                .background(
                                    if (isSelected) {
                                        colors.accent.copy(alpha = if (colors.isDark) 0.34f else 0.18f)
                                    } else {
                                        if (colors.isDark) Color(0xDD222736) else Color(0xF5FFFFFF)
                                    },
                                )
                                .border(
                                    width = if (isSelected) 1.6.dp else 0.9.dp,
                                    color = if (isSelected) colors.accent else colors.borderSubtle.copy(alpha = 0.65f),
                                    shape = RoundedCornerShape(16.dp),
                                )
                                .pointerInput(node.id, scale, canEdit) {
                                    if (canEdit) detectDragGestures(
                                        onDragStart = { selectedNodeId = node.id },
                                        onDrag = { change, dragAmount ->
                                            change.consume()
                                            val dxDp = with(density) { (dragAmount.x / scale).toDp().value }
                                            val dyDp = with(density) { (dragAmount.y / scale).toDp().value }
                                            nodes = nodes.map { cur ->
                                                if (cur.id == node.id) cur.copy(x = cur.x + dxDp, y = cur.y + dyDp) else cur
                                            }
                                            hasUnsavedChanges = true
                                        },
                                    )
                                }
                                .clickable { selectedNodeId = node.id }
                                .padding(12.dp),
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Box(Modifier.size(7.dp).clip(CircleShape).background(if (isSelected) colors.accent else colors.success))
                                    Text(node.name, color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                Text(node.type, color = colors.textSecondary, fontSize = 10.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (node.description.isNotBlank()) {
                                    Text(node.description, color = colors.textMuted, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
            }
        }

        if (selectedNode != null && canEdit) {
            CinematicPanel(
                padding = if (compactHeight) 12.dp else 15.dp,
                elevatedBlur = true,
                modifier = Modifier
                    .align(if (isWideCanvas) Alignment.BottomEnd else Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(
                        start = 16.dp,
                        end = 16.dp,
                        bottom = (if (compactHeight) 10.dp else 18.dp) + bottomOverlayInset,
                    )
                    .then(if (isWideCanvas) Modifier.widthIn(max = 380.dp) else Modifier.fillMaxWidth()),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(if (compactHeight) 6.dp else 10.dp)) {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(selectedNode.name, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text("${selectedNode.type} · 参数 ${selectedNode.paramCount} 项", color = colors.textSecondary, fontSize = 12.sp)
                        }
                        IconButton(onClick = { selectedNodeId = null }) {
                            Icon(Icons.Rounded.Close, contentDescription = "取消选中", tint = colors.textMuted, modifier = Modifier.size(20.dp))
                        }
                    }
                    if (selectedNode.description.isNotBlank()) {
                        Text(selectedNode.description, color = colors.textSecondary, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        NativeAdaptivePill(
                            title = "编辑参数",
                            selected = true,
                            icon = Icons.Rounded.Tune,
                            onClick = { showNodeEditorSheet = true },
                        )
                        NativeAdaptivePill(
                            title = "连线",
                            selected = false,
                            icon = Icons.Rounded.Link,
                            onClick = { showLinkSheet = true },
                        )
                        NativeAdaptivePill(
                            title = "删除",
                            selected = false,
                            icon = Icons.Rounded.Delete,
                            onClick = {
                                val removedNode = selectedNode
                                val prevNodes = nodes
                                val prevEdges = edges
                                val prevDirty = hasUnsavedChanges
                                val removingId = removedNode.id
                                nodes = nodes.filterNot { it.id == removingId }
                                edges = edges.filterNot { it.source == removingId || it.target == removingId }
                                selectedNodeId = null
                                hasUnsavedChanges = true
                                val host = snackbar
                                if (host != null) {
                                    scope.launch {
                                        val autoDismiss = launch {
                                            kotlinx.coroutines.delay(5_000L)
                                            host.currentSnackbarData?.dismiss()
                                        }
                                        val result = host.showSnackbar(
                                            message = "已删除节点「${removedNode.name}」",
                                            actionLabel = "撤销",
                                            duration = SnackbarDuration.Indefinite,
                                        )
                                        autoDismiss.cancel()
                                        if (result == SnackbarResult.ActionPerformed) {
                                            nodes = prevNodes
                                            edges = prevEdges
                                            selectedNodeId = removedNode.id
                                            hasUnsavedChanges = prevDirty
                                        }
                                    }
                                }
                            },
                        )
                    }
                }
            }
        } else if (nodes.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(bottom = (if (compactHeight) 8.dp else 14.dp) + bottomOverlayInset)
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                nodes.forEach { n ->
                    NativeAdaptivePill(
                        title = n.name,
                        selected = false,
                        onClick = { selectedNodeId = n.id },
                    )
                }
            }
        }
    }

    if (showDiscardChangesDialog) {
        AlertDialog(
            onDismissRequest = { showDiscardChangesDialog = false },
            title = { Text("放弃未保存修改") },
            text = { Text("当前有未保存的修改，确定放弃并返回吗？") },
            confirmButton = {
                TextButton(
                    onClick = {
                        showDiscardChangesDialog = false
                        onBack()
                    },
                ) { Text("放弃并返回", color = colors.danger) }
            },
            dismissButton = {
                TextButton(onClick = { showDiscardChangesDialog = false }) { Text("继续编辑") }
            },
        )
    }

    if (showAddNodeSheet && canEdit && catalogLoaded) {
        WorkflowAddNodeSheet(
            catalog = actionCatalog,
            onDismiss = { showAddNodeSheet = false },
            onSelect = { def ->
                val anchor = selectedNode ?: nodes.lastOrNull()
                val newId = "node_${UUID.randomUUID().toString().replace("-", "").take(8)}"
                val newX = if (anchor != null) anchor.x + 240f else 48f
                val newY = anchor?.y ?: 80f
                val parsedData = parseActionDataMap(def.dataJson)
                val newNode = WorkflowActionDto(
                    id = newId,
                    type = def.type,
                    name = def.name.ifBlank { def.type },
                    description = def.description,
                    x = newX,
                    y = newY,
                    paramCount = parsedData.size,
                    dataJson = def.dataJson.ifBlank { "{}" },
                )
                nodes = nodes + newNode
                if (anchor != null) {
                    edges = edges + WorkflowFlowEdgeDto(
                        id = "edge_${anchor.id}_$newId",
                        source = anchor.id,
                        target = newId,
                        animated = true,
                    )
                }
                selectedNodeId = newId
                hasUnsavedChanges = true
                showAddNodeSheet = false
            },
        )
    }

    if (showNodeEditorSheet && selectedNode != null && canEdit) {
        WorkflowNodeEditorSheet(
            node = selectedNode,
            onDismiss = { showNodeEditorSheet = false },
            onApply = { updated ->
                nodes = nodes.map { if (it.id == updated.id) updated else it }
                hasUnsavedChanges = true
                showNodeEditorSheet = false
            },
        )
    }

    if (showLinkSheet && selectedNode != null && canEdit) {
        WorkflowNodeLinkSheet(
            sourceNode = selectedNode,
            allNodes = nodes,
            edges = edges,
            onDismiss = { showLinkSheet = false },
            onToggleEdge = { targetId, enabled ->
                edges = if (enabled) {
                    if (edges.any { it.source == selectedNode.id && it.target == targetId }) edges
                    else edges + WorkflowFlowEdgeDto(
                        id = "edge_${selectedNode.id}_$targetId",
                        source = selectedNode.id,
                        target = targetId,
                        animated = true,
                    )
                } else {
                    edges.filterNot { it.source == selectedNode.id && it.target == targetId }
                }
                hasUnsavedChanges = true
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WorkflowAddNodeSheet(
    catalog: List<WorkflowActionCatalogDto>,
    onDismiss: () -> Unit,
    onSelect: (WorkflowActionCatalogDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var query by remember { mutableStateOf("") }
    val filtered = remember(catalog, query) {
        val q = query.trim().lowercase()
        if (q.isEmpty()) catalog
        else catalog.filter {
            it.name.lowercase().contains(q) || it.type.lowercase().contains(q) || it.description.lowercase().contains(q)
        }
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text("添加动作节点", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                TextButton(onClick = onDismiss) { Text("关闭") }
            }
            NativeFormSearchBar(
                value = query,
                onValueChange = { query = it },
                placeholder = "搜索动作名称或类型",
            )
            if (filtered.isEmpty()) {
                Text("暂无匹配的动作节点", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(vertical = 16.dp))
            } else {
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth().height(360.dp),
                ) {
                    items(filtered, key = { it.type }) { def ->
                        CinematicPanel(
                            padding = 14.dp,
                            modifier = Modifier.clickable { onSelect(def) },
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(def.name, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                Text(def.type, color = colors.accent, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                                if (def.description.isNotBlank()) {
                                    Text(def.description, color = colors.textSecondary, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WorkflowNodeEditorSheet(
    node: WorkflowActionDto,
    onDismiss: () -> Unit,
    onApply: (WorkflowActionDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember(node.id) { mutableStateOf(node.name) }
    var description by remember(node.id) { mutableStateOf(node.description) }
    var timeoutText by remember(node.id) { mutableStateOf(node.timeout?.toString() ?: "") }

    val initialMap = remember(node.id, node.dataJson) { parseActionDataMap(node.dataJson) }
    val boolParams = remember(node.id) {
        mutableStateMapOf<String, Boolean>().apply {
            initialMap.forEach { (k, v) ->
                (v as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull?.let { put(k, it) }
            }
        }
    }
    val textParams = remember(node.id) {
        mutableStateMapOf<String, String>().apply {
            initialMap.forEach { (k, v) ->
                val prim = v as? JsonPrimitive
                val isBool = prim != null && !prim.isString && prim.booleanOrNull != null
                if (!isBool) {
                    put(k, if (prim != null && prim.isString) prim.content else v.toString())
                }
            }
        }
    }
    val numericKeys = remember(node.id) {
        initialMap.filter { (_, v) ->
            val p = v as? JsonPrimitive
            p != null && !p.isString && p.booleanOrNull == null && (p.longOrNull != null || p.doubleOrNull != null)
        }.keys
    }
    var newParamKey by remember { mutableStateOf("") }
    var newParamVal by remember { mutableStateOf("") }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("节点参数配置", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    Text(node.type, color = colors.textSecondary, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                }
                TextButton(onClick = onDismiss) { Text("取消") }
            }

            NativeFormSection(title = "基础信息") {
                NativeFormInputRow(label = "节点名称", value = name, onValueChange = { name = it }, placeholder = "输入节点名称")
                NativeFormDivider()
                NativeFormMultilineRow(label = "节点说明", value = description, onValueChange = { description = it }, placeholder = "可选说明", minLines = 1, maxLines = 3)
                NativeFormDivider()
                NativeFormInputRow(label = "超时时间（秒）", value = timeoutText, onValueChange = { timeoutText = it.filter { ch -> ch.isDigit() } }, placeholder = "可选", monospace = true)
            }

            if (boolParams.isNotEmpty() || textParams.isNotEmpty()) {
                val sortedBools = boolParams.keys.sorted()
                val sortedTexts = textParams.keys.sorted()
                NativeFormSection(title = "动作参数") {
                    sortedBools.forEachIndexed { idx, key ->
                        val checked = boolParams[key] ?: false
                        NativeFormToggleRow(
                            label = key,
                            checked = checked,
                            onCheckedChange = { boolParams[key] = it },
                        )
                        if (idx < sortedBools.lastIndex || sortedTexts.isNotEmpty()) NativeFormDivider()
                    }
                    sortedTexts.forEachIndexed { idx, key ->
                        NativeFormInputRow(
                            label = key,
                            value = textParams[key] ?: "",
                            onValueChange = { textParams[key] = it },
                            placeholder = "输入参数值",
                        )
                        if (idx < sortedTexts.lastIndex) NativeFormDivider()
                    }
                }
            }

            NativeFormSection(title = "新增自定义参数") {
                NativeFormInputRow(label = "参数键", value = newParamKey, onValueChange = { newParamKey = it }, placeholder = "例如：key", monospace = true)
                NativeFormDivider()
                NativeFormInputRow(
                    label = "参数值",
                    value = newParamVal,
                    onValueChange = { newParamVal = it },
                    placeholder = "输入值后点右侧添加",
                    trailing = {
                        IconButton(
                            onClick = {
                                val k = newParamKey.trim()
                                if (k.isNotEmpty()) {
                                    textParams[k] = newParamVal.trim()
                                    newParamKey = ""
                                    newParamVal = ""
                                }
                            },
                        ) {
                            Icon(Icons.Rounded.Add, contentDescription = "添加参数", tint = colors.accent)
                        }
                    },
                )
            }

            Button(
                onClick = {
                    val rebuilt = buildMap<String, JsonElement> {
                        boolParams.forEach { (k, v) -> put(k, JsonPrimitive(v)) }
                        textParams.forEach { (k, v) ->
                            val elem: JsonElement = when {
                                k in numericKeys && v.toLongOrNull() != null -> JsonPrimitive(v.toLong())
                                k in numericKeys && v.toDoubleOrNull() != null -> JsonPrimitive(v.toDouble())
                                v.startsWith("{") || v.startsWith("[") -> runCatching { workflowJson.parseToJsonElement(v) }.getOrElse { JsonPrimitive(v) }
                                else -> JsonPrimitive(v)
                            }
                            put(k, elem)
                        }
                    }
                    onApply(
                        node.copy(
                            name = name.trim().ifBlank { node.name },
                            description = description.trim(),
                            timeout = timeoutText.toIntOrNull(),
                            paramCount = rebuilt.size,
                            dataJson = JsonObject(rebuilt).toString(),
                        ),
                    )
                },
                colors = ButtonDefaults.buttonColors(
                    containerColor = colors.accent,
                    contentColor = colors.primaryButtonFg,
                ),
                modifier = Modifier.fillMaxWidth().height(46.dp),
            ) {
                Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.primaryButtonFg, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("应用参数（记得点右上角保存）", color = colors.primaryButtonFg, fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WorkflowNodeLinkSheet(
    sourceNode: WorkflowActionDto,
    allNodes: List<WorkflowActionDto>,
    edges: List<WorkflowFlowEdgeDto>,
    onDismiss: () -> Unit,
    onToggleEdge: (targetId: String, enabled: Boolean) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val targets = allNodes.filter { it.id != sourceNode.id }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("连线管理", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    Text("从「${sourceNode.name}」指向下游节点", color = colors.textSecondary, fontSize = 12.sp)
                }
                TextButton(onClick = onDismiss) { Text("完成") }
            }
            if (targets.isEmpty()) {
                Text("画布中暂无其他节点可建立连线，请先添加更多动作节点。", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(vertical = 16.dp))
            } else {
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth().height(320.dp),
                ) {
                    items(targets, key = { it.id }) { target ->
                        val connected = edges.any { it.source == sourceNode.id && it.target == target.id }
                        CinematicPanel(padding = 14.dp) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(target.name, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                    Text(target.type, color = colors.textSecondary, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                                }
                                Switch(
                                    checked = connected,
                                    onCheckedChange = { onToggleEdge(target.id, it) },
                                    colors = SwitchDefaults.colors(checkedThumbColor = colors.primaryButtonFg, checkedTrackColor = colors.accent),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * Android Material 3 站点管理与双向流量图示（统一升级为 `ExpressiveTintedScaffold`）：
 * 全量加载 `/api/v1/site/icon/{id}` 真实站点 Favicon 并以 `logo_site` 兜底，支持聚合实时流量条、连通性测试、CRUD 与 最近 90 条历史统计。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun SitesScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val owner by repository.globalSearchSession.collectAsState()
    val session by repository.session.collectAsState()
    val enabled by repository.resourceSearchEnabled.collectAsState()
    if (!enabled || session != repository.session.value || !repository.canManageSites(owner)) {
        LaunchedEffect(owner) { onBack() }
        return
    }
    key(owner) { SiteManagement(repository, owner, onBack) }
}

/** 每次登录独立持有站点、编辑草稿和删除确认，换实例时撤销旧页面任务。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
private fun SiteManagement(repository: MoviePilotRepository, owner: Any, onBack: () -> Unit) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val listState = rememberLazyListState()

    var listVersion by remember { mutableStateOf(0) }
    var listFailed by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    var testing by remember { mutableStateOf<Int?>(null) }
    var showPolicy by remember { mutableStateOf(false) }
    var sites by remember { mutableStateOf<List<SiteItemDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var isRefreshing by remember { mutableStateOf(false) }
    var selectedSiteForData by remember { mutableStateOf<SiteItemDto?>(null) }
    var editingSite by remember { mutableStateOf<SiteItemDto?>(null) }
    var deleting by remember { mutableStateOf(false) }
    var confirmDeleteSite by remember { mutableStateOf<SiteItemDto?>(null) }
    val loadedIcons = remember { mutableStateMapOf<Int, String>() }

    val visibleSites = remember(sites, query) {
        val term = query.trim()
        sites.filter { it.name.contains(term, true) || it.domain.contains(term, true) || it.url.contains(term, true) }
    }

    /** 只有最新请求才能更新站点列表和图标，失败保留之前的目录。 */
    suspend fun loadSites() {
        if (!repository.canManageSites(owner)) return
        val version = ++listVersion
        val result = repository.fetchManagedSites(owner)
        if (!repository.canManageSites(owner) || version != listVersion) return
        isLoading = false
        isRefreshing = false
        listFailed = result.isFailure
        val fetched = result.getOrNull() ?: return
        sites = fetched
        val iconSemaphore = kotlinx.coroutines.sync.Semaphore(4)
        fetched.forEach { s ->
            repository.resolveImageUrl(s.iconUrl)?.let { loadedIcons[s.id] = it }
            if (!loadedIcons.containsKey(s.id)) {
                scope.launch {
                    iconSemaphore.acquire()
                    try {
                        repository.fetchSiteIcon(s.id, owner)?.let { raw ->
                            if (version == listVersion && repository.canManageSites(owner)) {
                                loadedIcons[s.id] = repository.resolveImageUrl(raw) ?: raw
                            }
                        }
                    } finally {
                        iconSemaphore.release()
                    }
                }
            }
        }
    }

    /** 卡片和菜单共享检测状态，避免重复请求。 */
    fun testSite(id: Int) {
        if (testing != null) return
        testing = id
        scope.launch {
            val (_, message) = repository.testSiteConnection(id, owner)
            testing = null
            if (repository.canManageSites(owner)) snackbar?.showSnackbar(message)
        }
    }

    if (showPolicy && repository.canConfigureSites(owner)) {
        SitePolicySheet(repository, owner, onDismiss = { showPolicy = false }, onReset = {
            showPolicy = false
            sites = emptyList()
            loadedIcons.clear()
            scope.launch { loadSites(); snackbar?.showSnackbar("站点已重置，同步任务已启动") }
        })
    }
    LaunchedEffect(Unit) { loadSites() }

    Box(modifier = Modifier.fillMaxSize()) {
        ExpressiveTintedScaffold(
            title = if (isLoading && sites.isEmpty()) "站点管理" else "站点管理 (${sites.size})",
            actions = {
                if (repository.canConfigureSites(owner)) {
                    ExpressiveHeaderActionButton(icon = Icons.Rounded.Settings, contentDescription = "站点设置",
                        onClick = { showPolicy = true })
                }
            },
            onBack = onBack,
        ) {
            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = {
                    isRefreshing = true
                    scope.launch { loadSites() }
                },
                modifier = Modifier.fillMaxSize(),
            ) {
                if (isLoading && sites.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.SiteCard,
                        count = 5,
                        columns = AdaptiveDeviceLayout.cardGridColumns(),
                        contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = 96.dp + bottomOverlayInset),
                    )
                } else {
                    val isTabletSites = LocalConfiguration.current.screenWidthDp >= 600
                    val siteGridState = rememberLazyGridState()
                    LazyVerticalGrid(
                        state = siteGridState,
                        columns = GridCells.Fixed(if (isTabletSites) 2 else 1),
                        contentPadding = PaddingValues(start = margin, end = margin, top = 14.dp, bottom = 96.dp + bottomOverlayInset),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        if (sites.isNotEmpty()) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                NativeFormSearchBar(value = query, onValueChange = { query = it }, placeholder = "搜索站点名称或域名")
                            }
                        }
                        if (listFailed) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                TextButton(onClick = { scope.launch { loadSites() } }) { Text("读取站点列表失败，点击重试") }
                            }
                        }
                        if (sites.isEmpty() && !listFailed) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                CinematicPanel(padding = 28.dp, showsShadow = false) {
                                    Column(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        Icon(Icons.Rounded.WifiTethering, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(38.dp))
                                        Text("暂未配置站点", color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                                        Text("点击右下角「新增站点」即可添加 PT/BT 站点配置并追踪上传下载流量。", color = colors.textSecondary, fontSize = 13.sp, textAlign = TextAlign.Center)
                                    }
                                }
                            }
                        }
                        if (sites.isNotEmpty() && visibleSites.isEmpty()) {
                            item(span = { GridItemSpan(maxLineSpan) }) { Text("未找到匹配的站点", color = colors.textSecondary) }
                        }
                        gridItems(visibleSites, key = { it.id }) { site ->
                        val iconData = loadedIcons[site.id] ?: repository.resolveImageUrl(site.iconUrl)
                        val totalTraffic = (site.uploadBytes + site.downloadBytes).coerceAtLeast(1.0)
                        val hasTraffic = site.uploadBytes > 0.0 || site.downloadBytes > 0.0
                        val upFraction = if (hasTraffic) (site.uploadBytes / totalTraffic).toFloat().coerceIn(0.02f, 0.98f) else 0.5f
                        var rowMenuOpen by remember { mutableStateOf(false) }

                        val siteHaptic = LocalHapticFeedback.current
                        CinematicPanel(
                            padding = 16.dp,
                            modifier = Modifier.clickable { selectedSiteForData = site },
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                    NativeNetworkEntityLogo(
                                        imageUrl = iconData,
                                        kind = "site",
                                        value = site.name,
                                        size = 44.dp,
                                        cornerRadius = 12.dp,
                                    )
                                    Spacer(Modifier.width(12.dp))
                                    Column(modifier = Modifier.weight(1f)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Text(site.name, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            NativeAdaptiveBadge(if (site.isActive) "已启用" else "已停用", tint = if (site.isActive) colors.success else colors.warning)
                                        }
                                        Text("${site.domain}  优先级 ${site.pri}", color = colors.textMuted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    NativeAdaptivePill(if (testing == site.id) "检测中" else "测试", selected = false,
                                        icon = Icons.Rounded.WifiTethering, enabled = testing == null, onClick = { testSite(site.id) })
                                    Box {
                                        IconButton(onClick = { rowMenuOpen = true }) {
                                            Icon(Icons.Rounded.MoreVert, contentDescription = "更多操作", tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                        }
                                        DropdownMenu(expanded = rowMenuOpen, onDismissRequest = { rowMenuOpen = false }) {
                                            DropdownMenuItem(
                                                text = { Text("编辑站点配置") },
                                                leadingIcon = { Icon(Icons.Rounded.Edit, contentDescription = null) },
                                                onClick = {
                                                    rowMenuOpen = false
                                                    editingSite = site
                                                },
                                            )
                                            DropdownMenuItem(
                                                text = { Text("删除站点", color = colors.danger) },
                                                leadingIcon = { Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger) },
                                                onClick = {
                                                    rowMenuOpen = false
                                                    confirmDeleteSite = site
                                                },
                                            )
                                        }
                                    }
                                }

                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                        Text("↑ ${formatTraffic(site.uploadBytes)}", color = colors.success, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                        Text("↓ ${formatTraffic(site.downloadBytes)}", color = colors.pink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    val rightStat = buildList {
                                        if (site.ratio > 0) add("分享率 ${String.format("%.2f", site.ratio)}")
                                        if (site.seedingCount > 0) add("做种 ${site.seedingCount}")
                                    }.joinToString("  ")
                                    if (rightStat.isNotBlank()) {
                                        Text(rightStat, color = colors.textSecondary, fontSize = 12.sp)
                                    }
                                }

                                if (hasTraffic) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth().height(5.dp),
                                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                                    ) {
                                        if (site.uploadBytes > 0) {
                                            Box(
                                                modifier = Modifier
                                                    .weight(upFraction)
                                                    .height(5.dp)
                                                    .clip(CircleShape)
                                                    .background(Brush.horizontalGradient(listOf(colors.success, colors.brand))),
                                            )
                                        }
                                        if (site.downloadBytes > 0) {
                                            Box(
                                                modifier = Modifier
                                                    .weight((1f - upFraction).coerceAtLeast(0.02f))
                                                    .height(5.dp)
                                                    .clip(CircleShape)
                                                    .background(colors.pink),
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
        }

        NativeGlassFab(
            icon = Icons.Rounded.Add,
            label = "新增站点",
            onClick = {
                editingSite = SiteItemDto()
            },
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .navigationBarsPadding()
                .padding(end = margin, bottom = 20.dp + bottomOverlayInset),
        )
    }

    selectedSiteForData?.let { site ->
        SiteDataDetailSheet(
            site = site,
            iconData = loadedIcons[site.id] ?: repository.resolveImageUrl(site.iconUrl),
            repository = repository,
            owner = owner,
            onRefreshed = { scope.launch { loadSites() } },
            onEdit = {
                selectedSiteForData = null
                editingSite = site
            },
            onDismiss = { selectedSiteForData = null },
        )
    }

    editingSite?.let { current ->
        SiteEditorSheet(repository, owner, current, deleting,
            onDismiss = { editingSite = null },
            onDelete = { confirmDeleteSite = current },
            onSaved = { message ->
                editingSite = null
                scope.launch {
                    loadSites()
                    if (repository.canManageSites(owner)) snackbar?.showSnackbar(message)
                }
            })
    }

    confirmDeleteSite?.let { target ->
        AlertDialog(
            onDismissRequest = { if (!deleting) confirmDeleteSite = null },
            title = { Text("确认删除站点") },
            text = { Text("确定要删除站点「${target.name}」吗？") },
            confirmButton = {
                TextButton(enabled = !deleting, onClick = {
                    if (deleting) return@TextButton
                    deleting = true
                    scope.launch {
                        val ok = repository.deleteSite(target.id, owner)
                        deleting = false
                        confirmDeleteSite = null
                        if (!repository.canManageSites(owner)) return@launch
                        if (ok) {
                            editingSite = null
                            loadSites()
                        }
                        snackbar?.showSnackbar(if (ok) "已删除站点「${target.name}」" else "删除失败")
                    }
                }) { Text("删除", color = colors.danger) }
            },
            dismissButton = { TextButton(enabled = !deleting, onClick = { confirmDeleteSite = null }) { Text("取消") } },
        )
    }
}

/** 站点详情和下载器分开加载，辅助选项离线时仍能编辑已读取的完整详情。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun SiteEditorSheet(repository: MoviePilotRepository, owner: Any, site: SiteItemDto, deleting: Boolean,
    onDismiss: () -> Unit, onDelete: () -> Unit, onSaved: (String) -> Unit) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var attempt by remember(site) { mutableStateOf(0) }
    var editor by remember(site, attempt) { mutableStateOf<SiteEditor?>(null) }
    var failed by remember(site, attempt) { mutableStateOf(false) }
    var clients by remember(site) { mutableStateOf(emptyMap<String, String>()) }
    var unavailable by remember(site) { mutableStateOf(false) }
    var saving by remember(site) { mutableStateOf(false) }
    val creating = site.id == 0
    val enabled = !saving && !deleting
    LaunchedEffect(site, attempt) {
        editor = repository.openSiteEditor(owner, site.id).getOrNull()
        failed = editor == null
    }
    LaunchedEffect(site, attempt) {
        val response = repository.siteDownloaderOptions(owner)
        clients = response.getOrDefault(emptyMap())
        unavailable = response.isFailure
    }
    NativeGlassSheet(onDismissRequest = { if (enabled) onDismiss() }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(if (creating) "新增站点" else "编辑站点", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            val original = editor
            if (original == null) {
                if (failed) {
                    Text("无法读取完整站点配置", color = colors.danger)
                    TextButton(onClick = { attempt++ }) { Text("重试") }
                } else CircularProgressIndicator()
                return@Column
            }
            var draft by remember(original) { mutableStateOf(original.initial) }
            var failure by remember(original) { mutableStateOf("") }
            NativeFormSection(title = "基本信息") {
                if (!creating) {
                    NativeFormInputRow("站点名称", draft.name, { draft = draft.copy(name = it) }, enabled = enabled)
                    NativeFormDivider()
                }
                NativeFormInputRow("站点地址", draft.url, { draft = draft.copy(url = it) }, placeholder = "https://example.com", enabled = enabled)
                NativeFormDivider()
                NativeFormInputRow("优先级", draft.priority, { draft = draft.copy(priority = it) }, enabled = enabled)
                NativeFormDivider()
                NativeFormInputRow("超时（秒）", draft.timeout, { draft = draft.copy(timeout = it) }, enabled = enabled)
                NativeFormDivider()
                NativeFormInputRow("RSS 地址", draft.rss, { draft = draft.copy(rss = it) }, enabled = enabled, isPassword = true)
                NativeFormDivider()
                NativeFormInputRow("过滤规则", draft.filter, { draft = draft.copy(filter = it) }, enabled = enabled)
            }
            NativeFormSection(title = "下载器") {
                FlowRow(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    NativeAdaptivePill("默认", selected = draft.downloader.isEmpty(), enabled = enabled,
                        onClick = { draft = draft.copy(downloader = "") })
                    (clients.keys + original.initial.downloader).filter { it.isNotBlank() }.forEach { name ->
                        NativeAdaptivePill(name, selected = draft.downloader == name, enabled = enabled, leadingContent = {
                            NativeEntityLogo("downloader", clients[name] ?: name, size = 18.dp, cornerRadius = 5.dp)
                        }, onClick = { draft = draft.copy(downloader = name) })
                    }
                }
                if (unavailable) Text("下载器列表暂不可用", Modifier.padding(12.dp), color = colors.textSecondary)
            }
            NativeFormSection(title = "访问凭据") {
                NativeFormInputRow("Cookie", draft.cookie, { draft = draft.copy(cookie = it) }, enabled = enabled, isPassword = true)
                NativeFormDivider()
                NativeFormInputRow("User-Agent", draft.ua, { draft = draft.copy(ua = it) }, enabled = enabled)
                NativeFormDivider()
                NativeFormInputRow("API Key", draft.apiKey, { draft = draft.copy(apiKey = it) }, enabled = enabled, isPassword = true)
                NativeFormDivider()
                NativeFormInputRow("Token", draft.token, { draft = draft.copy(token = it) }, enabled = enabled, isPassword = true)
            }
            NativeFormSection(title = "访问限制") {
                NativeFormToggleRow("启用限流", draft.limited, { draft = draft.copy(limited = it) }, enabled = enabled)
                if (draft.limited) {
                    NativeFormDivider()
                    NativeFormInputRow("单位周期（秒）", draft.interval, { draft = draft.copy(interval = it) }, enabled = enabled)
                    NativeFormDivider()
                    NativeFormInputRow("周期内访问次数", draft.count, { draft = draft.copy(count = it) }, enabled = enabled)
                    NativeFormDivider()
                    NativeFormInputRow("访问间隔（秒）", draft.seconds, { draft = draft.copy(seconds = it) }, enabled = enabled)
                }
            }
            NativeFormSection(title = "站点选项") {
                NativeFormToggleRow("启用站点", draft.active, { draft = draft.copy(active = it) }, enabled = enabled)
                NativeFormDivider()
                NativeFormToggleRow("使用代理访问", draft.proxy, { draft = draft.copy(proxy = it) }, enabled = enabled)
                NativeFormDivider()
                if (!repository.liteEdition.collectAsState().value) NativeFormToggleRow("浏览器仿真渲染", draft.render, { draft = draft.copy(render = it) }, enabled = enabled)
            }
            val invalid = draft.validationError(creating)
            (invalid ?: failure).takeIf { it.isNotBlank() }?.let { Text(it, color = colors.danger) }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (!creating) TextButton(enabled = enabled, onClick = onDelete) { Text("删除", color = colors.danger) }
                Button(enabled = enabled && invalid == null, onClick = {
                    if (saving) return@Button
                    saving = true
                    failure = ""
                    scope.launch {
                        val (success, message) = repository.saveSite(original, draft)
                        saving = false
                        if (repository.canManageSites(owner)) {
                            if (success) onSaved(message) else failure = message
                        }
                    }
                }, modifier = Modifier.weight(1f).height(48.dp), shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg)) {
                    Text(if (saving) "保存中…" else "保存站点", fontWeight = FontWeight.Bold)
                }
            }
            Spacer(Modifier.height(18.dp))
        }
    }
}

/** 管理员站点设置，系统配置与单站凭据分别读取和提交。 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun SitePolicySheet(repository: MoviePilotRepository, owner: Any, onDismiss: () -> Unit, onReset: () -> Unit) {
    val scope = rememberCoroutineScope()
    val colors = LocalMoviePilotColors.current
    var attempt by remember { mutableStateOf(0) }
    var policy by remember { mutableStateOf<SitePolicy?>(null) }
    var draft by remember { mutableStateOf(emptyMap<String, String>()) }
    var busy by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf("") }
    LaunchedEffect(attempt) {
        notice = ""
        val loaded = repository.readSitePolicy(owner).getOrNull()
        if (loaded == null) notice = "读取站点设置失败" else {
            draft = loaded.initial
            policy = loaded
        }
    }
    /** 手动同步与重置仅使用服务端已保存配置。 */
    fun maintain(reset: Boolean) {
        if (busy || policy == null || policy?.initial != draft) return
        busy = true
        scope.launch {
            val ok = repository.runSiteMaintenance(owner, reset)
            busy = false
            if (ok && reset) onReset()
            else notice = if (ok) "同步任务已启动" else "操作未确认，请检查站点状态"
        }
    }
    NativeGlassSheet(onDismissRequest = { if (!busy) onDismiss() }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text("站点设置", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            val baseline = policy
            if (baseline == null) {
                if (notice.isEmpty()) CircularProgressIndicator() else {
                    Text(notice, color = colors.danger)
                    TextButton(onClick = { attempt++ }) { Text("重试") }
                }
                return@Column
            }
            val pages = draft.getValue("SEARCH_RESOURCE_PAGES")
            val valid = (pages.toIntOrNull() ?: 0) > 0 && pages.all { it in '0'..'9' }
            val dirty = draft != baseline.initial
            for (cloud in listOf(false, true)) {
                NativeFormSection(title = if (cloud) "CookieCloud" else "站点选项") {
                    val isLite by repository.liteEdition.collectAsState()
                    SiteFormOptions.fields.filter { (key, _, _) ->
                        (!isLite || key !in setOf("BROWSER_EMULATION", "FLARESOLVERR_URL")) &&
                        key.startsWith("COOKIECLOUD_") == cloud && SitePolicy.visible(key, draft)
                    }.forEachIndexed { index, (key, title, kind) ->
                        if (index > 0) NativeFormDivider()
                        val value = draft.getValue(key)
                        val update: (String) -> Unit = { draft = draft + (key to it); notice = "" }
                        val choices = SitePolicy.choices(kind)
                        key(key) {
                            when {
                                kind == "toggle" -> NativeFormToggleRow(title, value == "true", { update(it.toString()) }, enabled = !busy)
                                choices.isEmpty() -> NativeFormInputRow(title, value, update, enabled = !busy, isPassword = kind == "secret")
                                else -> Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text(title, color = colors.textPrimary)
                                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        val original = baseline.initial.getValue(key)
                                        val options = if (choices.any { it.first == original }) choices else choices + (original to original.ifBlank { "默认" })
                                        for ((option, label) in options) {
                                            NativeAdaptivePill(label, selected = value == option, enabled = !busy, onClick = { update(option) })
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if (!valid) Text("搜索资源页数应为正整数", color = colors.danger)
            if (notice.isNotEmpty()) Text(notice, color = colors.textSecondary)
            Button(enabled = !busy && valid && dirty, onClick = {
                if (busy) return@Button
                busy = true
                scope.launch {
                    val (ok, message) = repository.saveSitePolicy(baseline, draft)
                    busy = false
                    if (ok) onDismiss() else notice = message
                }
            }, modifier = Modifier.fillMaxWidth().height(48.dp), shape = CircleShape,
                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg)) {
                Text("保存站点设置", fontWeight = FontWeight.Bold)
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(enabled = !busy && !dirty, onClick = { maintain(false) }) { Text("立即同步 CookieCloud") }
                TextButton(enabled = !busy && !dirty, onClick = { confirm = true }) { Text("重置站点", color = colors.danger) }
            }
            if (busy) CircularProgressIndicator()
        }
    }
    if (confirm) {
        AlertDialog(onDismissRequest = { confirm = false }, title = { Text("重置所有站点？") },
            text = { Text("将清空站点数据及影视、音乐的订阅和搜索站点范围，随后重新同步 CookieCloud。此操作无法撤销。") },
            confirmButton = { TextButton(onClick = { confirm = false; maintain(true) }) { Text("确认重置", color = colors.danger) } },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text("取消") } })
    }
}

/** 当前站点的历史趋势及流量详情。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SiteDataDetailSheet(
    site: SiteItemDto,
    iconData: String?,
    repository: MoviePilotRepository,
    owner: Any,
    onRefreshed: () -> Unit,
    onEdit: () -> Unit = {},
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var history by remember(site.id) { mutableStateOf<List<SiteUserDataPointDto>>(emptyList()) }
    var refreshing by remember(site.id) { mutableStateOf(true) }

    var failure by remember(site.id) { mutableStateOf("") }

    /** 独立展示加载和实时刷新失败，历史不可用时保留上一份数据。 */
    suspend fun loadHistory(refresh: Boolean = false) {
        if (refresh && refreshing) return
        refreshing = true
        failure = ""
        val result = repository.fetchSiteUserDataHistory(site.id, owner, refresh)
        if (!repository.canManageSites(owner)) return
        result.onSuccess {
            history = it
            if (refresh) onRefreshed()
        }.onFailure { failure = if (refresh) "站点数据刷新失败" else "站点历史读取失败" }
        refreshing = false
    }

    LaunchedEffect(site.id) { loadHistory() }

    val latest = history.lastOrNull()
    val upBytes = latest?.uploadBytes ?: site.uploadBytes
    val dlBytes = latest?.downloadBytes ?: site.downloadBytes
    val ratio = latest?.ratio ?: site.ratio
    val seeding = latest?.seedingCount ?: site.seedingCount
    val seedingSize = latest?.seedingSizeBytes ?: site.seedingSizeBytes
    val bonus = latest?.bonus ?: site.bonus
    val level = latest?.userLevel?.ifBlank { null } ?: site.userLevel.ifBlank { "--" }
    val username = latest?.username?.ifBlank { null } ?: site.username.ifBlank { "--" }
    val joinAt = latest?.joinAt?.ifBlank { null } ?: site.joinAt.ifBlank { "--" }
    val updatedDay = latest?.updatedDay?.ifBlank { null } ?: site.updatedDay.ifBlank { "--" }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = { scope.launch { loadHistory(refresh = true) } },
            modifier = Modifier.fillMaxWidth(),
        ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                CinematicCircleButton(Icons.Rounded.Close, "关闭", onDismiss, size = 38.dp)
                Text(
                    "站点数据",
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f),
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.width(38.dp))
            }

            CinematicPanel(padding = 14.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        NativeNetworkEntityLogo(
                            imageUrl = iconData,
                            kind = "site",
                            value = site.name,
                            size = 46.dp,
                            cornerRadius = 12.dp,
                        )
                        Spacer(Modifier.width(12.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(site.name, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                            Text(site.url.ifBlank { "https://${site.domain}/" }, color = colors.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        NativeAdaptivePill(
                            title = if (refreshing) "刷新中…" else "刷新数据",
                            selected = false,
                            icon = Icons.Rounded.Refresh,
                            enabled = !refreshing,
                            onClick = { scope.launch { loadHistory(refresh = true) } },
                        )
                        NativeAdaptivePill(
                            title = "编辑",
                            selected = false,
                            icon = Icons.Rounded.Edit,
                            onClick = onEdit,
                        )
                    }
                }
            }

            if (failure.isNotEmpty()) Text(failure, color = colors.danger)
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SiteMetricBox("上传量", formatTraffic(upBytes), colors.success, Modifier.weight(1f))
                SiteMetricBox("下载量", formatTraffic(dlBytes), colors.warning, Modifier.weight(1f))
            }
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SiteMetricBox("分享率", String.format("%.2f", ratio), colors.info, Modifier.weight(1f))
                SiteMetricBox("做种数 / 体积", "$seeding · ${formatTraffic(seedingSize)}", colors.brand, Modifier.weight(1f))
            }
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SiteMetricBox("魔力 / 积分", String.format("%.1f", bonus), colors.warning, Modifier.weight(1f))
                SiteMetricBox("用户等级", level, colors.cyan, Modifier.weight(1f))
            }

            val points = history
            CinematicPanel(padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Icon(Icons.AutoMirrored.Rounded.ShowChart, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(18.dp))
                            Text("历史流量趋势", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                        }
                        if (refreshing && history.isEmpty()) {
                            ProvideSkeletonShimmer {
                                NativeSkeletonBlock(
                                    cornerRadius = 4.dp,
                                    role = SkeletonSurfaceRole.Bar,
                                    modifier = Modifier.size(width = 78.dp, height = 12.dp),
                                )
                            }
                        } else if (points.isNotEmpty()) {
                            Text("最近 ${points.size} 条 · GB", color = colors.textMuted, fontSize = 12.sp)
                        }
                    }

                    if (refreshing && history.isEmpty()) {
                        ProvideSkeletonShimmer {
                            Column(
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .skeletonRootSemantics(),
                            ) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(160.dp),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    verticalAlignment = Alignment.Bottom,
                                ) {
                                    Column(
                                        modifier = Modifier
                                            .width(34.dp)
                                            .height(160.dp),
                                        verticalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        repeat(5) {
                                            NativeSkeletonBlock(
                                                cornerRadius = 4.dp,
                                                role = SkeletonSurfaceRole.Bar,
                                                modifier = Modifier.size(width = 26.dp, height = 10.dp),
                                            )
                                        }
                                    }
                                    Row(
                                        modifier = Modifier
                                            .weight(1f)
                                            .height(160.dp),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        verticalAlignment = Alignment.Bottom,
                                    ) {
                                        listOf(0.42f, 0.54f, 0.48f, 0.68f, 0.62f, 0.78f, 0.86f, 0.94f).forEach { frac ->
                                            NativeSkeletonBlock(
                                                cornerRadius = 7.dp,
                                                role = SkeletonSurfaceRole.Bar,
                                                modifier = Modifier
                                                    .weight(1f)
                                                    .height((160 * frac).dp),
                                            )
                                        }
                                    }
                                }
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    NativeSkeletonBlock(
                                        cornerRadius = 4.dp,
                                        role = SkeletonSurfaceRole.Bar,
                                        modifier = Modifier.size(width = 112.dp, height = 12.dp),
                                    )
                                    NativeSkeletonBlock(
                                        cornerRadius = 4.dp,
                                        role = SkeletonSurfaceRole.Bar,
                                        modifier = Modifier.size(width = 84.dp, height = 11.dp),
                                    )
                                }
                            }
                        }
                    } else if (points.isEmpty()) {
                        if (failure.isEmpty()) {
                            Text("暂无站点历史统计数据", color = colors.textMuted, fontSize = 13.sp)
                        } else {
                            TextButton(onClick = { scope.launch { loadHistory() } }) { Text("重新读取") }
                        }
                    } else {
                        val gb = 1024.0 * 1024.0 * 1024.0
                        val upGb = points.map { (it.uploadBytes / gb).toFloat() }
                        val dlGb = points.map { (it.downloadBytes / gb).toFloat() }
                        val maxY = maxOf(upGb.max(), dlGb.max()).takeIf { it > 0f }?.times(1.18f) ?: 1f

                        Row(modifier = Modifier.fillMaxWidth().height(160.dp)) {
                            Column(
                                modifier = Modifier.width(42.dp).height(160.dp),
                                verticalArrangement = Arrangement.SpaceBetween,
                            ) {
                                listOf(maxY, maxY * 0.75f, maxY * 0.5f, maxY * 0.25f, 0f).forEach { v ->
                                    Text(if (maxY < 10f) String.format("%.2g", v) else v.roundToInt().toString(), color = colors.textMuted, fontSize = 10.sp)
                                }
                            }
                            Canvas(modifier = Modifier.weight(1f).height(160.dp)) {
                                val w = size.width
                                val h = size.height
                                val dash = PathEffect.dashPathEffect(floatArrayOf(8f, 8f), 0f)
                                for (i in 0..4) {
                                    val y = h * (i / 4f)
                                    drawLine(colors.divider, Offset(0f, y), Offset(w, y), strokeWidth = 1f, pathEffect = dash)
                                }

                                /** 单个采样点居中展示，多条数据按时间绘制折线。 */
                                fun drawSeries(values: List<Float>, strokeColor: Color) {
                                    if (values.size == 1) {
                                        drawCircle(strokeColor, 3.dp.toPx(), Offset(w / 2f, h * (1f - (values.first() / maxY).coerceIn(0f, 1f))))
                                        return
                                    }
                                    val line = Path()
                                    val area = Path()
                                    val count = values.size
                                    values.forEachIndexed { idx, v ->
                                        val x = w * idx / (count - 1f)
                                        val y = h - (v / maxY).coerceIn(0f, 1f) * h
                                        if (idx == 0) {
                                            line.moveTo(x, y)
                                            area.moveTo(x, h)
                                            area.lineTo(x, y)
                                        } else {
                                            line.lineTo(x, y)
                                            area.lineTo(x, y)
                                        }
                                        if (idx == values.lastIndex) {
                                            area.lineTo(x, h)
                                            area.close()
                                        }
                                    }
                                    drawPath(
                                        area,
                                        brush = Brush.verticalGradient(listOf(strokeColor.copy(alpha = 0.34f), Color.Transparent)),
                                    )
                                    drawPath(line, color = strokeColor, style = Stroke(width = 2.6.dp.toPx(), cap = StrokeCap.Round))
                                }

                                drawSeries(upGb, colors.success)
                                drawSeries(dlGb, colors.warning)
                            }
                        }

                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                    Box(Modifier.size(8.dp).clip(CircleShape).background(colors.success))
                                    Text("上传量", color = colors.textSecondary, fontSize = 12.sp)
                                }
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                    Box(Modifier.size(8.dp).clip(CircleShape).background(colors.warning))
                                    Text("下载量", color = colors.textSecondary, fontSize = 12.sp)
                                }
                            }
                            Text(
                                text = listOfNotNull(points.firstOrNull()?.updatedDay?.takeLast(5), points.lastOrNull()?.updatedDay?.takeLast(5)).distinct().joinToString(" ~ "),
                                color = colors.textMuted,
                                fontSize = 11.sp,
                            )
                        }
                    }
                }
            }

            CinematicPanel(padding = 0.dp, showsShadow = false) {
                Column {
                    SiteMetaRow("站点账号", username)
                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                    SiteMetaRow("加入时间", joinAt)
                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                    SiteMetaRow("统计日期", updatedDay)
                }
            }
            Spacer(Modifier.height(22.dp))
        }
        }
    }
}

/** 在站点详情页显示一项流量或做种指标。 */
@Composable
private fun SiteMetricBox(label: String, value: String, valueColor: Color, modifier: Modifier = Modifier) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(padding = 14.dp, cornerRadius = 18.dp, modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(label, color = colors.textSecondary, fontSize = 12.sp)
            Text(value, color = valueColor, fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** 站点账号与统计日期共用的详情行。 */
@Composable
private fun SiteMetaRow(label: String, value: String) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(label, color = colors.textSecondary, fontSize = 14.sp)
        Text(value, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
    }
}

/** 自动展开重叠的工作流节点坐标（以逻辑 dp 计量），确保连线和卡片清晰可读。 */
private fun resolveNonOverlappingNodes(actions: List<WorkflowActionDto>): List<WorkflowActionDto> {
    if (actions.size <= 1) return actions
    val hasOverlap = actions.indices.any { i ->
        (i + 1 until actions.size).any { j ->
            abs(actions[i].x - actions[j].x) < 205f && abs(actions[i].y - actions[j].y) < 110f
        }
    }
    if (!hasOverlap) return actions
    return actions.mapIndexed { idx, node ->
        val col = idx % 2
        val row = idx / 2
        node.copy(
            x = 12f + col * 218f,
            y = 20f + row * 138f + col * 26f,
        )
    }
}

private fun formatTraffic(bytes: Double): String {
    val tb = bytes / (1024.0 * 1024.0 * 1024.0 * 1024.0)
    if (tb >= 1.0) return String.format("%.2f TB", tb)
    val gb = bytes / (1024.0 * 1024.0 * 1024.0)
    if (gb >= 1.0) return String.format("%.2f GB", gb)
    val mb = bytes / (1024.0 * 1024.0)
    if (mb >= 1.0) return String.format("%.1f MB", mb)
    return String.format("%.0f KB", bytes / 1024.0)
}
