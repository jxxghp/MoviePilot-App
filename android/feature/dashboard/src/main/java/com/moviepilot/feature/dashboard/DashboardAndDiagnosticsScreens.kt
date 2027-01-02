package com.moviepilot.feature.dashboard

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed as gridItemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Book
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Hub
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Book
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.DownloadForOffline
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material.icons.rounded.TravelExplore
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material.icons.rounded.WorkspacePremium
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormMultilineRow
import com.moviepilot.designsystem.NativeFormSearchBar
import com.moviepilot.designsystem.NativeFormSection
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicGlassSurface
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeDashboardSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeNetworkEntityLogo
import com.moviepilot.designsystem.NativeSectionHeader
import com.moviepilot.designsystem.NativeSettingsDivider
import com.moviepilot.designsystem.NativeSettingsItemRow
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.medal3d.CommunityProfile
import com.moviepilot.medal3d.NativeCommunityMedalsWidget
import com.moviepilot.pluginhost.NativePluginDataPageView
import com.moviepilot.pluginhost.VuePluginSessionPayload
import com.moviepilot.pluginhost.parseNativePluginDocument
import com.moviepilot.rustbridge.DashboardResourceSessionSnapshot
import com.moviepilot.rustbridge.DashboardSessionSnapshot
import com.moviepilot.rustbridge.DashboardStatsDto
import com.moviepilot.rustbridge.EpisodeFormatRuleDto
import com.moviepilot.rustbridge.FilterRuleGroupDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.NetTestResultDto
import com.moviepilot.rustbridge.NetTestTargetDto
import com.moviepilot.rustbridge.PluginDashboardMetaDto
import com.moviepilot.rustbridge.RecognizeResultDto
import com.moviepilot.rustbridge.RuleTestResultDto
import com.moviepilot.rustbridge.ScheduledServiceDto
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SystemMessageDto
import com.moviepilot.rustbridge.SystemModuleStatusDto
import com.moviepilot.rustbridge.UserIdentity
import com.moviepilot.rustcore.PermissionsFfi
import com.moviepilot.rustbridge.allowsManagement
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.WeakHashMap

/** cachedDashboard 本身没有账号/代次字段；仅复用此屏幕确认过归属的快照。 */
private data class DashboardCacheOwner(
    val session: DashboardResourceSessionSnapshot,
    val scopeKey: String,
    val snapshot: DashboardSessionSnapshot,
)

private val dashboardCacheOwners = WeakHashMap<MoviePilotRepository, DashboardCacheOwner>()

private fun scopedDashboardCache(
    repository: MoviePilotRepository,
    session: DashboardResourceSessionSnapshot?,
    scopeKey: String,
): DashboardSessionSnapshot? {
    if (session == null || !repository.isDashboardResourceSessionCurrent(session)) return null
    return synchronized(dashboardCacheOwners) {
        dashboardCacheOwners[repository]?.takeIf {
            it.session == session && it.scopeKey == scopeKey && it.snapshot === repository.cachedDashboard
        }?.snapshot
    }
}

private fun cacheDashboardForScope(
    repository: MoviePilotRepository,
    session: DashboardResourceSessionSnapshot,
    scopeKey: String,
    snapshot: DashboardSessionSnapshot,
) {
    synchronized(dashboardCacheOwners) {
        val auth = repository.session.value as? SessionState.Authenticated ?: return
        if (repository.dashboardResourceSession.value != session || !repository.isDashboardResourceSessionCurrent(session) ||
            dashboardModulesScopeKey(auth.serverUrl, auth.identity.id, auth.identity.name) != scopeKey
        ) return
        repository.cachedDashboard = snapshot
        dashboardCacheOwners[repository] = DashboardCacheOwner(session, scopeKey, snapshot)
    }
}

/** null 表示失败/不完整，空列表才表示已确认成功且没有卡片；不丢弃坏条目后冒充全量。 */
private fun parseCompletePluginDashboardMetadata(raw: String): List<PluginDashboardMetaDto>? {
    val root = runCatching { Json.parseToJsonElement(raw) }.getOrNull() ?: return null
    val obj = root as? JsonObject
    if (obj != null && "success" in obj && (obj["success"] as? JsonPrimitive)?.booleanOrNull != true) return null
    val entries = when (root) {
        is JsonArray -> root
        is JsonObject -> when (val data = root["data"]) {
            is JsonArray -> data
            is JsonObject -> data["list"] as? JsonArray ?: data["items"] as? JsonArray
            else -> root["list"] as? JsonArray ?: root["items"] as? JsonArray
        }
        else -> null
    } ?: return null
    return entries.map { entry ->
        val meta = entry as? JsonObject ?: return null
        val id = (meta["id"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            ?.takeIf { it.isNotBlank() } ?: return null
        fun optionalString(key: String): String? = when (val value = meta[key]) {
            null, JsonNull -> ""
            is JsonPrimitive -> value.takeIf { it.isString }?.content
            else -> null
        }
        PluginDashboardMetaDto(
            id = id,
            key = optionalString("key") ?: return null,
            name = optionalString("name") ?: return null,
        )
    }.distinctBy(::pluginDashboardModuleId)
}

/** HTTP 成功也可能返回业务错误或登录页；失败文档不得替换监控器的最后成功正文。 */
private fun successfulPluginDashboardBody(body: String): Boolean {
    val root = runCatching { Json.parseToJsonElement(body) }.getOrNull() ?: return false
    if (root is JsonObject && "success" in root && (root["success"] as? JsonPrimitive)?.booleanOrNull != true) return false
    return parseNativePluginDocument(body).error == null
}

/** 「我的」个人中心与独立「系统监控与诊断」页共享同一数据源与采样管线。 */
enum class DashboardPresentationMode {
    /** 一级主标签「我的」：精简高信噪比个人与媒体流转枢纽。 */
    MineHub,
    /** 二级独立页「系统监控与诊断」：6 项排障工具 + 完整可编排主机监控仪表盘。 */
    SystemMonitor,
}

/** 「媒体流转」极简 Bento 状态入口卡片数据（大图标 + 粗标题 + 状态圆点与单行状态）。 */
private data class MinePipelineCardEntry(
    val id: String,
    val title: String,
    val statusText: String,
    val statusDotColor: Color,
    val icon: ImageVector,
    val iconTint: Color,
    val onClick: () -> Unit,
)

private data class MineOperationRowEntry(
    val id: String,
    val title: String,
    val subtitle: String,
    val icon: ImageVector,
    val onClick: () -> Unit,
    val highlightBadge: Boolean = false,
)

private data class SystemDiagToolTile(
    val title: String,
    val icon: ImageVector,
    val onClick: () -> Unit,
)

/**
 * 「我的」个人与媒体流转枢纽 / 独立「系统监控与诊断」页面：
 * - `MineHub` 模式：紧凑身份铭牌（勋章收进可点徽章）、片库摘要条、零缺口自适应「媒体流转」实时态卡片、
 *   「运营与扩展」分组列表、管理员「系统与排障」实时入口，以及低权限「常用偏好」补位，确保任意权限组合与手机/平板形态下均无留白与不均；
 * - `SystemMonitor` 模式：6 项排障工具（3×2 手机 / 6×1 平板）与完整可编排主机监控仪表盘。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DashboardScreen(
    repository: MoviePilotRepository,
    onOpenMessages: () -> Unit,
    onOpenDiagnosticTab: (String) -> Unit,
    onOpenMedalShowcase: (CommunityProfile, String) -> Unit,
    permissions: PermissionsFfi? = null,
    isVisible: Boolean = true,
    onBackToDiscover: (() -> Unit)? = null,
    presentationMode: DashboardPresentationMode = DashboardPresentationMode.MineHub,
    onBack: (() -> Unit)? = null,
    onOpenSettings: () -> Unit = {},
    onOpenLibraryTab: () -> Unit = {},
    onOpenResources: () -> Unit = {},
    onOpenDownloads: () -> Unit = {},
    onOpenHistory: () -> Unit = {},
    onOpenFiles: () -> Unit = {},
    onOpenSites: () -> Unit = {},
    onOpenPlugins: () -> Unit = {},
    onOpenWorkflows: () -> Unit = {},
    onOpenMembersAndAuth: () -> Unit = {},
    onOpenSystemMonitor: () -> Unit = {},
    onOpenPlaybackSettings: () -> Unit = {},
    onOpenAppearance: () -> Unit = {},
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    val context = LocalContext.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val effectiveWidth = AdaptiveDeviceLayout.effectiveContentWidthDp()
    val wideStatsRow = effectiveWidth >= 640
    val cardCols = AdaptiveDeviceLayout.cardGridColumns()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val medalJson = remember { Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true } }
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()
    val session by repository.session.collectAsState()
    val siteOwner by repository.globalSearchSession.collectAsState()
    val resourceSession by repository.dashboardResourceSession.collectAsState()
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    val auth = session as? SessionState.Authenticated
    val isAdmin = permissions?.admin == true
    val canLibrary = permissions?.library == true
    val canManage = permissions?.manage == true
    val canDownload = permissions?.allowsManagement("downloading") == true
    val canHistory = permissions?.allowsManagement("history") == true
    val canFiles = permissions?.allowsManagement("files") == true
    val canWorkflows = permissions?.allowsManagement("workflows") == true
    val canSearchResources = permissions?.search == true && permissions.features["search.resource"] != false && resourceSearchEnabled
    val canShowSites = resourceSearchEnabled && (isAdmin || repository.canManageSites(siteOwner))

    val initialSettingsSummary = remember { repository.cachedSettingsSummary }
    var activeSitesCount by remember { mutableIntStateOf(initialSettingsSummary?.activeSitesCount ?: 0) }
    var usersCount by remember { mutableIntStateOf(initialSettingsSummary?.usersCount ?: 0) }
    var pendingAuthCount by remember { mutableIntStateOf(initialSettingsSummary?.pendingAuthorizedCount ?: 0) }

    LaunchedEffect(presentationMode, isAdmin, canShowSites, resourceSearchEnabled) {
        if (presentationMode != DashboardPresentationMode.MineHub) return@LaunchedEffect
        if (!isAdmin && !canShowSites) return@LaunchedEffect
        coroutineScope {
            val sitesDef = if (canShowSites) async { runCatching { repository.fetchSites(includeUserData = false).count { it.isActive } }.getOrNull() } else null
            val usersDef = if (isAdmin) async { runCatching { repository.fetchUsers().size }.getOrNull() } else null
            val authDef = if (isAdmin) async { runCatching { repository.fetchChannelAuthorizationSnapshot().getOrNull()?.members?.count { it.status == "pending" } }.getOrNull() } else null
            sitesDef?.await()?.let { activeSitesCount = it }
            usersDef?.await()?.let { usersCount = it }
            authDef?.await()?.let { pendingAuthCount = it }
        }
    }

    /** 编辑器与展示区共享同一权限过滤，保留不可见卡片的历史排序。 */
    fun allowedModule(item: DashboardModuleToggle): Boolean = when (item.id) {
        "media_stats" -> permissions?.library == true
        "trend" -> permissions?.allowsManagement("history") == true
        "downloader" -> canDownload
        else -> isAdmin
    }
    val dashboardScopeKey = auth?.let {
        dashboardModulesScopeKey(it.serverUrl, it.identity.id, it.identity.name)
    } ?: "signed-out"
    val initialCache = remember(repository, resourceSession, dashboardScopeKey) {
        scopedDashboardCache(repository, resourceSession, dashboardScopeKey)
    }

    var savedModules by remember(repository, resourceSession, dashboardScopeKey) {
        mutableStateOf(loadPersistedDashboardModules(context, dashboardScopeKey))
    }
    var pluginMetas by remember(repository, resourceSession, dashboardScopeKey) {
        mutableStateOf(initialCache?.pluginMetas.orEmpty().distinctBy(::pluginDashboardModuleId))
    }
    var stats by remember(repository, resourceSession, dashboardScopeKey) { mutableStateOf(initialCache?.stats ?: DashboardStatsDto()) }
    var communityProfile by remember(repository, resourceSession, dashboardScopeKey) {
        mutableStateOf(
            initialCache?.communityProfileJson?.let { raw ->
                runCatching { medalJson.decodeFromString<CommunityProfile>(raw) }.getOrNull()
            },
        )
    }
    var bgServices by remember(repository, resourceSession, dashboardScopeKey) { mutableStateOf(initialCache?.schedules ?: emptyList()) }
    val initialPluginCards = remember(repository, resourceSession, dashboardScopeKey) {
        initialCache?.pluginMetas.orEmpty().mapNotNull { meta ->
            lookupCachedPluginWidget(initialCache?.pluginWidgets, meta)
                ?.takeIf(::successfulPluginDashboardBody)
                ?.let { pluginDashboardModuleId(meta) to PluginDashboardCardState(body = it, stale = true) }
        }.toMap()
    }
    var showModulesSheet by remember(repository, resourceSession, dashboardScopeKey) { mutableStateOf(false) }
    var isInitialLoading by remember(repository, resourceSession, dashboardScopeKey) { mutableStateOf(initialCache == null) }
    var isRefreshing by remember(repository, resourceSession, dashboardScopeKey) { mutableStateOf(false) }
    var dashboardRefreshRevision by remember(repository, resourceSession, dashboardScopeKey) { mutableIntStateOf(0) }
    var lastLoadedRevision by remember(repository, resourceSession, dashboardScopeKey) {
        mutableIntStateOf(if (initialCache != null) 0 else -1)
    }
    var loadedDownloaderStats by remember(repository, resourceSession, dashboardScopeKey) {
        mutableStateOf(initialCache?.includesDownloaderStats == true)
    }
    val modules = remember(repository, resourceSession, dashboardScopeKey) {
        mutableStateListOf<DashboardModuleToggle>().apply {
            addAll(mergeDashboardModules(savedModules, pluginMetas))
        }
    }

    // 保活的主 Tab 不一定实际可见；资源采样必须同时受页面、前台生命周期和模块开关门控。
    val lifecycleOwner = LocalLifecycleOwner.current
    val resourceMonitor = remember(repository, scope) {
        DashboardResourceMonitor<DashboardResourceSessionSnapshot>(
            scope = scope,
            fetch = { expected, cpu, memory, downloader ->
                repository.fetchDashboardResourceUsage(
                    expectedSession = expected,
                    includeCpu = cpu,
                    includeMemory = memory,
                    includeDownloader = downloader,
                )
            },
            isSessionCurrent = repository::isDashboardResourceSessionCurrent,
            nowMs = System::currentTimeMillis,
            initialDelayMs = 3_000L,
        )
    }
    val resourceState by resourceMonitor.readings.collectAsState()
    val includeCpu = isAdmin && (presentationMode == DashboardPresentationMode.MineHub || modules.any { it.id == "cpu" && it.enabled })
    val includeMemory = isAdmin && (presentationMode == DashboardPresentationMode.MineHub || modules.any { it.id == "memory" && it.enabled })
    val includeDownloader = canDownload && resourceSearchEnabled && (
        presentationMode == DashboardPresentationMode.MineHub ||
            modules.any { it.id == DOWNLOADER_DASHBOARD_MODULE_ID && it.enabled }
        )
    var resourceForeground by remember(lifecycleOwner) {
        mutableStateOf(lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))
    }
    DisposableEffect(resourceMonitor) {
        onDispose { resourceMonitor.close() }
    }
    DisposableEffect(
        resourceMonitor,
        lifecycleOwner,
        resourceSession,
        isVisible,
        includeCpu,
        includeMemory,
        includeDownloader,
        dashboardRefreshRevision,
    ) {
        fun updateResourceTarget() {
            resourceForeground = lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
            resourceMonitor.update(
                session = resourceSession,
                visible = isVisible,
                foreground = resourceForeground,
                includeCpu = includeCpu,
                includeMemory = includeMemory,
                refreshRevision = dashboardRefreshRevision,
                includeDownloader = includeDownloader,
            )
        }
        val observer = LifecycleEventObserver { _, _ -> updateResourceTarget() }
        lifecycleOwner.lifecycle.addObserver(observer)
        updateResourceTarget()
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            resourceMonitor.update(
                session = resourceSession,
                visible = false,
                foreground = false,
                includeCpu = includeCpu,
                includeMemory = includeMemory,
                refreshRevision = dashboardRefreshRevision,
                includeDownloader = includeDownloader,
            )
        }
    }
    val resourcesActive = isVisible && resourceForeground && resourceSession != null

    fun isCurrentSessionScope(expected: DashboardResourceSessionSnapshot? = resourceSession): Boolean {
        if (expected == null || repository.dashboardResourceSession.value != expected ||
            !repository.isDashboardResourceSessionCurrent(expected)
        ) return false
        val currentAuth = repository.session.value as? SessionState.Authenticated ?: return false
        return dashboardModulesScopeKey(
            currentAuth.serverUrl,
            currentAuth.identity.id,
            currentAuth.identity.name,
        ) == dashboardScopeKey
    }

    val pluginTargetSession = resourceSession?.takeIf { isCurrentSessionScope(it) }
    val currentPluginMetas by rememberUpdatedState(pluginMetas.associateBy(::pluginDashboardModuleId))
    // 失败仅影响当前刷新周期的单个分区，不能将临时失败持久化为用户关闭。
    val unavailable = remember(repository, resourceSession, dashboardScopeKey, dashboardRefreshRevision) {
        mutableStateOf(emptySet<String>())
    }
    val enablePluginWidgets = presentationMode == DashboardPresentationMode.MineHub && isAdmin
    val enabledPluginCardIds = if (!enablePluginWidgets) {
        emptySet()
    } else {
        modules.filter {
            it.enabled && it.pluginMeta != null && it.id !in unavailable.value
        }.map { it.id }.toSet()
    }
    val currentPluginRequest by rememberUpdatedState(pluginTargetSession to dashboardRefreshRevision)
    val currentDashboardVisible by rememberUpdatedState(isVisible)
    val currentDashboardLifecycle by rememberUpdatedState(lifecycleOwner)
    var successfulPluginMetadata by remember(repository, resourceSession, dashboardScopeKey) {
        mutableStateOf<Pair<Int, Set<String>>?>(null)
    }
    val pluginMonitor = remember(repository, scope) {
        PluginDashboardMonitor<DashboardResourceSessionSnapshot>(
            scope = scope,
            fetch = { expected, cardId ->
                currentPluginMetas[cardId]?.let { meta ->
                    repository.fetchPluginDashboardWidgetJson(meta.id, meta.key, expectedResourceSession = expected)
                        ?.takeIf(::successfulPluginDashboardBody)
                }
            },
            isSessionCurrent = repository::isDashboardResourceSessionCurrent,
            nowMs = System::currentTimeMillis,
        )
    }
    val pluginState by pluginMonitor.state.collectAsState()
    DisposableEffect(pluginMonitor) {
        onDispose { pluginMonitor.close() }
    }
    // 先在非活跃目标水合同代、同账号的缓存，再开始网络；不复用缓存的 loading/error。
    DisposableEffect(pluginMonitor, resourceSession, dashboardScopeKey) {
        pluginMonitor.update(null, visible = false, foreground = false, enabledCardIds = emptySet())
        val expected = resourceSession
        if (expected != null && isCurrentSessionScope()) {
            pluginMonitor.update(expected, visible = false, foreground = false, enabledCardIds = enabledPluginCardIds,
                refreshRevision = dashboardRefreshRevision)
            pluginMonitor.restore(expected, initialPluginCards)
        }
        onDispose {
            pluginMonitor.update(null, visible = false, foreground = false, enabledCardIds = emptySet())
        }
    }
    val updatePluginTarget by rememberUpdatedState<(Boolean) -> Unit> { foreground ->
        pluginMonitor.update(
            session = pluginTargetSession,
            visible = isVisible,
            foreground = foreground,
            enabledCardIds = enabledPluginCardIds,
            refreshRevision = dashboardRefreshRevision,
        )
    }
    // 生命周期观察者只随拥有者变化，不因单卡开关而暂停并重启其他卡的周期。
    DisposableEffect(pluginMonitor, lifecycleOwner) {
        val observer = LifecycleEventObserver { _, _ ->
            updatePluginTarget(lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            updatePluginTarget(false)
        }
    }
    SideEffect {
        updatePluginTarget(lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))
        val expected = resourceSession
        successfulPluginMetadata?.let { (revision, cardIds) ->
            if (expected != null && isCurrentSessionScope()) pluginMonitor.replaceMetadata(expected, cardIds, revision)
        }
    }
    val pluginsActive = isVisible && resourceForeground && resourceSession != null && isCurrentSessionScope()
    val vueSession = remember(repository, resourceSession, dashboardScopeKey, auth, dashboardRefreshRevision) {
        auth?.takeIf { isCurrentSessionScope() }?.let {
            VuePluginSessionPayload(
                serverUrl = it.serverUrl,
                authToken = it.token,
                userId = it.identity.id,
                userName = it.identity.name,
                avatar = it.identity.avatar.orEmpty(),
                isSuperuser = it.identity.isSuperuser,
                originCookies = repository.exportOriginCookieEntries(),
                cloudflareAccessToken = repository.buildPlaybackHeaders(it.serverUrl)["cf-access-token"],
                userLevel = it.identity.level,
                permissions = mapOf(
                    "discovery" to it.permissions.discovery,
                    "search" to it.permissions.search,
                    "subscribe" to it.permissions.subscribe,
                    "manage" to it.permissions.manage,
                    "admin" to it.permissions.admin,
                ),
            )
        }
    }

    fun successfulPluginBodies(
        expected: DashboardResourceSessionSnapshot,
        cached: DashboardSessionSnapshot?,
        snapshot: PluginDashboardMonitorState<DashboardResourceSessionSnapshot> = pluginMonitor.state.value,
    ): Map<String, String> = pluginMetas.mapNotNull { meta ->
        val id = pluginDashboardModuleId(meta)
        val body = snapshot.takeIf { it.session == expected }?.cards?.get(id)?.body
            ?: lookupCachedPluginWidget(cached?.pluginWidgets, meta)
        body?.let { id to it }
    }.toMap()

    LaunchedEffect(pluginMonitor, resourceSession, dashboardScopeKey) {
        pluginMonitor.state.collect { snapshot ->
            val expected = snapshot.session ?: return@collect
            if (expected != resourceSession || !isCurrentSessionScope()) return@collect
            val cached = scopedDashboardCache(repository, expected, dashboardScopeKey) ?: return@collect
            val bodies = successfulPluginBodies(expected, cached, snapshot)
            if (cached.pluginWidgets != bodies || cached.pluginMetas != pluginMetas) {
                cacheDashboardForScope(repository, expected, dashboardScopeKey,
                    cached.copy(pluginMetas = pluginMetas, pluginWidgets = bodies))
            }
        }
    }

    fun persistVisibleModules(resetToDefaults: Boolean = false) {
        val updatedPersisted = if (resetToDefaults) {
            modules.map { PersistedDashboardModule(id = it.id, enabled = it.enabled) }
        } else {
            reconcilePersistedDashboardModules(savedModules, modules.toList())
        }
        savedModules = updatedPersisted
        savePersistedDashboardModules(context, dashboardScopeKey, updatedPersisted)
    }

    fun acceptsDashboardRequest(expected: DashboardResourceSessionSnapshot, revision: Int): Boolean =
        currentPluginRequest == (expected to revision) && revision == dashboardRefreshRevision && isCurrentSessionScope(expected)

    /** 便捷 fetchPluginDashboardMetas 把失败折叠成空列表；使用同一仓库认证路径保留成功判别。 */
    suspend fun fetchCompletePluginMetadata(expected: DashboardResourceSessionSnapshot): List<PluginDashboardMetaDto>? {
        if (!isCurrentSessionScope(expected)) return null
        val response = repository.authedRequest(
            segments = listOf("plugin", "dashboard", "meta"),
            expectedResourceSession = expected,
            readTimeoutSeconds = 15,
            callTimeoutSeconds = 15,
            cancellable = true,
        ).getOrNull()
        currentCoroutineContext().ensureActive()
        if (response == null || response.status !in 200..299 || !isCurrentSessionScope(expected)) return null
        return parseCompletePluginDashboardMetadata(response.body)
    }

    suspend fun loadDashboard(expected: DashboardResourceSessionSnapshot, requestRevision: Int) {
        val allowDownloader = canDownload && repository.resourceSearchEnabled.value
        try {
            coroutineScope {
                val statsDef = async { repository.fetchDashboardStats(includeDownloader = allowDownloader) }
                val medalDef = async { if (isAdmin) repository.fetchCommunityProfileJson() else null }
                val svcDef = async { if (isAdmin) repository.fetchScheduledServices() else emptyList() }
                val metaDef = async { if (enablePluginWidgets) fetchCompletePluginMetadata(expected) else null }

                val loadedStats = statsDef.await()
                val rawMedal = medalDef.await()
                val loadedServices = svcDef.await()
                val metas = metaDef.await()
                currentCoroutineContext().ensureActive()
                if (!acceptsDashboardRequest(expected, requestRevision)) return@coroutineScope

                stats = loadedStats
                rawMedal?.let { raw ->
                    communityProfile = runCatching { medalJson.decodeFromString<CommunityProfile>(raw) }.getOrNull()
                }
                bgServices = loadedServices
                lastLoadedRevision = requestRevision
                loadedDownloaderStats = allowDownloader

                // 只有经过 HTTP、信封和完整条目校验的 meta 才能删除旧卡；失败保留原编排和正文。
                if (metas != null) {
                    pluginMetas = metas
                    successfulPluginMetadata = requestRevision to metas.map(::pluginDashboardModuleId).toSet()
                    val mergedModules = mergeDashboardModules(savedModules, metas)
                    modules.clear()
                    modules.addAll(mergedModules)
                }

                currentCoroutineContext().ensureActive()
                if (!acceptsDashboardRequest(expected, requestRevision)) return@coroutineScope
                val previous = scopedDashboardCache(repository, expected, dashboardScopeKey)
                cacheDashboardForScope(repository, expected, dashboardScopeKey, DashboardSessionSnapshot(
                    stats = loadedStats,
                    communityProfileJson = rawMedal ?: previous?.communityProfileJson,
                    schedules = loadedServices,
                    pluginMetas = if (enablePluginWidgets) pluginMetas else (previous?.pluginMetas ?: pluginMetas),
                    pluginWidgets = if (enablePluginWidgets) successfulPluginBodies(expected, previous) else (previous?.pluginWidgets ?: emptyMap()),
                    includesDownloaderStats = allowDownloader,
                ))
            }
        } finally {
            if (acceptsDashboardRequest(expected, requestRevision)) {
                isInitialLoading = false
                isRefreshing = false
            }
        }
    }

    LaunchedEffect(repository, resourceSession, dashboardScopeKey, dashboardRefreshRevision, resourceSearchEnabled) {
        val expected = resourceSession ?: return@LaunchedEffect
        if (auth == null || !isCurrentSessionScope()) return@LaunchedEffect
        val needsRevisionLoad = dashboardRefreshRevision > lastLoadedRevision
        val needsDownloaderLoad = resourceSearchEnabled && !loadedDownloaderStats
        if (needsRevisionLoad || needsDownloaderLoad) {
            isRefreshing = !isInitialLoading
            loadDashboard(expected, dashboardRefreshRevision)
        }
    }

    ExpressiveTintedScaffold(
        title = if (presentationMode == DashboardPresentationMode.MineHub) strings.text("我的") else strings.text("系统监控与诊断"),
        onBack = if (presentationMode == DashboardPresentationMode.SystemMonitor) onBack else null,
        actions = {
            if (presentationMode == DashboardPresentationMode.MineHub) {
                ExpressiveHeaderActionButton(
                    icon = Icons.Outlined.Notifications,
                    contentDescription = strings.text("消息中心"),
                    onClick = onOpenMessages,
                )
                ExpressiveHeaderActionButton(
                    icon = Icons.Outlined.Settings,
                    contentDescription = strings.text("设置"),
                    onClick = onOpenSettings,
                )
            }
        },
    ) {
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = {
                dashboardRefreshRevision += 1
            },
            modifier = Modifier.fillMaxSize(),
        ) {
            @Composable
            fun RenderPairableDashboardModule(modId: String) {
                when (modId) {
                    "storage" -> {
                        val ratio = if (stats.totalBytes > 0) (stats.usedBytes / stats.totalBytes).toFloat().coerceIn(0f, 1f) else 0f
                        val freeBytes = (stats.totalBytes - stats.usedBytes).coerceAtLeast(0.0)
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(title = moviePilotText("存储空间"), subtitle = moviePilotText("服务器"))
                            CinematicPanel(padding = 18.dp) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(18.dp),
                                ) {
                                    Box(modifier = Modifier.size(92.dp), contentAlignment = Alignment.Center) {
                                        Canvas(modifier = Modifier.fillMaxSize()) {
                                            val stroke = 10.dp.toPx()
                                            val inset = stroke / 2f
                                            drawArc(
                                                color = if (colors.isDark) Color.White.copy(alpha = 0.14f) else Color.Black.copy(alpha = 0.09f),
                                                startAngle = 0f,
                                                sweepAngle = 360f,
                                                useCenter = false,
                                                topLeft = Offset(inset, inset),
                                                size = Size(size.width - stroke, size.height - stroke),
                                                style = Stroke(stroke, cap = StrokeCap.Round),
                                            )
                                            drawArc(
                                                brush = Brush.sweepGradient(listOf(colors.accent, colors.pink, colors.accent)),
                                                startAngle = -90f,
                                                sweepAngle = ratio * 360f,
                                                useCenter = false,
                                                topLeft = Offset(inset, inset),
                                                size = Size(size.width - stroke, size.height - stroke),
                                                style = Stroke(stroke, cap = StrokeCap.Round),
                                            )
                                        }
                                        Text(
                                            text = String.format("%.1f%%", ratio * 100f),
                                            color = colors.textPrimary,
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.Bold,
                                        )
                                    }
                                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(
                                            text = "${formatStorage(stats.usedBytes)} / ${formatStorage(stats.totalBytes)}",
                                            color = colors.textPrimary,
                                            fontSize = 18.sp,
                                            fontWeight = FontWeight.Bold,
                                        )
                                        Text(moviePilotText("已用 / 总容量"), color = colors.textSecondary, fontSize = 13.sp)
                                        Text("${moviePilotText("剩余")} ${formatStorage(freeBytes)}", color = colors.success, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                        }
                    }
                    "downloader" -> {
                        val downloaderActive = resourcesActive && includeDownloader
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(
                                title = moviePilotText("下载器"),
                                subtitle = dashboardDownloaderHeaderLabel(
                                    downloadSpeed = resourceState.downloadSpeed,
                                    uploadSpeed = resourceState.uploadSpeed,
                                    active = downloaderActive,
                                ),
                            )
                            CinematicPanel(padding = 16.dp) {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                        SpeedSubBox(
                                            label = moviePilotText("下载速度"),
                                            icon = Icons.Rounded.ArrowDownward,
                                            tint = colors.success,
                                            modifier = Modifier.weight(1f),
                                            reading = resourceState.downloadSpeed,
                                        )
                                        SpeedSubBox(
                                            label = moviePilotText("上传速度"),
                                            icon = Icons.Rounded.ArrowUpward,
                                            tint = colors.info,
                                            modifier = Modifier.weight(1f),
                                            reading = resourceState.uploadSpeed,
                                        )
                                    }
                                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Icon(Icons.Rounded.CloudDownload, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(15.dp))
                                            Text(
                                                "${moviePilotText("累计下载")} ${dashboardDownloaderTotalLabel(resourceState.totalDownloadBytes.value)}",
                                                color = colors.textSecondary,
                                                fontSize = 12.sp,
                                            )
                                        }
                                        Text(
                                            dashboardDownloaderReadingStatusLabel(
                                                reading = resourceState.totalDownloadBytes,
                                                active = downloaderActive,
                                            ),
                                            color = if (resourceState.totalDownloadBytes.failed) colors.warning else colors.textMuted,
                                            fontSize = 11.sp,
                                        )
                                    }
                                }
                            }
                        }
                    }
                    "cpu" -> {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(title = moviePilotText("CPU 占用"))
                            CinematicPanel(padding = 16.dp, showsShadow = false) {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Text(
                                        dashboardResourcePercentLabel(resourceState.cpu.value),
                                        color = if ((resourceState.cpu.value ?: 0.0) >= 85.0) colors.warning else colors.accent,
                                        fontSize = 22.sp,
                                        fontWeight = FontWeight.ExtraBold,
                                    )
                                    Box(modifier = Modifier.fillMaxWidth().height(7.dp).clip(CircleShape).background(colors.chipFill)) {
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth(dashboardResourceProgress(resourceState.cpu.value))
                                                .height(7.dp)
                                                .clip(CircleShape)
                                                .background(Brush.horizontalGradient(listOf(colors.accent, colors.pink))),
                                        )
                                    }
                                    Text(
                                        dashboardResourceStatusLabel(resourceState.cpu, resourcesActive),
                                        color = if (resourceState.cpu.failed) colors.warning else colors.textMuted,
                                        fontSize = 11.sp,
                                    )
                                }
                            }
                        }
                    }
                    "memory" -> {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(title = moviePilotText("内存占用"))
                            CinematicPanel(padding = 16.dp, showsShadow = false) {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Text(dashboardResourcePercentLabel(resourceState.memory.value), color = colors.accent, fontSize = 22.sp, fontWeight = FontWeight.ExtraBold)
                                    Box(modifier = Modifier.fillMaxWidth().height(7.dp).clip(CircleShape).background(colors.chipFill)) {
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth(dashboardResourceProgress(resourceState.memory.value))
                                                .height(7.dp)
                                                .clip(CircleShape)
                                                .background(Brush.horizontalGradient(listOf(colors.accent, colors.pink))),
                                        )
                                    }
                                    Text(
                                        dashboardResourceStatusLabel(resourceState.memory, resourcesActive),
                                        color = if (resourceState.memory.failed) colors.warning else colors.textMuted,
                                        fontSize = 11.sp,
                                    )
                                }
                            }
                        }
                    }
                    "bg_services" -> {
                        var servicesExpanded by remember { mutableStateOf(false) }
                        val orderedServices = remember(bgServices) {
                            bgServices.filter { it.isRunning } + bgServices.filterNot { it.isRunning }
                        }
                        val shownServices = if (servicesExpanded) orderedServices else orderedServices.take(4)
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(
                                title = strings.text("后台服务"),
                                subtitle = strings.text("%d 项", orderedServices.size),
                            )
                            if (orderedServices.isEmpty()) {
                                CinematicPanel(padding = 14.dp, showsShadow = false) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth().clickable { onOpenDiagnosticTab("定时服务") },
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                        Text(
                                            strings.text("暂时没有后台服务"),
                                            color = colors.textSecondary,
                                            fontSize = 13.sp,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                    }
                                }
                            } else {
                                CinematicPanel(padding = 0.dp, showsShadow = false) {
                                    Column {
                                        shownServices.forEachIndexed { idx, svc ->
                                            if (idx > 0) NativeFormDivider(startIndent = 14.dp, endIndent = 14.dp)
                                            val cleanProvider = svc.provider.trim()
                                                .removePrefix("[").removeSuffix("]").trim()
                                                .ifBlank { strings.text("系统") }
                                            val key = "${svc.id.lowercase()} ${svc.name.lowercase()}"
                                            val (svcIcon, svcTint) = when {
                                                svc.isRunning -> Icons.Rounded.Refresh to colors.success
                                                key.contains("cookie") -> Icons.Rounded.CloudDownload to colors.info
                                                key.contains("mediaserver") || key.contains("媒体") -> Icons.Rounded.Dns to colors.accent
                                                key.contains("subscribe_search") || key.contains("订阅搜索") -> Icons.Rounded.Search to colors.info
                                                key.contains("subscribe") || key.contains("订阅") -> Icons.Rounded.Book to colors.warning
                                                key.contains("transfer") || key.contains("整理") -> Icons.Rounded.Folder to colors.success
                                                key.contains("sitedata") || key.contains("站点") -> Icons.Rounded.Language to colors.info
                                                key.contains("plugin") || key.contains("插件") -> Icons.Outlined.Extension to colors.accent
                                                else -> Icons.Rounded.Schedule to colors.accent
                                            }
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .clickable { onOpenDiagnosticTab("定时服务") }
                                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                                            ) {
                                                Icon(svcIcon, contentDescription = null, tint = svcTint, modifier = Modifier.size(20.dp))
                                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                        Text(svc.name.ifBlank { strings.text("后台服务") }, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                                                        NativeAdaptiveBadge(cleanProvider, tint = svcTint)
                                                    }
                                                    Text(
                                                        text = if (svc.isRunning) {
                                                            svc.statusI18n.ifBlank { svc.status }.ifBlank { strings.text("正在运行") }
                                                        } else {
                                                            svc.nextRun.ifBlank { svc.statusI18n.ifBlank { svc.status } }
                                                        },
                                                        color = if (svc.isRunning) colors.success else colors.textSecondary,
                                                        fontSize = 12.sp,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                }
                                            }
                                        }
                                        if (orderedServices.size > 4) {
                                            NativeFormDivider(startIndent = 14.dp, endIndent = 14.dp)
                                            TextButton(
                                                onClick = { servicesExpanded = !servicesExpanded },
                                                modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp),
                                            ) {
                                                Text(
                                                    text = if (servicesExpanded) {
                                                        strings.text("收起")
                                                    } else {
                                                        "${strings.text("展开全部")} ${strings.text("%d 项", orderedServices.size)}"
                                                    },
                                                    color = colors.accent,
                                                    fontSize = 13.sp,
                                                    fontWeight = FontWeight.Medium,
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

            fun isPairableModule(id: String): Boolean = when (id) {
                "storage", "cpu", "memory" -> true
                DOWNLOADER_DASHBOARD_MODULE_ID -> resourceSearchEnabled
                "bg_services" -> true
                else -> false
            }

            val enabledModules = visibleDashboardModules(modules.filter(::allowedModule), resourceSearchEnabled, unavailable.value).filter { it.enabled }

            if (presentationMode == DashboardPresentationMode.MineHub) {
                val transfer7Sum = stats.transfer7Days.sum()
                val usedRatioPct = if (stats.totalBytes > 0) ((stats.usedBytes / stats.totalBytes) * 100.0).toInt().coerceIn(0, 100) else null
                val freeStorageText = if (stats.totalBytes > 0) formatStorage((stats.totalBytes - stats.usedBytes).coerceAtLeast(0.0)) else null
                val dlSpeed = resourceState.downloadSpeed.value
                val ulSpeed = resourceState.uploadSpeed.value
                val hasTransferRate = (dlSpeed != null && dlSpeed > 0.0) || (ulSpeed != null && ulSpeed > 0.0)
                val dlStatus = when {
                    dlSpeed != null && dlSpeed > 0.0 -> "↓ ${formatSpeedBytes(dlSpeed)}"
                    ulSpeed != null && ulSpeed > 0.0 -> "↑ ${formatSpeedBytes(ulSpeed)}"
                    else -> strings.text("空闲")
                }
                val neutralDot = colors.textMuted.copy(alpha = 0.65f)
                val pipelineEntries = buildList {
                    if (canDownload && resourceSearchEnabled) {
                        add(
                            MinePipelineCardEntry(
                                id = "downloads",
                                title = strings.text("下载管理"),
                                statusText = dlStatus,
                                statusDotColor = if (hasTransferRate) colors.success else neutralDot,
                                icon = Icons.Rounded.DownloadForOffline,
                                iconTint = Color(0xFF38BDF8),
                                onClick = onOpenDownloads,
                            ),
                        )
                    }
                    if (canHistory) {
                        val histStatus = if (transfer7Sum > 0) strings.text("近 7 天 %d 项", transfer7Sum) else strings.text("暂无记录")
                        add(
                            MinePipelineCardEntry(
                                id = "history",
                                title = strings.text("整理历史"),
                                statusText = histStatus,
                                statusDotColor = if (transfer7Sum > 0) colors.success else neutralDot,
                                icon = Icons.Rounded.Schedule,
                                iconTint = Color(0xFF34D399),
                                onClick = onOpenHistory,
                            ),
                        )
                    }
                    if (canFiles) {
                        val fileStatus = if (freeStorageText != null) strings.text("剩 %@", freeStorageText) else strings.text("浏览存储")
                        val fileDot = when {
                            usedRatioPct == null -> neutralDot
                            usedRatioPct >= 90 -> colors.warning
                            else -> colors.success
                        }
                        add(
                            MinePipelineCardEntry(
                                id = "files",
                                title = strings.text("文件管理"),
                                statusText = fileStatus,
                                statusDotColor = fileDot,
                                icon = Icons.Rounded.Folder,
                                iconTint = Color(0xFFF59E0B),
                                onClick = onOpenFiles,
                            ),
                        )
                    }
                    if (canSearchResources) {
                        val siteStatus = if (activeSitesCount > 0) strings.text("%d 站可用", activeSitesCount) else strings.text("多站检索")
                        add(
                            MinePipelineCardEntry(
                                id = "resources",
                                title = strings.text("站点资源"),
                                statusText = siteStatus,
                                statusDotColor = if (activeSitesCount > 0) colors.success else neutralDot,
                                icon = Icons.Rounded.TravelExplore,
                                iconTint = Color(0xFFA855F7),
                                onClick = onOpenResources,
                            ),
                        )
                    }
                }
                val operationEntries = buildList {
                    if (canShowSites) {
                        val sub = if (activeSitesCount > 0) strings.text("%d 启用", activeSitesCount) else strings.text("索引与流量")
                        add(MineOperationRowEntry("sites", strings.text("站点管理"), sub, Icons.Outlined.Language, onOpenSites))
                    }
                    if (isAdmin) {
                        add(MineOperationRowEntry("plugins", strings.text("插件中心"), strings.text("已安装 · 市场"), Icons.Outlined.Extension, onOpenPlugins))
                    }
                    if (canWorkflows) {
                        add(MineOperationRowEntry("workflows", strings.text("工作流"), strings.text("节点自动化"), Icons.Outlined.Hub, onOpenWorkflows))
                    }
                    if (isAdmin) {
                        add(
                            MineOperationRowEntry(
                                id = "words_rules",
                                title = strings.text("词表与识别"),
                                subtitle = strings.text("词表 · 规则验证"),
                                icon = Icons.Outlined.Book,
                                onClick = { onOpenDiagnosticTab("词表") },
                            ),
                        )
                        val membersSub = when {
                            pendingAuthCount > 0 -> strings.text("%d 待审批", pendingAuthCount)
                            usersCount > 0 -> strings.text("%d 位成员", usersCount)
                            else -> strings.text("用户与渠道授权")
                        }
                        add(
                            MineOperationRowEntry(
                                id = "members",
                                title = strings.text("成员与授权"),
                                subtitle = membersSub,
                                icon = Icons.Outlined.Group,
                                highlightBadge = pendingAuthCount > 0,
                                onClick = onOpenMembersAndAuth,
                            ),
                        )
                    } else {
                        add(
                            MineOperationRowEntry(
                                id = "channel_auth",
                                title = strings.text("渠道授权"),
                                subtitle = strings.text("机器人私聊绑定与授权"),
                                icon = Icons.Outlined.Group,
                                onClick = onOpenMembersAndAuth,
                            ),
                        )
                    }
                }
                val showSystemMonitorEntry = isAdmin
                val cpuText = resourceState.cpu.value?.let { "CPU ${it.toInt()}%" }
                val memText = resourceState.memory.value?.let { "${strings.text("内存")} ${it.toInt()}%" }
                val svcText = if (bgServices.isNotEmpty()) strings.text("%d 项服务", bgServices.size) else null
                val monitorLiveSubtitle = listOfNotNull(cpuText, memText, svcText)
                    .joinToString(" · ")
                    .ifBlank { strings.text("主机遥测与排障工具") }
                val canSplitOpsAndMonitor = effectiveWidth >= 820 && operationEntries.isNotEmpty() && showSystemMonitorEntry

                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                    LazyColumn(
                        state = listState,
                        modifier = Modifier.widthIn(max = 920.dp).fillMaxSize(),
                        contentPadding = PaddingValues(
                            start = margin,
                            end = margin,
                            top = 14.dp,
                            bottom = bottomOverlayInset + 28.dp,
                        ),
                        verticalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        // 1. 紧凑个人身份铭牌卡（勋章收敛为可点击胶囊，释放首屏空间）
                        if (auth != null) {
                            val earnedMedals = communityProfile?.takeIf { it.hasEarnedMedals }?.orderedKnownMedals.orEmpty()
                            item(key = "mine_user_profile") {
                                DashboardUserProfileCard(
                                    identity = auth.identity,
                                    serverUrl = auth.serverUrl,
                                    resolvedAvatarUrl = repository.resolveImageUrl(auth.identity.avatar),
                                    isAdmin = isAdmin,
                                    earnedCount = earnedMedals.size,
                                    onOpenMedals = {
                                        val profile = communityProfile
                                        val firstMedal = earnedMedals.firstOrNull()
                                        if (profile != null && firstMedal != null) {
                                            onOpenMedalShowcase(profile, firstMedal.key)
                                        }
                                    },
                                )
                            }
                        }

                        // 2. 紧凑单行片库摘要条（仅有片库权限时展示，轻点直达「片库」主页）
                        if (canLibrary) {
                            item(key = "mine_library_strip") {
                                MineLibrarySummaryStrip(
                                    stats = stats,
                                    showMusic = musicFeatureEnabled,
                                    onClick = onOpenLibraryTab,
                                )
                            }
                        }

                        // 3. 「媒体流转」零缺口自适应实时卡片（N=0 隐藏 / 1 全宽 / 2 并排 / 3 手机1+2平板1×3 / 4 手机2×2平板1×4）
                        if (pipelineEntries.isNotEmpty()) {
                            item(key = "mine_pipeline") {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Text(
                                        text = strings.text("资源整理"),
                                        color = colors.textSecondary,
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Medium,
                                        modifier = Modifier.padding(start = 6.dp),
                                    )
                                    MinePipelineCardGrid(
                                        entries = pipelineEntries,
                                        effectiveWidthDp = effectiveWidth,
                                    )
                                }
                            }
                        }

                        // 4 & 5. 「运营与扩展」与「系统与排障」（平板仅在两栏均存在时双栏平衡，否则居中单栏零留白）
                        if (canSplitOpsAndMonitor) {
                            item(key = "mine_ops_and_monitor_split") {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                                    verticalAlignment = Alignment.Top,
                                ) {
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = strings.text("管理与扩展"),
                                            color = colors.textSecondary,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium,
                                            modifier = Modifier.padding(start = 6.dp),
                                        )
                                        MineOperationGroupCard(entries = operationEntries)
                                    }
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = strings.text("系统监控"),
                                            color = colors.textSecondary,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium,
                                            modifier = Modifier.padding(start = 6.dp),
                                        )
                                        MineSystemMonitorSummaryCard(
                                            liveSubtitle = monitorLiveSubtitle,
                                            onClick = onOpenSystemMonitor,
                                        )
                                    }
                                }
                            }
                        } else {
                            if (operationEntries.isNotEmpty()) {
                                item(key = "mine_operations") {
                                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Text(
                                            text = strings.text("管理与扩展"),
                                            color = colors.textSecondary,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium,
                                            modifier = Modifier.padding(start = 6.dp),
                                        )
                                        MineOperationGroupCard(entries = operationEntries)
                                    }
                                }
                            }
                            if (showSystemMonitorEntry) {
                                item(key = "mine_system_monitor") {
                                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Text(
                                            text = strings.text("系统监控"),
                                            color = colors.textSecondary,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium,
                                            modifier = Modifier.padding(start = 6.dp),
                                        )
                                        MineSystemMonitorSummaryCard(
                                            liveSubtitle = monitorLiveSubtitle,
                                            onClick = onOpenSystemMonitor,
                                        )
                                    }
                                }
                            }
                        }

                        // 6. 插件自动注册的仪表板组件（仅在「我的」主页面加载与渲染，标题与页面内其他功能组保持一致）
                        val allMinePluginModules = visibleDashboardModules(
                            modules.filter(::allowedModule),
                            resourceSearchEnabled,
                            unavailable.value,
                        ).filter { it.pluginMeta != null }
                        val minePluginModules = allMinePluginModules.filter { it.enabled }
                        minePluginModules.forEach { mod ->
                            mod.pluginMeta?.let { meta ->
                                val card = pluginState.takeIf {
                                    it.session == resourceSession && isCurrentSessionScope()
                                }?.cards?.get(mod.id) ?: PluginDashboardCardState()
                                item(key = "mine-plugin-widget-${mod.id}") {
                                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Text(
                                            text = meta.name.ifBlank { meta.id },
                                            color = colors.textSecondary,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium,
                                            modifier = Modifier.padding(start = 6.dp),
                                        )
                                        card.body?.let { widgetJson ->
                                            NativePluginDataPageView(
                                                rawPageJson = widgetJson,
                                                resolveImageUrl = { repository.resolveImageUrl(it) },
                                                scrollable = false,
                                                pluginId = meta.id,
                                                vueSession = vueSession,
                                                dashboardActive = pluginsActive,
                                                onDashboardUnavailable = { unavailable.value += mod.id },
                                                onRequestExit = onBackToDiscover,
                                            )
                                        }
                                        if (card.error && pluginsActive) {
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                Text(
                                                    pluginDashboardStatusLabel(card, pluginsActive),
                                                    modifier = Modifier.weight(1f),
                                                    color = colors.warning,
                                                    fontSize = 11.sp,
                                                )
                                                TextButton(
                                                    onClick = { pluginMonitor.retry(mod.id) },
                                                    enabled = !card.loading,
                                                ) {
                                                    Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(14.dp))
                                                    Spacer(Modifier.width(4.dp))
                                                    Text(strings.text("重试"), fontSize = 12.sp)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 只要存在已注册的插件仪表盘卡片，即在「我的」底部保留显隐与排序入口，隐藏全部后仍可重新开启。
                        if (isAdmin && allMinePluginModules.isNotEmpty()) {
                            item(key = "mine_custom_plugin_cards_btn") {
                                Box(
                                    modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    CinematicGlassSurface(
                                        shape = CircleShape,
                                        blurRadiusDp = 18.dp,
                                        modifier = Modifier
                                            .testTag("native-mine-edit-plugin-widgets")
                                            .clickable { showModulesSheet = true },
                                    ) {
                                        Row(
                                            modifier = Modifier.padding(horizontal = 18.dp, vertical = 10.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            Icon(Icons.Rounded.Tune, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
                                            Text(strings.text("自定义插件卡片"), color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                val diagTools = listOf(
                    SystemDiagToolTile(strings.text("系统检查"), Icons.Outlined.Shield) { onOpenDiagnosticTab("健康检查") },
                    SystemDiagToolTile(strings.text("网络测试"), Icons.Outlined.Language) { onOpenDiagnosticTab("网络测试") },
                    SystemDiagToolTile(strings.text("实时日志"), Icons.Outlined.Terminal) { onOpenDiagnosticTab("实时日志") },
                    SystemDiagToolTile(strings.text("定时服务"), Icons.Outlined.Schedule) { onOpenDiagnosticTab("定时服务") },
                )
                val monitorModules = enabledModules.filterNot {
                    it.id == "community" || it.id == "media_stats" || it.id == "trend" || it.id == "recent" || it.id == "recent_imports" || it.pluginMeta != null
                }

                @Composable
                fun RenderSystemDiagnosticsSection() {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        NativeSectionHeader(title = strings.text("系统诊断"))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            diagTools.forEach { tool ->
                                CinematicPanel(
                                    padding = 10.dp,
                                    showsShadow = false,
                                    modifier = Modifier
                                        .weight(1f)
                                        .clip(RoundedCornerShape(18.dp))
                                        .clickable(onClick = tool.onClick),
                                ) {
                                    Column(
                                        modifier = Modifier.fillMaxWidth().heightIn(min = 62.dp),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
                                    ) {
                                        Icon(tool.icon, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(22.dp))
                                        Text(
                                            text = tool.title,
                                            color = colors.textPrimary.copy(alpha = 0.9f),
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            textAlign = TextAlign.Center,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.widthIn(max = 1160.dp).fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = margin,
                        end = margin,
                        top = 16.dp,
                        bottom = bottomOverlayInset + 28.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    if (isInitialLoading) {
                        item(key = "dash_diagnostics_loading") {
                            RenderSystemDiagnosticsSection()
                        }
                        item(key = "dash_metrics_loading") {
                            CinematicPanel(padding = 20.dp, showsShadow = false) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.Center,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
                                    Spacer(Modifier.width(10.dp))
                                    Text(strings.text("正在加载监控数据…"), color = colors.textSecondary, fontSize = 13.sp)
                                }
                            }
                        }
                    } else {
                    // 可编排系统诊断与主机监控模块
                    var idx = 0
                    while (idx < monitorModules.size) {
                        val mod = monitorModules[idx]
                        val nextMod = monitorModules.getOrNull(idx + 1)
                        if (cardCols >= 2 && isPairableModule(mod.id) && nextMod != null && isPairableModule(nextMod.id)) {
                            val firstId = mod.id
                            val secondId = nextMod.id
                            item(key = "dash_pair_${firstId}_${secondId}") {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                                    verticalAlignment = Alignment.Top,
                                ) {
                                    Box(modifier = Modifier.weight(1f)) { RenderPairableDashboardModule(firstId) }
                                    Box(modifier = Modifier.weight(1f)) { RenderPairableDashboardModule(secondId) }
                                }
                            }
                            idx += 2
                            continue
                        }

                        when (mod.id) {
                            "diagnostics" -> {
                                item(key = "dash_diagnostics") {
                                    RenderSystemDiagnosticsSection()
                                }
                            }

                            "storage", "downloader", "cpu", "memory" -> {
                                val singleId = mod.id
                                item(key = "dash_$singleId") {
                                    RenderPairableDashboardModule(singleId)
                                }
                            }

                            "bg_services" -> {
                                item(key = "dash_bg_services") {
                                    RenderPairableDashboardModule("bg_services")
                                }
                            }

                            else -> Unit
                        }
                        idx += 1
                    }

                    item(key = "dash_custom_modules_btn") {
                        Box(
                            modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            CinematicGlassSurface(
                                shape = CircleShape,
                                blurRadiusDp = 18.dp,
                                modifier = Modifier.clickable { showModulesSheet = true },
                            ) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 18.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Icon(Icons.Rounded.Tune, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
                                    Text(strings.text("自定义监控模块"), color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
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

    if (showModulesSheet) {
        val isMinePluginEditor = presentationMode == DashboardPresentationMode.MineHub
        val editableModules = visibleDashboardModules(modules.filter(::allowedModule), resourceSearchEnabled, unavailable.value)
            .filter { mod ->
                if (isMinePluginEditor) {
                    mod.pluginMeta != null
                } else {
                    mod.id != "community" && mod.id != "media_stats" && mod.id != "trend" && mod.id != "recent" &&
                        mod.id != "recent_imports" && mod.pluginMeta == null
                }
            }
        NativeGlassSheet(onDismissRequest = { showModulesSheet = false }) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = if (isMinePluginEditor) strings.text("自定义插件卡片") else strings.text("自定义监控模块"),
                            color = colors.textPrimary,
                            fontSize = 18.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(
                            text = if (isMinePluginEditor) {
                                strings.text("开关显隐并调整插件卡片展示顺序")
                            } else {
                                strings.text("开关显隐并调整主机监控模块展示顺序")
                            },
                            color = colors.textSecondary,
                            fontSize = 12.sp,
                        )
                    }
                    NativeAdaptivePill(
                        title = strings.text("恢复默认"),
                        selected = false,
                        onClick = {
                            if (isMinePluginEditor) {
                                val nonPlugins = modules.filter { it.pluginMeta == null }
                                val defaultPlugins = defaultDashboardModules(pluginMetas).filter { it.pluginMeta != null }
                                modules.clear()
                                modules.addAll(nonPlugins + defaultPlugins)
                                persistVisibleModules()
                            } else {
                                val preservedPlugins = modules.filter { it.pluginMeta != null }
                                val resetBuiltins = resetDashboardModulesPreservingGated(
                                    previousModules = modules.toList(),
                                    previousSaved = savedModules,
                                    pluginMetas = emptyList(),
                                    resourceSearchEnabled = resourceSearchEnabled,
                                ).filter { it.pluginMeta == null }
                                modules.clear()
                                modules.addAll(resetBuiltins + preservedPlugins)
                                persistVisibleModules()
                            }
                        },
                    )
                }
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                ) {
                    items(editableModules.size, key = { editableModules[it].id }) { visibleIdx ->
                        val mod = editableModules[visibleIdx]
                        CinematicPanel(padding = 12.dp, showsShadow = false) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        mod.title,
                                        color = colors.textPrimary,
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    mod.subtitle?.let { subtitle ->
                                        Text(
                                            subtitle,
                                            color = colors.textSecondary,
                                            fontSize = 12.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                IconButton(
                                    onClick = {
                                        if (visibleIdx > 0) {
                                            val fromIdx = modules.indexOfFirst { it.id == mod.id }
                                            val toIdx = modules.indexOfFirst { it.id == editableModules[visibleIdx - 1].id }
                                            if (fromIdx >= 0 && toIdx >= 0) {
                                                val moved = modules.removeAt(fromIdx)
                                                modules.add(toIdx, moved)
                                                persistVisibleModules()
                                            }
                                        }
                                    },
                                    enabled = visibleIdx > 0,
                                ) {
                                    Icon(
                                        Icons.Rounded.ArrowUpward,
                                        contentDescription = moviePilotText("上移"),
                                        tint = if (visibleIdx > 0) colors.textSecondary else colors.textMuted.copy(alpha = 0.35f),
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                IconButton(
                                    onClick = {
                                        if (visibleIdx < editableModules.lastIndex) {
                                            val fromIdx = modules.indexOfFirst { it.id == mod.id }
                                            val toIdx = modules.indexOfFirst { it.id == editableModules[visibleIdx + 1].id }
                                            if (fromIdx >= 0 && toIdx >= 0) {
                                                val moved = modules.removeAt(fromIdx)
                                                modules.add(toIdx, moved)
                                                persistVisibleModules()
                                            }
                                        }
                                    },
                                    enabled = visibleIdx < editableModules.lastIndex,
                                ) {
                                    Icon(
                                        Icons.Rounded.ArrowDownward,
                                        contentDescription = moviePilotText("下移"),
                                        tint = if (visibleIdx < editableModules.lastIndex) colors.textSecondary else colors.textMuted.copy(alpha = 0.35f),
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                Switch(
                                    checked = mod.enabled,
                                    onCheckedChange = { checked ->
                                        val rawIdx = modules.indexOfFirst { it.id == mod.id }
                                        if (rawIdx >= 0) {
                                            modules[rawIdx] = mod.copy(enabled = checked)
                                            persistVisibleModules()
                                        }
                                    },
                                    colors = SwitchDefaults.colors(
                                        checkedTrackColor = colors.accent,
                                        checkedThumbColor = colors.primaryButtonFg,
                                    ),
                                )
                            }
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }
}

/** 「我的」页紧凑单行片库摘要条：单卡等宽承载电影 / 剧集 / 单集（可选音乐）及本月新增，轻点直达「片库」主页。 */
@Composable
private fun MineLibrarySummaryStrip(
    stats: DashboardStatsDto,
    showMusic: Boolean,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    data class StripMetric(val value: String, val label: String, val monthly: Int, val tint: Color)
    val metrics = buildList {
        add(StripMetric(formatNumber(stats.movieCount), strings.text("电影"), stats.movieCountMonth, colors.warning))
        add(StripMetric(formatNumber(stats.tvCount), strings.text("剧集"), stats.tvCountMonth, colors.brand))
        add(StripMetric(stats.episodeCount?.let(::formatNumber) ?: "--", strings.text("单集"), stats.episodeCountMonth, colors.cyan))
        if (showMusic) {
            add(StripMetric(formatNumber(stats.musicCount), strings.text("音乐"), stats.musicCountMonth, colors.pink))
        }
    }
    CinematicPanel(
        padding = 14.dp,
        showsShadow = false,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            metrics.forEachIndexed { idx, metric ->
                if (idx > 0) {
                    Box(
                        modifier = Modifier
                            .width(0.7.dp)
                            .height(26.dp)
                            .background(colors.divider),
                    )
                }
                Column(
                    modifier = Modifier.weight(1f),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = metric.value,
                        color = colors.textPrimary,
                        fontSize = 17.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = metric.label,
                            color = colors.textSecondary,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Medium,
                            maxLines = 1,
                        )
                        if (metric.monthly > 0) {
                            Text(
                                text = "+${formatNumber(metric.monthly)}",
                                color = metric.tint,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }
        }
    }
}

/** 「媒体流转」零缺口自适应实时卡片网格（N=1 全宽 / N=2 并排 / N=3 手机1+2平板1×3 / N=4 手机2×2平板1×4）。 */
@Composable
private fun MinePipelineCardGrid(
    entries: List<MinePipelineCardEntry>,
    effectiveWidthDp: Int,
) {
    when (entries.size) {
        0 -> Unit
        1 -> MinePipelineHorizontalCard(entries[0], Modifier.fillMaxWidth())
        2 -> Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            MinePipelineCompactCard(entries[0], Modifier.weight(1f))
            MinePipelineCompactCard(entries[1], Modifier.weight(1f))
        }
        3 -> if (effectiveWidthDp >= 660) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                entries.forEach { MinePipelineCompactCard(it, Modifier.weight(1f)) }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                MinePipelineHorizontalCard(entries[0], Modifier.fillMaxWidth())
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    MinePipelineCompactCard(entries[1], Modifier.weight(1f))
                    MinePipelineCompactCard(entries[2], Modifier.weight(1f))
                }
            }
        }
        else -> if (effectiveWidthDp >= 820) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                entries.forEach { MinePipelineCompactCard(it, Modifier.weight(1f)) }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                entries.chunked(2).forEach { pair ->
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        pair.forEach { MinePipelineCompactCard(it, Modifier.weight(1f)) }
                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

/** 紧凑横版 Bento 状态卡片：无冗余框体与右箭头，成形图标配粗标题和圆点单行状态。 */
@Composable
private fun MinePipelineHorizontalCard(
    entry: MinePipelineCardEntry,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(
        padding = 14.dp,
        showsShadow = false,
        modifier = modifier
            .clip(RoundedCornerShape(20.dp))
            .clickable(onClick = entry.onClick),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                imageVector = entry.icon,
                contentDescription = entry.title,
                tint = entry.iconTint,
                modifier = Modifier.size(26.dp),
            )
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = entry.title,
                    color = colors.textPrimary,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(8.dp)
                            .clip(CircleShape)
                            .background(entry.statusDotColor),
                    )
                    Text(
                        text = entry.statusText,
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/** 紧凑精炼的 Bento 状态磁贴：左上成形图标 + 紧凑间距 + 左下粗标题与圆点单行状态。 */
@Composable
private fun MinePipelineCompactCard(
    entry: MinePipelineCardEntry,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(
        padding = 14.dp,
        showsShadow = false,
        modifier = modifier
            .clip(RoundedCornerShape(20.dp))
            .clickable(onClick = entry.onClick),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().heightIn(min = 74.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(
                imageVector = entry.icon,
                contentDescription = entry.title,
                tint = entry.iconTint,
                modifier = Modifier.size(26.dp),
            )
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = entry.title,
                    color = colors.textPrimary,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(8.dp)
                            .clip(CircleShape)
                            .background(entry.statusDotColor),
                    )
                    Text(
                        text = entry.statusText,
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

@Composable
private fun MineOperationGroupCard(entries: List<MineOperationRowEntry>) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(padding = 0.dp, showsShadow = false) {
        Column {
            entries.forEachIndexed { idx, entry ->
                NativeSettingsItemRow(
                    icon = entry.icon,
                    title = entry.title,
                    inlineValue = entry.subtitle,
                    inlineValueBadgeTint = if (entry.highlightBadge) colors.warning else null,
                    iconTint = colors.textPrimary.copy(alpha = 0.92f),
                    iconContainerColor = Color.Transparent,
                    onClick = entry.onClick,
                )
                if (idx < entries.lastIndex) {
                    NativeSettingsDivider()
                }
            }
        }
    }
}

/** 管理员专属「系统监控与诊断」紧凑实时入口条。 */
@Composable
private fun MineSystemMonitorSummaryCard(
    liveSubtitle: String,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    CinematicPanel(
        padding = 16.dp,
        showsShadow = false,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(22.dp))
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.accent.copy(alpha = if (colors.isDark) 0.18f else 0.12f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Rounded.Memory, contentDescription = null, tint = colors.accent, modifier = Modifier.size(20.dp))
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(strings.text("系统监控与诊断"), color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                Text(liveSubtitle, color = colors.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
        }
    }
}

/**
 * 「我的」顶部用户头像与身份资料卡：
 * 展示 60dp 圆形用户头像（配微光主题描边与绿色在线状态圆点）、用户名、角色与等级/2FA/社区勋章胶囊徽章行，
 * 以及当前连接的 MoviePilot 实例域名地址。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DashboardUserProfileCard(
    identity: UserIdentity,
    serverUrl: String,
    resolvedAvatarUrl: String?,
    isAdmin: Boolean,
    earnedCount: Int,
    onOpenMedals: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val hostLabel = remember(serverUrl) {
        serverUrl.substringAfter("://").substringBefore("/").ifBlank { "MoviePilot" }
    }
    val isVerified = identity.level >= 2
    val authStatusLabel = if (isVerified) "已认证" else "未认证"

    CinematicPanel(padding = 18.dp) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Box(
                modifier = Modifier.size(66.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .size(64.dp)
                        .clip(CircleShape)
                        .border(
                            width = 1.8.dp,
                            brush = Brush.linearGradient(listOf(colors.accent, colors.pink.copy(alpha = 0.78f))),
                            shape = CircleShape,
                        )
                        .padding(2.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    NativeNetworkEntityLogo(
                        imageUrl = resolvedAvatarUrl,
                        kind = "avatar",
                        value = identity.name.ifBlank { "M" },
                        size = 60.dp,
                        cornerRadius = 30.dp,
                    )
                }
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(1.dp)
                        .size(16.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.surfaceContainerLow)
                        .padding(2.5.dp)
                        .clip(CircleShape)
                        .background(colors.success),
                )
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = identity.name.ifBlank { "MoviePilot 用户" },
                    color = colors.textPrimary,
                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (identity.isSuperuser || isAdmin) {
                        NativeAdaptiveBadge(
                            text = "超级管理员",
                            tint = colors.accent,
                        )
                    } else {
                        NativeAdaptiveBadge(
                            text = "普通成员",
                            tint = colors.info,
                        )
                    }

                    NativeAdaptiveBadge(
                        text = authStatusLabel,
                        tint = if (isVerified) colors.success else colors.warning,
                    )

                    if (earnedCount > 0) {
                        val champagne = Color(0xFFE8C678)
                        val champagneInk = if (colors.isDark) Color(0xFFF5DE9A) else Color(0xFF8C6214)
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(champagne.copy(alpha = if (colors.isDark) 0.16f else 0.14f))
                                .border(0.65.dp, champagne.copy(alpha = 0.38f), CircleShape)
                                .clickable(onClick = onOpenMedals)
                                .padding(horizontal = 9.dp, vertical = 3.5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.WorkspacePremium,
                                contentDescription = null,
                                tint = champagneInk,
                                modifier = Modifier.size(12.dp),
                            )
                            Text(
                                text = "$earnedCount 枚勋章",
                                color = champagneInk,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                            )
                            Icon(
                                imageVector = Icons.Rounded.ChevronRight,
                                contentDescription = null,
                                tint = champagneInk.copy(alpha = 0.85f),
                                modifier = Modifier.size(12.dp),
                            )
                        }
                    }
                }

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Dns,
                        contentDescription = "已连接实例",
                        tint = colors.textMuted,
                        modifier = Modifier.size(14.dp),
                    )
                    Text(
                        text = hostLabel,
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/**
 * 独立原生消息中心页面（1:1 复刻 iOS `NativeMessagesPage.swift` & `native-v2-live-messages.jpg` + Android 横滑分类 Tab）：
 * - 支持「全部 / 订阅 / 整理 / 下载 / 站点」胶囊与 `HorizontalPager` 内容区左右滑动切换；
 * - 每条消息卡片顶部展示 156dp 全宽圆角媒体配图 `AsyncImage(model = msg.image)`；
 * - 支持下拉刷新与触底自动分页加载 + 顶部状态栏渐进模糊。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MessagesCenterScreen(
    repository: MoviePilotRepository,
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val cardCols = AdaptiveDeviceLayout.cardGridColumns()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    val categories = remember(resourceSearchEnabled) {
        if (resourceSearchEnabled) {
            listOf("全部", "订阅", "整理", "下载", "站点")
        } else {
            listOf("全部", "订阅", "整理")
        }
    }
    val pagerState = rememberPagerState(pageCount = { categories.size })

    LaunchedEffect(categories) {
        if (pagerState.currentPage >= categories.size) {
            pagerState.scrollToPage(0)
        }
    }

    val messageSession = repository.notificationSyncSession.collectAsState().value
    val pageSize = 20
    var messages by remember(messageSession) { mutableStateOf<List<SystemMessageDto>>(emptyList()) }
    var nextPage by remember(messageSession) { mutableIntStateOf(2) }
    var hasMore by remember(messageSession) { mutableStateOf(false) }
    var isLoading by remember(messageSession) { mutableStateOf(true) }
    var isLoadingMore by remember(messageSession) { mutableStateOf(false) }
    var failedPage by remember(messageSession) { mutableStateOf<Int?>(null) }
    var generation by remember(messageSession) { mutableIntStateOf(0) }

    /** 刷新可以替换在途的旧分页，续页失败保留时间线和游标。 */
    suspend fun loadPage(first: Boolean) {
        val owner = messageSession ?: return
        val page = if (first) 1 else nextPage
        if (first) {
            generation += 1
            isLoading = true
            isLoadingMore = false
        } else {
            if (!hasMore || isLoading || isLoadingMore || failedPage == 1) return
            isLoadingMore = true
        }
        val requestGeneration = generation
        failedPage = null
        try {
            val received = repository.fetchMessages(page, pageSize, owner)
            if (generation != requestGeneration || !repository.isNotificationSyncSessionCurrent(owner)) return
            if (received == null) {
                failedPage = page
                return
            }
            if (first) {
                messages = received.distinctBy { it.id to it.date }
            } else {
                val seen = messages.mapTo(mutableSetOf()) { it.id to it.date }
                messages = messages + received.filter { seen.add(it.id to it.date) }
            }
            nextPage = page + 1
            hasMore = received.size >= pageSize
        } finally {
            if (generation == requestGeneration) {
                if (first) isLoading = false else isLoadingMore = false
            }
        }
    }

    LaunchedEffect(messageSession) { loadPage(first = true) }
    val paginationAction = when (failedPage) {
        1 -> "刷新失败，重试"
        null -> "查看更早消息"
        else -> "读取失败，重试"
    }

    ExpressiveTintedScaffold(
        title = "消息中心",
        onBack = onBack,
        headerExtra = {
            ExpressivePillTabRow(
                tabs = categories,
                selectedIndex = pagerState.currentPage.coerceIn(0, (categories.size - 1).coerceAtLeast(0)),
                onSelect = { idx -> scope.launch { pagerState.animateScrollToPage(idx) } },
                scrollable = true,
                onTintedHeader = true,
            )
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Spacer(Modifier.height(10.dp))
            HorizontalPager(
                state = pagerState,
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) { pageIdx ->
                val cat = categories.getOrElse(pageIdx) { "全部" }
                val filtered = remember(messages, cat, resourceSearchEnabled) {
                    val allowed = messages.filter { item -> resourceSearchEnabled ||
                        listOf("站点", "资源", "下载").none { it in item.category } }
                    if (cat == "全部") allowed else allowed.filter { it.category.contains(cat) }
                }
                PullToRefreshBox(
                    isRefreshing = isLoading && messages.isNotEmpty(),
                    onRefresh = { scope.launch { loadPage(first = true) } },
                    modifier = Modifier.fillMaxSize(),
                ) {
                    if (isLoading && messages.isEmpty()) {
                        NativeCardListSkeleton(
                            style = SkeletonCardStyle.MessageCard,
                            count = 4,
                            columns = AdaptiveDeviceLayout.cardGridColumns(),
                            contentPadding = PaddingValues(start = margin, end = margin, top = 8.dp, bottom = bottomOverlayInset + 28.dp),
                        )
                    } else if (filtered.isEmpty()) {
                        Box(modifier = Modifier.fillMaxSize().padding(horizontal = margin), contentAlignment = Alignment.Center) {
                            CinematicPanel(padding = 24.dp) {
                                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                    Icon(Icons.Outlined.Notifications, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(34.dp))
                                    val emptyTitle = when {
                                        failedPage == 1 -> "暂时无法载入消息中心"
                                        hasMore -> "已载入的消息中暂无匹配"
                                        else -> "暂无「$cat」通知消息"
                                    }
                                    Text(emptyTitle, color = colors.textSecondary, fontSize = 14.sp)
                                    if (isLoadingMore) {
                                        CircularProgressIndicator(Modifier.size(24.dp))
                                    } else if (!isLoading && (hasMore || failedPage != null)) {
                                        TextButton(onClick = { scope.launch { loadPage(first = failedPage == 1) } }) {
                                            Text(paginationAction)
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(cardCols),
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(start = margin, end = margin, top = 8.dp, bottom = bottomOverlayInset + 28.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            gridItemsIndexed(filtered, key = { idx, item -> "${item.id}_$idx" }) { _, msg ->
                                CinematicPanel(padding = 13.dp, cornerRadius = 20.dp) {
                                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                        // 1:1 复刻 iOS `NativeMessagesPage`: 媒体配图置顶呈现，宽屏双列网格避免细条裁切
                                        if (!msg.image.isNullOrBlank()) {
                                            AsyncImage(
                                                model = msg.image,
                                                contentDescription = msg.title,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .height(if (cardCols >= 2) 144.dp else 156.dp)
                                                    .clip(RoundedCornerShape(12.dp))
                                                    .background(colors.chipFill)
                                                    .border(0.6.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(12.dp)),
                                            )
                                        }
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            NativeAdaptiveBadge(msg.category.ifBlank { "系统" }, tint = colors.accent)
                                            if (msg.date.isNotBlank()) {
                                                Text(
                                                    text = msg.date,
                                                    color = colors.textMuted,
                                                    fontSize = 11.sp,
                                                    fontFamily = FontFamily.Monospace,
                                                )
                                            }
                                        }
                                        if (msg.title.isNotBlank()) {
                                            Text(
                                                text = msg.title,
                                                color = colors.textPrimary,
                                                fontSize = 15.sp,
                                                fontWeight = FontWeight.Bold,
                                            )
                                        }
                                        if (msg.text.isNotBlank()) {
                                            Text(
                                                text = msg.text.trim(),
                                                color = colors.textSecondary,
                                                fontSize = 13.sp,
                                                lineHeight = 19.sp,
                                            )
                                        }
                                    }
                                }
                            }
                            if (hasMore || failedPage != null) {
                                item(span = { GridItemSpan(maxLineSpan) }) {
                                    val isSelected = pageIdx == pagerState.settledPage
                                    LaunchedEffect(nextPage, isSelected, isLoading) {
                                        if (isSelected && failedPage == null) loadPage(first = false)
                                    }
                                    if (isLoadingMore) {
                                        NativeCardListSkeleton(
                                            style = SkeletonCardStyle.MessageCard,
                                            count = cardCols,
                                            columns = cardCols,
                                            contentPadding = PaddingValues(0.dp),
                                            scrollable = false,
                                        )
                                    } else if (!isLoading) {
                                        Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                            TextButton(onClick = { scope.launch { loadPage(first = failedPage == 1) } }) {
                                                Text(paginationAction)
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
}

@Composable
private fun StatGridCard(
    count: String,
    label: String,
    delta: String,
    icon: ImageVector,
    tint: Color,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(padding = 16.dp, modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.Top) {
                Column {
                    Text(count, color = colors.textPrimary, fontSize = 26.sp, fontWeight = FontWeight.Bold)
                    Text(label, color = colors.textSecondary, fontSize = 13.sp)
                }
                Box(
                    modifier = Modifier.size(38.dp).clip(CircleShape).background(tint.copy(alpha = 0.18f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
                }
            }
            if (delta.endsWith("+0")) {
                Text(
                    text = "本月无新增",
                    color = colors.textMuted,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.padding(vertical = 3.dp),
                )
            } else {
                NativeAdaptiveBadge(delta, tint = tint)
            }
        }
    }
}

/** 下载器单向速率卡；可独立显示失败、陈旧提示与最后成功时间。 */
@Composable
private fun SpeedSubBox(
    reading: DashboardResourceReading,
    label: String,
    icon: ImageVector,
    tint: Color,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(16.dp))
            .background(colors.chipFill)
            .border(0.6.dp, colors.chipBorder, RoundedCornerShape(16.dp))
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier.size(30.dp).clip(CircleShape).background(tint),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(18.dp))
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(dashboardDownloaderSpeedLabel(reading.value), color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
            Text(label, color = colors.textMuted, fontSize = 11.sp)
            if (reading.failed || reading.stale) {
                Text(if (reading.failed) "更新失败" else "数据待更新", color = colors.warning, fontSize = 10.sp)
            }
        }
    }
}

/** 单类词表的说明、输入框占位与格式示例元数据（随切换词表类型动态切换）。 */
private data class WordCategoryMeta(
    val key: String,
    val title: String,
    val description: String,
    val placeholder: String,
    val inlineHint: String,
    val guideTitle: String,
    val guideExamples: List<String>,
    val guideNote: String,
)

private fun resolveModuleLogoKind(mod: SystemModuleStatusDto): Pair<String, String>? {
    val probe = "${mod.id} ${mod.name} ${mod.moduleType} ${mod.subType}".lowercase()
    return when {
        listOf("themoviedb", "tmdb", "douban", "豆瓣", "bangumi", "musicbrainz").any { probe.contains(it) } ->
            "datasource" to probe
        listOf("qbittorrent", "transmission", "rtorrent", "downloader").any { probe.contains(it) } ->
            "downloader" to probe
        listOf("emby", "jellyfin", "plex", "trimemedia", "飞牛", "ugreen", "绿联", "zspace", "极空间", "mediaserver").any { probe.contains(it) } ->
            "mediaserver" to probe
        listOf("wechat", "微信", "telegram", "feishu", "飞书", "slack", "discord", "dingtalk", "钉钉", "vocechat", "synology", "clawbot", "qq", "webpush").any { probe.contains(it) } ->
            "notification" to probe
        listOf("u115", "115", "alipan", "阿里云", "rclone", "smb", "storage", "本地").any { probe.contains(it) } ->
            "storage" to probe
        else -> null
    }
}

/**
 * 捷径与系统诊断中心页面（统一采用 `ExpressiveTintedScaffold` + `ExpressivePillTabRow`）：
 * 全量接入 MoviePilot V3 真实后端接口：
 * - `健康检查`：`GET /api/v1/module/modulelist` + `GET /api/v1/module/moduletest/{id}`；
 * - `名称识别`：`GET /api/v1/media/recognize?title=...`（支持副标题、一键执行与跳转影视详情）；
 * - `网络测试`：`GET /api/v1/system/nettest/targets` + `GET /api/v1/system/nettest?target_id=...`（对齐 iOS）；
 * - `实时日志`：`GET /api/v1/system/logging`（支持日志级别胶囊过滤、关键字检索与手动刷新）；
 * - `定时服务`：`GET /api/v1/dashboard/schedule` + `/api/v1/system/runscheduler`；
 * - `词表`：5 类识别/屏蔽/剧集规则词表读取与保存。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun ShortcutsDiagnosticsScreen(
    repository: MoviePilotRepository,
    initialTab: String = "词表",
    onBack: () -> Unit,
    onOpenMedia: (MediaCardItem) -> Unit = {},
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    val strings = rememberMoviePilotStrings()
    val validTools = remember { listOf("健康检查", "名称识别", "网络测试", "实时日志", "定时服务", "词表") }
    val normalizedInitialTool = remember(initialTab) {
        when (initialTab) {
            "系统检查", "健康检查" -> "健康检查"
            "词表管理", "词表", "词表与识别" -> "词表"
            "识别规则", "识别与规则", "识别测试", "名称识别" -> "名称识别"
            else -> if (initialTab in validTools) initialTab else "健康检查"
        }
    }
    val isWordsAndRecognitionWorkspace = normalizedInitialTool == "词表" || normalizedInitialTool == "名称识别"
    var activeTool by remember(normalizedInitialTool) { mutableStateOf(normalizedInitialTool) }
    val displayTitle = when {
        isWordsAndRecognitionWorkspace -> strings.text("词表与识别")
        activeTool == "健康检查" -> strings.text("系统检查")
        activeTool == "词表" -> strings.text("词表管理")
        else -> strings.text(activeTool)
    }
    val clipboardManager = LocalClipboardManager.current
    var services by remember { mutableStateOf<List<ScheduledServiceDto>>(emptyList()) }
    var isLoadingServices by remember { mutableStateOf(false) }
    val triggeringJobIds = remember { mutableStateMapOf<String, Boolean>() }
    var liveLogs by remember { mutableStateOf<List<String>>(emptyList()) }
    var logLevelFilter by remember { mutableStateOf("全部") }
    var logKeyword by remember { mutableStateOf("") }
    var isRefreshingLogs by remember { mutableStateOf(false) }
    var logFollowEnabled by remember { mutableStateOf(true) }
    val logListState = rememberLazyListState()

    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    // 健康检查真实状态
    var systemModules by remember { mutableStateOf<List<SystemModuleStatusDto>>(emptyList()) }
    val visibleSystemModules = systemModules.filter {
        resourceSearchEnabled || !com.moviepilot.rustbridge.isResourceHealthModule(it.id, it.moduleType)
    }
    var isLoadingModules by remember { mutableStateOf(false) }
    var isTestingAllModules by remember { mutableStateOf(false) }
    var hasAutoTestedModules by remember { mutableStateOf(false) }
    var healthStatusFilter by remember { mutableStateOf("全部") }
    val testingModuleIds = remember { mutableStateMapOf<String, Boolean>() }

    // 名称识别与过滤规则测试真实状态
    var recognizeSubMode by remember { mutableStateOf("名称识别") }
    var recognizeTitle by remember { mutableStateOf("") }
    var recognizeSubtitle by remember { mutableStateOf("") }
    var recognizeCustomWords by remember { mutableStateOf("") }
    var isRecognizing by remember { mutableStateOf(false) }
    var recognizeResult by remember { mutableStateOf<RecognizeResultDto?>(null) }
    var recognizeError by remember { mutableStateOf<String?>(null) }
    var ruleGroups by remember { mutableStateOf<List<FilterRuleGroupDto>>(emptyList()) }
    var isLoadingRuleGroups by remember { mutableStateOf(false) }
    var selectedRuleGroupName by remember { mutableStateOf("") }
    var ruleTestResult by remember { mutableStateOf<RuleTestResultDto?>(null) }
    var ruleTestError by remember { mutableStateOf<String?>(null) }
    var isRunningRuleTest by remember { mutableStateOf(false) }

    // 网络测试真实状态（严格对齐 iOS `nettestContent`：拉取服务端目标清单并逐项测速）
    var netTargets by remember { mutableStateOf<List<NetTestTargetDto>>(emptyList()) }
    var isLoadingNetTargets by remember { mutableStateOf(false) }
    var isTestingAllNet by remember { mutableStateOf(false) }
    var testingNetTargetId by remember { mutableStateOf<String?>(null) }
    val netResults = remember { mutableStateMapOf<String, NetTestResultDto>() }

    var activeWordTab by remember { mutableStateOf("识别词") }
    val wordDrafts = remember { mutableStateMapOf<String, String>() }
    var wordEditorText by remember { mutableStateOf("") }
    var episodeRules by remember { mutableStateOf<List<EpisodeFormatRuleDto>>(emptyList()) }
    var hasLoadedEpisodeRules by remember { mutableStateOf(false) }
    var editingEpisodeRuleIndex by remember { mutableStateOf<Int?>(null) }
    var editingEpisodeRuleDraft by remember { mutableStateOf<EpisodeFormatRuleDto?>(null) }
    var isSavingWords by remember { mutableStateOf(false) }
    var isLoadingWords by remember { mutableStateOf(false) }
    var guideExpanded by remember { mutableStateOf(false) }
    var saveMsg by remember { mutableStateOf<String?>(null) }

    val wordMetas = remember {
        linkedMapOf(
            "识别词" to WordCategoryMeta(
                key = "CustomIdentifiers",
                title = "自定义识别词",
                description = "添加规则对种子名或文件名进行预处理，以校正媒体识别结果。",
                placeholder = "每行输入一组识别规则",
                inlineHint = "支持正则表达式，特殊字符需要 \\ 转义，一行为一组",
                guideTitle = "支持的配置格式（注意空格）：",
                guideExamples = listOf(
                    "屏蔽词",
                    "被替换词 => 替换词",
                    "前定位词 <> 后定位词 >> 集偏移量 (EP)",
                    "被替换词 => 替换词 && 前定位词 <> 后定位词 >> 集偏移量 (EP)",
                ),
                guideNote = "替换词支持 {[tmdbid/doubanid/bangumiid/anilistid=xxx;type=movie/tv;g=xxx;s=xxx;e=xxx]} 直接指定媒体 ID 识别。",
            ),
            "制作组" to WordCategoryMeta(
                key = "CustomReleaseGroups",
                title = "自定义制作组 / 字幕组",
                description = "添加系统无法自动识别的制作组或字幕组名称，方便过滤与重命名。",
                placeholder = "每行输入一个制作组或字幕组名称",
                inlineHint = "支持正则表达式，特殊字符需要 \\ 转义，一行代表一个制作组/字幕组",
                guideTitle = "配置示例：",
                guideExamples = listOf(
                    "ANi",
                    "LoliHouse",
                    "KitaujiSub",
                    "Nekomoe\\s*kissaten",
                ),
                guideNote = "匹配成功后将作为资源制作组字段写入元数据，并可用于优先级规则组过滤。",
            ),
            "占位符" to WordCategoryMeta(
                key = "Customization",
                title = "自定义占位符",
                description = "添加自定义占位符识别正则，可在重命名模板中通过 {customization} 引用匹配文本。",
                placeholder = "每行输入一个占位符识别正则",
                inlineHint = "支持正则表达式，特殊字符需要 \\ 转义，多个匹配对象请换行分隔",
                guideTitle = "配置示例：",
                guideExamples = listOf(
                    "简日内嵌",
                    "繁日双语",
                    "60fps",
                    "HQ&Hi10P",
                ),
                guideNote = "支持使用 & 连接多个子模式（同时匹配时按顺序拼接），未匹配时 {customization} 自动留空。",
            ),
            "屏蔽词" to WordCategoryMeta(
                key = "TransferExcludeWords",
                title = "文件整理屏蔽词",
                description = "目录名或文件名中包含屏蔽词时跳过整理，避免样片、花絮或广告文件入库。",
                placeholder = "每行输入一个文件整理屏蔽词",
                inlineHint = "支持正则表达式，特殊字符需要 \\ 转义，一行代表一个屏蔽词",
                guideTitle = "常见屏蔽示例：",
                guideExamples = listOf(
                    "Sample",
                    "Trailer",
                    "NCOP|NCED",
                    "宣传片|花絮",
                ),
                guideNote = "仅作用于文件整理入库流程，不影响站点资源搜索与下载器接管。",
            ),
            "剧集规则" to WordCategoryMeta(
                key = "EpisodeFormatRuleTable",
                title = "自定义剧集识别规则",
                description = "当剧集命名特殊导致季/集号识别失败时，通过正则捕获组显式提取季号与集号。",
                placeholder = "每行输入一条剧集识别正则规则",
                inlineHint = "使用命名捕获组 (?P<ep>\\d+) 提取集数，一行一条规则，按顺序匹配",
                guideTitle = "正则捕获格式示例：",
                guideExamples = listOf(
                    "第(?P<ep>\\d+)话",
                    "EP(?P<ep>\\d{1,3})",
                    "S(?P<season>\\d+)E(?P<ep>\\d+)",
                ),
                guideNote = "修改后点击右上角「保存」即刻生效，可用于番剧、纪录片等特殊集号命名。",
            ),
        )
    }
    val wordTabLabels = remember(wordMetas) { wordMetas.keys.toList() }
    val currentWordMeta = wordMetas[activeWordTab] ?: wordMetas.values.first()

    /** 保留上次诊断内容并展示加载失败，取消旧请求时正常传递取消信号。 */
    suspend fun reloadSystemModules() {
        isLoadingModules = true
        try {
            systemModules = repository.fetchSystemModules()
        } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: Exception) {
            snackbar?.showSnackbar(error.message ?: "加载系统模块失败")
        } finally {
            isLoadingModules = false
        }
    }

    /** 开关变化后跳过已隐藏的模块，不再对旧列表条目发起请求。 */
    suspend fun testSingleModule(moduleId: String) {
        val module = systemModules.firstOrNull { it.id == moduleId } ?: return
        if (!repository.resourceSearchEnabled.value && com.moviepilot.rustbridge.isResourceHealthModule(module.id, module.moduleType)) return
        testingModuleIds[moduleId] = true
        val (ok, msg) = repository.testSystemModule(moduleId)
        systemModules = systemModules.map { m ->
            if (m.id == moduleId) m.copy(ok = ok, message = msg) else m
        }
        testingModuleIds.remove(moduleId)
    }

    suspend fun runSingleNetTest(target: NetTestTargetDto) {
        testingNetTargetId = target.id
        try {
            netResults[target.id] = repository.runNetworkTestTarget(target)
        } finally {
            if (testingNetTargetId == target.id) {
                testingNetTargetId = null
            }
        }
    }

    suspend fun runAllNetTests(targets: List<NetTestTargetDto> = netTargets) {
        if (isTestingAllNet || targets.isEmpty()) return
        isTestingAllNet = true
        netResults.clear()
        try {
            targets.forEach { target -> runSingleNetTest(target) }
        } finally {
            isTestingAllNet = false
            testingNetTargetId = null
        }
    }

    LaunchedEffect(activeTool) {
        when (activeTool) {
            "健康检查" -> {
                if (visibleSystemModules.isEmpty()) {
                    isLoadingModules = true
                    reloadSystemModules()
                    isLoadingModules = false
                }
                if (!hasAutoTestedModules && visibleSystemModules.isNotEmpty() && !isTestingAllModules) {
                    hasAutoTestedModules = true
                    isTestingAllModules = true
                    try {
                        visibleSystemModules.forEach { mod -> testSingleModule(mod.id) }
                    } finally {
                        isTestingAllModules = false
                    }
                }
            }
            "定时服务" -> {
                if (services.isEmpty()) isLoadingServices = true
                services = repository.fetchScheduledServices()
                isLoadingServices = false
            }
            "网络测试" -> {
                if (netTargets.isEmpty()) {
                    isLoadingNetTargets = true
                    val loaded = try {
                        repository.fetchNetworkTestTargets()
                    } catch (error: kotlinx.coroutines.CancellationException) {
                        throw error
                    } catch (error: Exception) {
                        snackbar?.showSnackbar(error.message ?: "暂时无法载入网络测试目标")
                        emptyList()
                    } finally {
                        isLoadingNetTargets = false
                    }
                    netTargets = loaded
                    if (loaded.isNotEmpty() && netResults.isEmpty()) {
                        runAllNetTests(loaded)
                    }
                }
            }
            "实时日志" -> {
                isRefreshingLogs = true
                liveLogs = repository.fetchSystemLogs(150)
                isRefreshingLogs = false
            }
        }
    }
    LaunchedEffect(activeTool, recognizeSubMode) {
        if (activeTool == "名称识别" && recognizeSubMode == "过滤规则测试" && ruleGroups.isEmpty() && !isLoadingRuleGroups) {
            isLoadingRuleGroups = true
            val loaded = runCatching { repository.fetchSubscriptionRuleOptions().orEmpty() }.getOrDefault(emptyList())
            ruleGroups = loaded
            if (selectedRuleGroupName.isBlank() && loaded.isNotEmpty()) {
                selectedRuleGroupName = loaded.first().name
            }
            isLoadingRuleGroups = false
        }
    }
    // 实时日志 3.5s 轮询（仅在「实时日志」且开启「跟随中」时生效）
    LaunchedEffect(activeTool, logFollowEnabled) {
        if (activeTool == "实时日志" && logFollowEnabled) {
            while (true) {
                delay(3_500L)
                val latest = repository.fetchSystemLogs(150)
                if (latest.isNotEmpty()) {
                    liveLogs = latest
                }
            }
        }
    }
    // 用户手动向下翻看历史日志时自动暂停「跟随中」，避免阅读被打断
    LaunchedEffect(activeTool, logListState) {
        if (activeTool == "实时日志") {
            snapshotFlow { logListState.isScrollInProgress to logListState.firstVisibleItemIndex }
                .collect { (scrolling, firstVisible) ->
                    if (scrolling && firstVisible > 1 && logFollowEnabled) {
                        logFollowEnabled = false
                    }
                }
        }
    }
    LaunchedEffect(activeWordTab, activeTool) {
        if (activeTool == "词表") {
            if (currentWordMeta.key == "EpisodeFormatRuleTable") {
                if (!hasLoadedEpisodeRules) {
                    isLoadingWords = true
                    episodeRules = repository.fetchEpisodeFormatRules()
                    hasLoadedEpisodeRules = true
                    isLoadingWords = false
                }
            } else {
                val cached = wordDrafts[activeWordTab]
                if (cached != null) {
                    wordEditorText = cached
                    isLoadingWords = false
                } else {
                    isLoadingWords = true
                    val list = repository.fetchCustomWordList(currentWordMeta.key)
                    val joined = list.joinToString("\n")
                    wordDrafts[activeWordTab] = joined
                    wordEditorText = joined
                    isLoadingWords = false
                }
            }
        }
    }

    val filteredLogs = remember(liveLogs, logLevelFilter, logKeyword) {
        liveLogs.filter { line ->
            val levelOk = when (logLevelFilter) {
                "ERROR" -> line.contains("ERROR", ignoreCase = true) || line.contains("CRITICAL", ignoreCase = true)
                "WARNING" -> line.contains("WARN", ignoreCase = true)
                "INFO" -> line.contains("INFO", ignoreCase = true)
                "DEBUG" -> line.contains("DEBUG", ignoreCase = true)
                else -> true
            }
            val kwOk = logKeyword.isBlank() || line.contains(logKeyword.trim(), ignoreCase = true)
            levelOk && kwOk
        }
    }

    ExpressiveTintedScaffold(
        title = displayTitle,
        onBack = onBack,
        actions = when (activeTool) {
            "词表" -> {
                {
                    Surface(
                        onClick = {
                            if (isSavingWords) return@Surface
                            scope.launch {
                                isSavingWords = true
                                try {
                                    if (currentWordMeta.key == "EpisodeFormatRuleTable") {
                                        val ok = repository.saveEpisodeFormatRules(episodeRules)
                                        saveMsg = if (ok) {
                                            "已保存「$activeWordTab」(${episodeRules.size} 条结构化规则)"
                                        } else {
                                            "保存失败，请重试"
                                        }
                                    } else {
                                        val lines = wordEditorText.lines().map { it.trim() }.filter { it.isNotBlank() }
                                        val body = JsonArray(lines.map { JsonPrimitive(it) }).toString()
                                        val ok = repository.saveSettingValue(currentWordMeta.key, body)
                                        saveMsg = if (ok) "已保存「$activeWordTab」(${lines.size} 条)" else "保存失败，请重试"
                                    }
                                } finally {
                                    isSavingWords = false
                                }
                            }
                        },
                        shape = CircleShape,
                        color = colors.accent,
                        contentColor = colors.primaryButtonFg,
                    ) {
                        Text(
                            if (isSavingWords) "保存中…" else "保存",
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 9.dp),
                        )
                    }
                }
            }
            "健康检查" -> {
                {
                    Surface(
                        onClick = {
                            if (!isTestingAllModules && visibleSystemModules.isNotEmpty()) {
                                scope.launch {
                                    isTestingAllModules = true
                                    visibleSystemModules.forEach { mod -> testSingleModule(mod.id) }
                                    isTestingAllModules = false
                                }
                            }
                        },
                        shape = CircleShape,
                        color = colors.accent,
                        contentColor = colors.primaryButtonFg,
                    ) {
                        Text(
                            if (isTestingAllModules) "检测中…" else "全部自检",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                        )
                    }
                }
            }
            "名称识别" -> if (recognizeTitle.isNotBlank() || recognizeSubtitle.isNotBlank() || recognizeCustomWords.isNotBlank() || recognizeResult != null || recognizeError != null || ruleTestResult != null || ruleTestError != null) {
                {
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Refresh,
                        contentDescription = strings.text("清空"),
                        onClick = {
                            recognizeTitle = ""
                            recognizeSubtitle = ""
                            recognizeCustomWords = ""
                            recognizeResult = null
                            recognizeError = null
                            ruleTestResult = null
                            ruleTestError = null
                        },
                    )
                }
            } else {
                null
            }
            "实时日志" -> {
                {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        NativeAdaptivePill(
                            title = if (logFollowEnabled) "跟随中" else "已暂停",
                            selected = logFollowEnabled,
                            icon = if (logFollowEnabled) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                            onClick = {
                                val next = !logFollowEnabled
                                logFollowEnabled = next
                                if (next) {
                                    scope.launch {
                                        liveLogs = repository.fetchSystemLogs(150)
                                        logListState.animateScrollToItem(0)
                                    }
                                }
                            },
                        )
                        Surface(
                            onClick = {
                                if (filteredLogs.isNotEmpty()) {
                                    clipboardManager.setText(AnnotatedString(filteredLogs.joinToString("\n")))
                                    scope.launch {
                                        snackbar?.showSnackbar("已复制 ${filteredLogs.size} 条日志")
                                    }
                                }
                            },
                            shape = CircleShape,
                            color = colors.chipFill,
                            contentColor = colors.textPrimary,
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.ContentCopy,
                                    contentDescription = "复制日志",
                                    modifier = Modifier.size(15.dp),
                                )
                                Text("复制", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
            }
            "网络测试" -> {
                {
                    Surface(
                        onClick = {
                            if (!isTestingAllNet && !isLoadingNetTargets) {
                                scope.launch {
                                    if (netTargets.isEmpty()) {
                                        isLoadingNetTargets = true
                                        netTargets = runCatching { repository.fetchNetworkTestTargets() }.getOrDefault(emptyList())
                                        isLoadingNetTargets = false
                                    }
                                    runAllNetTests(netTargets)
                                }
                            }
                        },
                        shape = CircleShape,
                        color = colors.accent,
                        contentColor = colors.primaryButtonFg,
                    ) {
                        Text(
                            if (isTestingAllNet) "测速中…" else "全部测速",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                        )
                    }
                }
            }
            else -> null
        },
        headerExtra = when {
            isWordsAndRecognitionWorkspace -> {
                {
                    ExpressivePillTabRow(
                        tabs = listOf(strings.text("词表规则"), strings.text("识别测试")),
                        selectedIndex = if (activeTool == "名称识别") 1 else 0,
                        onSelect = { idx ->
                            activeTool = if (idx == 1) "名称识别" else "词表"
                            saveMsg = null
                        },
                        onTintedHeader = true,
                    )
                }
            }
            activeTool == "词表" -> {
                {
                    val wIdx = wordTabLabels.indexOf(activeWordTab).coerceAtLeast(0)
                    ExpressivePillTabRow(
                        tabs = wordTabLabels,
                        selectedIndex = wIdx,
                        onSelect = { idx ->
                            activeWordTab = wordTabLabels[idx]
                            saveMsg = null
                        },
                        scrollable = true,
                        onTintedHeader = true,
                    )
                }
            }
            else -> null
        },
    ) {
        Column(modifier = Modifier.fillMaxSize().imePadding()) {
            saveMsg?.let {
                Text(it, color = colors.success, fontSize = 12.sp, modifier = Modifier.padding(horizontal = margin, vertical = 8.dp))
            }

            if (activeTool == "实时日志") {
                PullToRefreshBox(
                    isRefreshing = isRefreshingLogs && liveLogs.isNotEmpty(),
                    onRefresh = {
                        scope.launch {
                            isRefreshingLogs = true
                            liveLogs = repository.fetchSystemLogs(150)
                            isRefreshingLogs = false
                        }
                    },
                    modifier = Modifier.weight(1f),
                ) {
                    SelectionContainer {
                        LazyColumn(
                            state = logListState,
                            contentPadding = PaddingValues(
                                start = margin,
                                end = margin,
                                top = 14.dp,
                                bottom = bottomOverlayInset + 28.dp,
                            ),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier.fillMaxSize(),
                        ) {
                            item(key = "live_log_filter_bar") {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        val levels = listOf("全部", "INFO", "WARNING", "ERROR", "DEBUG")
                                        items(levels) { lv ->
                                            NativeAdaptivePill(
                                                title = lv,
                                                selected = logLevelFilter == lv,
                                                onClick = { logLevelFilter = lv },
                                            )
                                        }
                                    }
                                    NativeFormSearchBar(
                                        value = logKeyword,
                                        onValueChange = { logKeyword = it },
                                        placeholder = "过滤日志关键字（模块名 / 异常信息）",
                                    )
                                }
                            }
                            if (isRefreshingLogs && liveLogs.isEmpty()) {
                                item(key = "logs_skeleton") {
                                    NativeCardListSkeleton(
                                        style = SkeletonCardStyle.LogLines,
                                        count = 8,
                                        contentPadding = PaddingValues(0.dp),
                                        scrollable = false,
                                    )
                                }
                            } else if (filteredLogs.isEmpty()) {
                                item {
                                    CinematicPanel(padding = 18.dp, showsShadow = false) {
                                        Text(
                                            text = if (liveLogs.isEmpty()) "暂无服务端实时日志输出" else "当前筛选条件下无匹配日志",
                                            color = colors.textSecondary,
                                            fontSize = 13.sp,
                                        )
                                    }
                                }
                            } else {
                                itemsIndexed(filteredLogs) { idx, line ->
                                    val parsed = remember(line) { parseStructuredLogLine(line) }
                                    val levelTint = when (parsed.level) {
                                        "ERROR", "CRITICAL" -> colors.danger
                                        "WARNING", "WARN" -> colors.warning
                                        "DEBUG" -> colors.textMuted
                                        "INFO" -> colors.info
                                        else -> colors.textSecondary
                                    }
                                    CinematicPanel(padding = 11.dp, showsShadow = false) {
                                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                            if (parsed.level.isNotBlank() || parsed.timestamp.isNotBlank() || parsed.module.isNotBlank()) {
                                                FlowRow(
                                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                                ) {
                                                    if (parsed.level.isNotBlank()) {
                                                        NativeAdaptiveBadge(parsed.level, tint = levelTint)
                                                    }
                                                    if (parsed.module.isNotBlank()) {
                                                        NativeAdaptiveBadge(parsed.module, tint = colors.accent)
                                                    }
                                                    if (parsed.timestamp.isNotBlank()) {
                                                        NativeAdaptiveBadge(parsed.timestamp, tint = colors.textMuted)
                                                    }
                                                }
                                            }
                                            Text(
                                                text = parsed.message,
                                                color = if (parsed.level in setOf("ERROR", "CRITICAL", "WARNING", "WARN")) levelTint else colors.textPrimary,
                                                fontSize = 11.5.sp,
                                                lineHeight = 16.sp,
                                                fontFamily = FontFamily.Monospace,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
            LazyColumn(
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 14.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.weight(1f),
            ) {
                when (activeTool) {
                    "词表" -> {
                        if (isWordsAndRecognitionWorkspace) {
                            item(key = "word_category_chips") {
                                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    items(wordTabLabels) { tabLabel ->
                                        NativeAdaptivePill(
                                            title = tabLabel,
                                            selected = activeWordTab == tabLabel,
                                            onClick = {
                                                activeWordTab = tabLabel
                                                guideExpanded = false
                                                saveMsg = null
                                            },
                                        )
                                    }
                                }
                            }
                        }
                        if (currentWordMeta.key == "EpisodeFormatRuleTable") {
                            if (isLoadingWords && !hasLoadedEpisodeRules) {
                                item(key = "episode_rules_skeleton") {
                                    NativeCardListSkeleton(
                                        style = SkeletonCardStyle.FormPanel,
                                        count = 3,
                                        contentPadding = PaddingValues(0.dp),
                                        scrollable = false,
                                    )
                                }
                            } else {
                                item(key = "episode_rules_header") {
                                    CinematicPanel(padding = 14.dp, showsShadow = false) {
                                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Text(
                                                    currentWordMeta.title,
                                                    color = colors.textPrimary,
                                                    fontSize = 16.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    modifier = Modifier.weight(1f),
                                                )
                                                Row(
                                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                    verticalAlignment = Alignment.CenterVertically,
                                                ) {
                                                    NativeAdaptiveBadge("${episodeRules.size} 条", tint = colors.info)
                                                    NativeAdaptivePill(
                                                        title = "新增规则",
                                                        selected = true,
                                                        icon = Icons.Rounded.Add,
                                                        onClick = {
                                                            val nextOrder = (episodeRules.maxOfOrNull { it.order } ?: 0) + 1
                                                            editingEpisodeRuleIndex = null
                                                            editingEpisodeRuleDraft = EpisodeFormatRuleDto(
                                                                name = "",
                                                                enabled = true,
                                                                order = nextOrder,
                                                                pattern = "",
                                                                minFileSizeMb = 0.0,
                                                            )
                                                        },
                                                    )
                                                }
                                            }
                                            Text(
                                                "结构化管理剧集识别规则表（含优先级、最小大小与启停开关），修改后点击右上角「保存」生效。",
                                                color = colors.textSecondary,
                                                fontSize = 12.sp,
                                            )
                                        }
                                    }
                                }
                                if (episodeRules.isEmpty()) {
                                    item(key = "episode_rules_empty") {
                                        CinematicPanel(padding = 18.dp, showsShadow = false) {
                                            Text(
                                                "暂无自定义剧集识别规则，可点击上方「新增规则」创建。",
                                                color = colors.textSecondary,
                                                fontSize = 13.sp,
                                            )
                                        }
                                    }
                                } else {
                                    itemsIndexed(episodeRules, key = { idx, r -> "${idx}_${r.name}_${r.order}" }) { idx, rule ->
                                        CinematicPanel(
                                            padding = 14.dp,
                                            modifier = Modifier
                                                .clip(RoundedCornerShape(20.dp))
                                                .clickable {
                                                    editingEpisodeRuleIndex = idx
                                                    editingEpisodeRuleDraft = rule
                                                },
                                        ) {
                                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                                Row(
                                                    modifier = Modifier.fillMaxWidth(),
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                ) {
                                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                                        Row(
                                                            verticalAlignment = Alignment.CenterVertically,
                                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                        ) {
                                                            NativeAdaptiveBadge("#${rule.order}", tint = colors.accent)
                                                            Text(
                                                                text = rule.name.ifBlank { "未命名规则" },
                                                                color = colors.textPrimary,
                                                                fontSize = 15.sp,
                                                                fontWeight = FontWeight.SemiBold,
                                                                maxLines = 1,
                                                                overflow = TextOverflow.Ellipsis,
                                                                modifier = Modifier.weight(1f, fill = false),
                                                            )
                                                        }
                                                        val minMb = rule.minFileSizeMb
                                                        if (minMb != null && minMb > 0.0) {
                                                            val mbText = if (minMb == minMb.toLong().toDouble()) "${minMb.toLong()}" else String.format("%.1f", minMb)
                                                            Text(
                                                                "最小文件：$mbText MB",
                                                                color = colors.textMuted,
                                                                fontSize = 11.5.sp,
                                                            )
                                                        }
                                                    }
                                                    Switch(
                                                        checked = rule.enabled,
                                                        onCheckedChange = { checked ->
                                                            episodeRules = episodeRules.toMutableList().apply {
                                                                this[idx] = rule.copy(enabled = checked)
                                                            }
                                                            saveMsg = null
                                                        },
                                                        colors = SwitchDefaults.colors(
                                                            checkedTrackColor = colors.accent,
                                                            checkedThumbColor = colors.primaryButtonFg,
                                                        ),
                                                    )
                                                }
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .clip(RoundedCornerShape(10.dp))
                                                        .background(colors.chipFill)
                                                        .padding(horizontal = 10.dp, vertical = 8.dp),
                                                ) {
                                                    Text(
                                                        text = rule.pattern.ifBlank { "（空正则表达式）" },
                                                        color = colors.textPrimary,
                                                        fontSize = 12.sp,
                                                        fontFamily = FontFamily.Monospace,
                                                    )
                                                }
                                                Row(
                                                    modifier = Modifier.fillMaxWidth(),
                                                    horizontalArrangement = Arrangement.End,
                                                    verticalAlignment = Alignment.CenterVertically,
                                                ) {
                                                    TextButton(
                                                        onClick = {
                                                            editingEpisodeRuleIndex = idx
                                                            editingEpisodeRuleDraft = rule
                                                        },
                                                    ) {
                                                        Icon(Icons.Rounded.Edit, contentDescription = "编辑剧集规则", modifier = Modifier.size(16.dp))
                                                        Spacer(Modifier.width(4.dp))
                                                        Text("编辑", fontSize = 12.5.sp)
                                                    }
                                                    TextButton(
                                                        onClick = {
                                                            episodeRules = episodeRules.toMutableList().apply { removeAt(idx) }
                                                            saveMsg = null
                                                        },
                                                    ) {
                                                        Icon(Icons.Rounded.DeleteOutline, contentDescription = "删除剧集规则", tint = colors.danger, modifier = Modifier.size(16.dp))
                                                        Spacer(Modifier.width(4.dp))
                                                        Text("删除", color = colors.danger, fontSize = 12.5.sp)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        } else if (isLoadingWords && wordEditorText.isEmpty()) {
                            item(key = "word_skeleton_$activeWordTab") {
                                NativeCardListSkeleton(
                                    style = SkeletonCardStyle.FormPanel,
                                    count = 2,
                                    contentPadding = PaddingValues(0.dp),
                                    scrollable = false,
                                )
                            }
                        } else {
                        item(key = "word_editor_$activeWordTab") {
                            val lineCount = wordEditorText.lines().count { it.isNotBlank() }
                            NativeFormSection(footer = "ⓘ ${currentWordMeta.inlineHint}") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 4.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(currentWordMeta.title, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                        NativeAdaptiveBadge("$lineCount 条", tint = colors.info)
                                        if (isWordsAndRecognitionWorkspace) {
                                            NativeAdaptivePill(
                                                title = strings.text("去验证"),
                                                selected = false,
                                                icon = Icons.Rounded.Search,
                                                onClick = {
                                                    saveMsg = null
                                                    activeTool = "名称识别"
                                                },
                                            )
                                        }
                                    }
                                }
                                Text(
                                    currentWordMeta.description,
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                                )
                                NativeFormDivider()
                                NativeFormMultilineRow(
                                    label = "规则内容",
                                    value = wordEditorText,
                                    onValueChange = {
                                        wordEditorText = it
                                        wordDrafts[activeWordTab] = it
                                    },
                                    placeholder = currentWordMeta.placeholder,
                                    minLines = 6,
                                    maxLines = 14,
                                    monospace = true,
                                )
                            }
                        }
                        item(key = "word_guide_$activeWordTab") {
                            CinematicPanel(
                                padding = 14.dp,
                                showsShadow = false,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(18.dp))
                                    .clickable { guideExpanded = !guideExpanded },
                            ) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text("ⓘ ${currentWordMeta.guideTitle}", color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                        Text(
                                            text = if (guideExpanded) strings.text("收起") else strings.text("展开"),
                                            color = colors.accent,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                        )
                                    }
                                    if (guideExpanded) {
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(12.dp))
                                                .background(colors.chipFill)
                                                .padding(12.dp),
                                        ) {
                                            Text(
                                                text = currentWordMeta.guideExamples.joinToString("\n"),
                                                color = colors.textPrimary,
                                                fontSize = 12.sp,
                                                fontFamily = FontFamily.Monospace,
                                            )
                                        }
                                        Text(
                                            currentWordMeta.guideNote,
                                            color = colors.textSecondary,
                                            fontSize = 12.sp,
                                        )
                                    }
                                }
                            }
                        }
                        }
                    }

                    "定时服务" -> {
                        if (isLoadingServices && services.isEmpty()) {
                            item(key = "services_skeleton") {
                                NativeCardListSkeleton(
                                    style = SkeletonCardStyle.IconRow,
                                    count = 5,
                                    contentPadding = PaddingValues(0.dp),
                                    scrollable = false,
                                )
                            }
                        } else if (services.isEmpty()) {
                            item {
                                CinematicPanel(padding = 20.dp) {
                                    Text("暂无已注册的后台定时服务", color = colors.textSecondary, fontSize = 14.sp)
                                }
                            }
                        } else {
                            items(services, key = { it.id }) { svc ->
                                val isTriggering = triggeringJobIds[svc.id] == true
                                CinematicPanel(padding = 14.dp) {
                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(svc.name, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                            Text("${svc.provider} · 下次：${svc.nextRun.ifBlank { svc.status }}", color = colors.textMuted, fontSize = 12.sp)
                                        }
                                        NativeAdaptivePill(
                                            title = if (isTriggering) "执行中…" else "触发",
                                            selected = isTriggering,
                                            icon = if (isTriggering) null else Icons.Rounded.PlayArrow,
                                            onClick = {
                                                if (isTriggering) return@NativeAdaptivePill
                                                scope.launch {
                                                    triggeringJobIds[svc.id] = true
                                                    try {
                                                        val resp = repository.authedRequest(listOf("system", "runscheduler"), query = listOf("jobid" to svc.id)).getOrNull()
                                                        val ok = resp != null && resp.status in 200..299
                                                        saveMsg = if (ok) "已触发定时任务：${svc.name}" else "触发定时任务失败，请稍后重试"
                                                        if (ok) {
                                                            services = repository.fetchScheduledServices()
                                                        }
                                                    } finally {
                                                        triggeringJobIds.remove(svc.id)
                                                    }
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }

                    "健康检查" -> {
                        if (isLoadingModules && visibleSystemModules.isEmpty()) {
                            item(key = "modules_skeleton") {
                                NativeCardListSkeleton(
                                    style = SkeletonCardStyle.IconRow,
                                    count = 5,
                                    contentPadding = PaddingValues(0.dp),
                                    scrollable = false,
                                )
                            }
                        } else if (visibleSystemModules.isEmpty()) {
                            item {
                                CinematicPanel(padding = 20.dp) {
                                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Text("未获取到系统模块列表", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                        Text("请检查当前账号是否具备管理员权限，或点击下方重新拉取。", color = colors.textSecondary, fontSize = 13.sp)
                                        NativeAdaptivePill(
                                            title = "重新加载模块",
                                            selected = true,
                                            icon = Icons.Rounded.Refresh,
                                            onClick = {
                                                scope.launch {
                                                    isLoadingModules = true
                                                    reloadSystemModules()
                                                    isLoadingModules = false
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        } else {
                            val passCount = visibleSystemModules.count { it.ok == true }
                            val failCount = visibleSystemModules.count { it.ok == false }
                            val pendingCount = visibleSystemModules.count { it.ok == null }
                            val filteredModules = visibleSystemModules.filter { mod ->
                                when (healthStatusFilter) {
                                    "正常" -> mod.ok == true
                                    "异常" -> mod.ok == false
                                    "待检测" -> mod.ok == null
                                    else -> true
                                }
                            }
                            item(key = "health_summary_header") {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    CinematicPanel(padding = 14.dp, showsShadow = false) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                Text("共 ${visibleSystemModules.size} 个系统组件", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                                Text("进入自动巡检，可点击右上角「全部自检」或单项「检测」复查", color = colors.textMuted, fontSize = 12.sp)
                                            }
                                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                if (passCount > 0) NativeAdaptiveBadge("通过 $passCount", tint = colors.success)
                                                if (failCount > 0) NativeAdaptiveBadge("异常 $failCount", tint = colors.danger)
                                            }
                                        }
                                    }
                                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        val filters = listOf(
                                            "全部" to visibleSystemModules.size,
                                            "正常" to passCount,
                                            "异常" to failCount,
                                            "待检测" to pendingCount,
                                        )
                                        items(filters) { (label, count) ->
                                            NativeAdaptivePill(
                                                title = "$label ($count)",
                                                selected = healthStatusFilter == label,
                                                onClick = { healthStatusFilter = label },
                                            )
                                        }
                                    }
                                }
                            }
                            if (filteredModules.isEmpty()) {
                                item(key = "health_filtered_empty") {
                                    CinematicPanel(padding = 16.dp, showsShadow = false) {
                                        Text("当前状态筛选下暂无系统模块", color = colors.textSecondary, fontSize = 13.sp)
                                    }
                                }
                            } else {
                                items(filteredModules, key = { it.id }) { mod ->
                                    val isTesting = testingModuleIds[mod.id] == true
                                    val logoSpec = remember(mod.id, mod.name, mod.moduleType, mod.subType) { resolveModuleLogoKind(mod) }
                                    val badgeTint = when (mod.ok) {
                                        true -> colors.success
                                        false -> colors.danger
                                        null -> colors.textMuted
                                    }
                                    val badgeLabel = when {
                                        isTesting -> "检测中…"
                                        mod.ok == true -> "正常"
                                        mod.ok == false -> "异常"
                                        else -> "待检测"
                                    }
                                    CinematicPanel(padding = 14.dp) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            if (logoSpec != null) {
                                                NativeEntityLogo(
                                                    kind = logoSpec.first,
                                                    value = logoSpec.second,
                                                    size = 38.dp,
                                                    cornerRadius = 10.dp,
                                                )
                                            } else {
                                                Box(
                                                    modifier = Modifier
                                                        .size(38.dp)
                                                        .clip(RoundedCornerShape(10.dp))
                                                        .background(badgeTint.copy(alpha = 0.16f)),
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    Icon(
                                                        imageVector = if (mod.ok == false) Icons.Rounded.ErrorOutline else Icons.Rounded.Shield,
                                                        contentDescription = mod.name,
                                                        tint = badgeTint,
                                                        modifier = Modifier.size(20.dp),
                                                    )
                                                }
                                            }
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                    Text(mod.name, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                                    NativeAdaptiveBadge(badgeLabel, tint = badgeTint)
                                                }
                                                val metaLine = listOf(mod.moduleType, mod.subType).filter { it.isNotBlank() }.joinToString(" · ")
                                                if (metaLine.isNotBlank()) {
                                                    Text(metaLine, color = colors.textMuted, fontSize = 12.sp)
                                                }
                                                if (mod.message.isNotBlank() && mod.message != "待检测") {
                                                    Text(
                                                        text = mod.message,
                                                        color = if (mod.ok == false) colors.danger else colors.textSecondary,
                                                        fontSize = 12.sp,
                                                    )
                                                }
                                            }
                                            NativeAdaptivePill(
                                                title = if (isTesting) "…" else "检测",
                                                selected = false,
                                                onClick = {
                                                    if (!isTesting) {
                                                        scope.launch { testSingleModule(mod.id) }
                                                    }
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    "名称识别" -> {
                        item(key = "recognize_mode_switch") {
                            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                items(listOf("名称识别", "过滤规则测试")) { modeLabel ->
                                    NativeAdaptivePill(
                                        title = modeLabel,
                                        selected = recognizeSubMode == modeLabel,
                                        onClick = { recognizeSubMode = modeLabel },
                                    )
                                }
                            }
                        }
                        if (recognizeSubMode == "过滤规则测试") {
                            item(key = "ruletest_input_card") {
                                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                    NativeFormSection(
                                        title = "过滤规则测试",
                                        footer = "调用服务端 /api/v1/system/ruletest 验证种子标题能否通过指定优先级规则组。",
                                    ) {
                                        NativeFormMultilineRow(
                                            label = "种子标题 / 文件名",
                                            value = recognizeTitle,
                                            onValueChange = { recognizeTitle = it },
                                            placeholder = "例如：Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.DV.Atmos",
                                            minLines = 2,
                                            maxLines = 4,
                                            monospace = true,
                                        )
                                        NativeFormDivider()
                                        NativeFormInputRow(
                                            label = "副标题 / 描述",
                                            value = recognizeSubtitle,
                                            onValueChange = { recognizeSubtitle = it },
                                            placeholder = "可选，例如：官组中字 / 第1-12集",
                                        )
                                        NativeFormDivider()
                                        if (ruleGroups.isNotEmpty()) {
                                            Column(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .padding(horizontal = 16.dp, vertical = 12.dp),
                                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                Text("选择优先级规则组", color = colors.textSecondary, fontSize = 12.sp)
                                                FlowRow(
                                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                                ) {
                                                    ruleGroups.forEach { group ->
                                                        NativeAdaptivePill(
                                                            title = group.name,
                                                            selected = selectedRuleGroupName == group.name,
                                                            onClick = { selectedRuleGroupName = group.name },
                                                        )
                                                    }
                                                }
                                            }
                                        } else {
                                            NativeFormInputRow(
                                                label = "规则组名称",
                                                value = selectedRuleGroupName,
                                                onValueChange = { selectedRuleGroupName = it },
                                                placeholder = if (isLoadingRuleGroups) "正在加载规则组…" else "输入优先级规则组名称",
                                            )
                                        }
                                    }
                                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Surface(
                                            onClick = {
                                                val target = recognizeTitle.trim()
                                                val group = selectedRuleGroupName.trim()
                                                if (target.isBlank()) {
                                                    ruleTestError = "请输入待测试的种子标题或文件名"
                                                    return@Surface
                                                }
                                                if (group.isBlank()) {
                                                    ruleTestError = "请选择或输入过滤规则组名称"
                                                    return@Surface
                                                }
                                                scope.launch {
                                                    isRunningRuleTest = true
                                                    ruleTestError = null
                                                    val res = repository.testFilterRule(target, group, recognizeSubtitle)
                                                    isRunningRuleTest = false
                                                    if (res == null) {
                                                        ruleTestResult = null
                                                        ruleTestError = "过滤规则测试请求失败，请检查网络连接或管理员权限"
                                                    } else {
                                                        ruleTestResult = res
                                                    }
                                                }
                                            },
                                            shape = CircleShape,
                                            color = colors.accent,
                                            contentColor = colors.primaryButtonFg,
                                        ) {
                                            Row(
                                                modifier = Modifier.padding(horizontal = 18.dp, vertical = 10.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                if (isRunningRuleTest) {
                                                    CircularProgressIndicator(
                                                        color = colors.primaryButtonFg,
                                                        strokeWidth = 2.dp,
                                                        modifier = Modifier.size(15.dp),
                                                    )
                                                } else {
                                                    Icon(Icons.Rounded.Tune, contentDescription = null, modifier = Modifier.size(17.dp))
                                                }
                                                Text(if (isRunningRuleTest) "正在测试…" else "测试过滤规则", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                                            }
                                        }
                                    }
                                    ruleTestError?.let { err ->
                                        Text(err, color = colors.warning, fontSize = 12.sp)
                                    }
                                }
                            }
                            ruleTestResult?.let { res ->
                                item(key = "ruletest_result_card") {
                                    CinematicPanel(padding = 16.dp) {
                                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                            Row(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.SpaceBetween,
                                                verticalAlignment = Alignment.CenterVertically,
                                            ) {
                                                Row(
                                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                    verticalAlignment = Alignment.CenterVertically,
                                                ) {
                                                    NativeAdaptiveBadge(
                                                        if (res.matched) "命中规则" else "未通过",
                                                        tint = if (res.matched) colors.success else colors.danger,
                                                    )
                                                    res.priority?.let { p ->
                                                        NativeAdaptiveBadge("优先级 P$p", tint = colors.accent)
                                                    }
                                                }
                                                if (res.ruleGroupName.isNotBlank()) {
                                                    Text(res.ruleGroupName, color = colors.textMuted, fontSize = 12.sp)
                                                }
                                            }
                                            Text(
                                                text = res.message.ifBlank { res.mediaTitle },
                                                color = colors.textPrimary,
                                                fontSize = 14.sp,
                                                fontWeight = FontWeight.SemiBold,
                                            )
                                            if (res.tags.isNotEmpty()) {
                                                FlowRow(
                                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                                ) {
                                                    res.tags.forEach { tag ->
                                                        NativeAdaptiveBadge(tag, tint = colors.info)
                                                    }
                                                }
                                            }
                                            if (res.ruleString.isNotBlank()) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .clip(RoundedCornerShape(10.dp))
                                                        .background(colors.chipFill)
                                                        .padding(10.dp),
                                                ) {
                                                    Text(
                                                        text = res.ruleString,
                                                        color = colors.textSecondary,
                                                        fontSize = 11.5.sp,
                                                        fontFamily = FontFamily.Monospace,
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                        item(key = "recognize_input_card") {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeFormSection(
                                    title = "媒体名称与种子元数据识别",
                                    footer = "调用服务端 /api/v1/media/recognize 实时验证识别词、剧集季集号与 TMDB 匹配结果。",
                                ) {
                                    NativeFormMultilineRow(
                                        label = "种子标题 / 文件名",
                                        value = recognizeTitle,
                                        onValueChange = { recognizeTitle = it },
                                        placeholder = "例如：Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.DV.Atmos",
                                        minLines = 2,
                                        maxLines = 4,
                                        monospace = true,
                                    )
                                    NativeFormDivider()
                                    NativeFormInputRow(
                                        label = "副标题 / 描述",
                                        value = recognizeSubtitle,
                                        onValueChange = { recognizeSubtitle = it },
                                        placeholder = "例如：第1-12集 全集（可选）",
                                    )
                                    NativeFormDivider()
                                    NativeFormMultilineRow(
                                        label = "临时自定义识别词",
                                        value = recognizeCustomWords,
                                        onValueChange = { recognizeCustomWords = it },
                                        placeholder = "可选，临时调试用识别词（不会写入全局词表）",
                                        minLines = 2,
                                        maxLines = 4,
                                        monospace = true,
                                    )
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Surface(
                                            onClick = {
                                                val target = recognizeTitle.trim()
                                                if (target.isBlank()) {
                                                    recognizeError = "请输入待识别的种子标题或文件名"
                                                    return@Surface
                                                }
                                                scope.launch {
                                                    isRecognizing = true
                                                    recognizeError = null
                                                    val res = repository.recognizeMediaTitle(target, recognizeSubtitle, recognizeCustomWords)
                                                    isRecognizing = false
                                                    if (res == null || (res.recognizedTitle.isBlank() && res.cnName.isBlank() && res.enName.isBlank() && res.tmdbId == null)) {
                                                        recognizeResult = res
                                                        recognizeError = "未能匹配到明确的影视元数据，请检查标题或自定义识别词"
                                                    } else {
                                                        recognizeResult = res
                                                    }
                                                }
                                            },
                                            shape = CircleShape,
                                            color = colors.accent,
                                            contentColor = colors.primaryButtonFg,
                                        ) {
                                            Row(
                                                modifier = Modifier.padding(horizontal = 18.dp, vertical = 10.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                if (isRecognizing) {
                                                    CircularProgressIndicator(
                                                        color = colors.primaryButtonFg,
                                                        strokeWidth = 2.dp,
                                                        modifier = Modifier.size(15.dp),
                                                    )
                                                } else {
                                                    Icon(Icons.Rounded.Search, contentDescription = null, modifier = Modifier.size(17.dp))
                                                }
                                                Text(if (isRecognizing) "正在识别…" else "开始识别", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                                            }
                                        }
                                        if (recognizeTitle.isNotBlank() || recognizeCustomWords.isNotBlank() || recognizeResult != null) {
                                            NativeAdaptivePill(
                                                title = "清空",
                                                selected = false,
                                                onClick = {
                                                    recognizeTitle = ""
                                                    recognizeSubtitle = ""
                                                    recognizeCustomWords = ""
                                                    recognizeResult = null
                                                    recognizeError = null
                                                },
                                            )
                                        }
                                    }
                                    recognizeError?.let { err ->
                                        Text(err, color = colors.warning, fontSize = 12.sp)
                                    }
                            }
                        }

                        recognizeResult?.let { res ->
                            item(key = "recognize_result_card") {
                                CinematicPanel(padding = 16.dp) {
                                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.Top) {
                                            if (!res.posterPath.isNullOrBlank()) {
                                                AsyncImage(
                                                    model = res.posterPath,
                                                    contentDescription = res.recognizedTitle,
                                                    contentScale = ContentScale.Crop,
                                                    modifier = Modifier
                                                        .width(84.dp)
                                                        .height(122.dp)
                                                        .clip(RoundedCornerShape(12.dp))
                                                        .background(colors.chipFill),
                                                )
                                            }
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                                val displayTitle = res.recognizedTitle.ifBlank { res.cnName.ifBlank { res.enName.ifBlank { res.rawTitle } } }
                                                Text(
                                                    text = buildString {
                                                        append(displayTitle)
                                                        if (res.year.isNotBlank()) append(" (${res.year})")
                                                    },
                                                    color = colors.textPrimary,
                                                    fontSize = 18.sp,
                                                    fontWeight = FontWeight.Bold,
                                                )
                                                if (res.enName.isNotBlank() && res.enName != displayTitle) {
                                                    Text(res.enName, color = colors.textSecondary, fontSize = 12.sp)
                                                }
                                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                                    if (res.type.isNotBlank()) NativeAdaptiveBadge(res.type, tint = colors.brand)
                                                    if (res.category.isNotBlank()) NativeAdaptiveBadge(res.category, tint = colors.info)
                                                    res.tmdbId?.let { id ->
                                                        NativeAdaptiveBadge("TMDB #$id", tint = colors.success)
                                                    }
                                                }
                                                val specs = listOf(
                                                    res.seasonEpisode,
                                                    res.resourcePix,
                                                    res.resourceType,
                                                    res.videoEncode,
                                                    res.audioEncode,
                                                    res.resourceTeam,
                                                ).filter { it.isNotBlank() }
                                                if (specs.isNotEmpty()) {
                                                    Text(
                                                        text = specs.joinToString(" · "),
                                                        color = colors.accent,
                                                        fontSize = 12.sp,
                                                        fontWeight = FontWeight.SemiBold,
                                                    )
                                                }
                                            }
                                        }
                                        if (res.overview.isNotBlank()) {
                                            Text(res.overview, color = colors.textSecondary, fontSize = 12.sp, maxLines = 4)
                                        }
                                        if (res.tmdbId != null) {
                                            Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
                                                NativeAdaptivePill(
                                                    title = "打开影视详情",
                                                    selected = true,
                                                    onClick = { onOpenMedia(res.toMediaCardItem()) },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        }
                        if (isWordsAndRecognitionWorkspace && (recognizeError != null || recognizeResult != null || ruleTestResult != null)) {
                            item(key = "recognize_goto_words") {
                                CinematicPanel(
                                    padding = 13.dp,
                                    showsShadow = false,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(16.dp))
                                        .clickable {
                                            activeWordTab = "识别词"
                                            activeTool = "词表"
                                        },
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        Icon(Icons.Rounded.Tune, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                                        Text(strings.text("去调整识别词"), color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
                                        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                    }
                                }
                            }
                        }
                    }

                    "网络测试" -> {
                        if (isLoadingNetTargets && netTargets.isEmpty()) {
                            item(key = "nettest_skeleton") {
                                CinematicPanel(padding = 16.dp) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        CircularProgressIndicator(
                                            modifier = Modifier.size(18.dp),
                                            strokeWidth = 2.dp,
                                            color = colors.accent,
                                        )
                                        Text("正在加载服务端网络测试目标…", color = colors.textSecondary, fontSize = 14.sp)
                                    }
                                }
                            }
                        } else if (netTargets.isEmpty()) {
                            item(key = "nettest_empty") {
                                CinematicPanel(padding = 18.dp) {
                                    Text(
                                        text = "暂无网络测试目标",
                                        color = colors.textSecondary,
                                        fontSize = 14.sp,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                }
                            }
                        } else {
                            items(netTargets, key = { it.id }) { target ->
                                NetTestResultCard(
                                    title = target.name,
                                    url = target.address,
                                    result = netResults[target.id],
                                    isTesting = testingNetTargetId == target.id,
                                    anyTesting = testingNetTargetId != null || isTestingAllNet,
                                    onRetest = {
                                        scope.launch { runSingleNetTest(target) }
                                    },
                                )
                            }
                        }
                    }

                    else -> Unit
                }
            }
            }
        }
    }

    editingEpisodeRuleDraft?.let { draftRule ->
        EpisodeFormatRuleEditorSheet(
            initialRule = draftRule,
            isNew = editingEpisodeRuleIndex == null,
            onDismiss = {
                editingEpisodeRuleDraft = null
                editingEpisodeRuleIndex = null
            },
            onSave = { updated ->
                val list = episodeRules.toMutableList()
                val targetIndex = editingEpisodeRuleIndex
                if (targetIndex != null && targetIndex in list.indices) {
                    list[targetIndex] = updated
                } else {
                    list.add(updated)
                }
                episodeRules = list.sortedBy { it.order }
                editingEpisodeRuleDraft = null
                editingEpisodeRuleIndex = null
                saveMsg = null
            },
        )
    }
}

/** 结构化解析后的单行系统日志，拆分级别、时间戳、模块与正文消息。 */
private data class ParsedLogEntry(
    val level: String = "",
    val timestamp: String = "",
    val module: String = "",
    val message: String,
)

private val STRUCTURED_LOG_REGEX = Regex(
    """^【(CRITICAL|ERROR|WARNING|WARN|INFO|DEBUG)】\s*([0-9T:\-.\s]+?)\s*-\s*([^\s\-]+)\s*-\s*(.*)$""",
    RegexOption.IGNORE_CASE,
)
private val BRACKET_LOG_REGEX = Regex(
    """^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}(?:[.,]\d+)?)\s+\[?(CRITICAL|ERROR|WARNING|WARN|INFO|DEBUG)\]?\s*(?:\[([^\]]+)\]|([A-Za-z0-9_.-]+):)?\s*(.*)$""",
    RegexOption.IGNORE_CASE,
)

private fun parseStructuredLogLine(raw: String): ParsedLogEntry {
    val trimmed = raw.trim()
    STRUCTURED_LOG_REGEX.matchEntire(trimmed)?.let { m ->
        return ParsedLogEntry(
            level = m.groupValues[1].uppercase(),
            timestamp = m.groupValues[2].trim(),
            module = m.groupValues[3].trim(),
            message = m.groupValues[4].trim().ifBlank { trimmed },
        )
    }
    BRACKET_LOG_REGEX.matchEntire(trimmed)?.let { m ->
        return ParsedLogEntry(
            level = m.groupValues[2].uppercase(),
            timestamp = m.groupValues[1].trim(),
            module = m.groupValues[3].ifBlank { m.groupValues[4] }.trim(),
            message = m.groupValues[5].trim().ifBlank { trimmed },
        )
    }
    val detectedLevel = when {
        trimmed.contains("CRITICAL", ignoreCase = true) -> "CRITICAL"
        trimmed.contains("ERROR", ignoreCase = true) -> "ERROR"
        trimmed.contains("WARN", ignoreCase = true) -> "WARNING"
        trimmed.contains("DEBUG", ignoreCase = true) -> "DEBUG"
        trimmed.contains("INFO", ignoreCase = true) -> "INFO"
        else -> ""
    }
    return ParsedLogEntry(level = detectedLevel, message = trimmed)
}

/** 剧集识别规则编辑弹窗（对齐 iOS `NativeEpisodeRuleEditorSheet`，完整编辑对象属性并保留扩展键）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EpisodeFormatRuleEditorSheet(
    initialRule: EpisodeFormatRuleDto,
    isNew: Boolean,
    onDismiss: () -> Unit,
    onSave: (EpisodeFormatRuleDto) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember(initialRule) { mutableStateOf(initialRule.name) }
    var pattern by remember(initialRule) { mutableStateOf(initialRule.pattern) }
    var order by remember(initialRule) { mutableIntStateOf(initialRule.order.coerceIn(1, 999)) }
    var minSizeMbText by remember(initialRule) {
        val raw = initialRule.minFileSizeMb
        val formatted = when {
            raw == null || raw <= 0.0 -> "0"
            raw == raw.toLong().toDouble() -> raw.toLong().toString()
            else -> raw.toString()
        }
        mutableStateOf(formatted)
    }
    var enabled by remember(initialRule) { mutableStateOf(initialRule.enabled) }
    val canConfirm = name.trim().isNotEmpty() && pattern.trim().isNotEmpty()

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onDismiss) {
                    Text("取消", color = colors.textSecondary)
                }
                Text(
                    text = if (isNew) "新增剧集规则" else "编辑剧集规则",
                    color = colors.textPrimary,
                    fontSize = 17.sp,
                    fontWeight = FontWeight.Bold,
                )
                TextButton(
                    onClick = {
                        val parsedMinMb = minSizeMbText.trim().toDoubleOrNull()?.coerceAtLeast(0.0)
                        onSave(
                            initialRule.copy(
                                name = name.trim(),
                                pattern = pattern.trim(),
                                order = order.coerceIn(1, 999),
                                minFileSizeMb = parsedMinMb,
                                enabled = enabled,
                            ),
                        )
                    },
                    enabled = canConfirm,
                ) {
                    Text(
                        "确定",
                        color = if (canConfirm) colors.accent else colors.textMuted,
                        fontWeight = FontWeight.Bold,
                    )
                }
            }

            NativeFormSection(
                title = "规则参数",
                footer = "正则表达式必须包含 (?<ep>...) 命名组；小于最小大小的文件将不参与匹配。",
            ) {
                NativeFormInputRow(
                    label = "规则名称",
                    value = name,
                    onValueChange = { name = it },
                    placeholder = "输入规则名称",
                )
                NativeFormDivider()
                NativeFormMultilineRow(
                    label = "正则表达式",
                    value = pattern,
                    onValueChange = { pattern = it },
                    placeholder = "^.*\\[(?<ep>\\d{2,3})\\].*$",
                    minLines = 2,
                    maxLines = 4,
                    monospace = true,
                )
                NativeFormDivider()
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("排序优先级", color = colors.textPrimary, fontSize = 14.sp)
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        IconButton(
                            onClick = { if (order > 1) order -= 1 },
                            enabled = order > 1,
                        ) {
                            Icon(Icons.Rounded.Remove, contentDescription = "降低优先级数字", tint = colors.textPrimary)
                        }
                        Text(
                            "$order",
                            color = colors.textPrimary,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            fontFamily = FontFamily.Monospace,
                        )
                        IconButton(
                            onClick = { if (order < 999) order += 1 },
                            enabled = order < 999,
                        ) {
                            Icon(Icons.Rounded.Add, contentDescription = "提高优先级数字", tint = colors.textPrimary)
                        }
                    }
                }
                NativeFormDivider()
                NativeFormInputRow(
                    label = "最小大小 (MB)",
                    value = minSizeMbText,
                    onValueChange = { input ->
                        if (input.isEmpty() || input.matches(Regex("^\\d*\\.?\\d*$"))) {
                            minSizeMbText = input
                        }
                    },
                    placeholder = "0（不限制）",
                )
                NativeFormDivider()
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("启用此规则", color = colors.textPrimary, fontSize = 14.sp)
                    Switch(
                        checked = enabled,
                        onCheckedChange = { enabled = it },
                        colors = SwitchDefaults.colors(
                            checkedTrackColor = colors.accent,
                            checkedThumbColor = colors.primaryButtonFg,
                        ),
                    )
                }
            }

            CinematicPanel(padding = 14.dp, showsShadow = false) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("ⓘ 规则编写提示", color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Text("从上到下按优先级依次匹配，第一个命中的规则生效。", color = colors.textSecondary, fontSize = 12.sp)
                    Text("集数必须使用命名分组 (?<ep>...) 标记；如需字面匹配 [](). 等字符请转义，建议使用 ^ 和 $ 完整约束文件名。", color = colors.textSecondary, fontSize = 12.sp)
                }
            }
            Spacer(Modifier.height(12.dp))
        }
    }
}

@Composable
private fun NetTestResultCard(
    title: String,
    url: String,
    result: NetTestResultDto?,
    isTesting: Boolean,
    anyTesting: Boolean,
    onRetest: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(padding = 13.dp) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = title,
                    color = colors.textPrimary,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                )
                if (url.isNotBlank()) {
                    Text(
                        text = url,
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                        maxLines = 1,
                    )
                }
                if (result != null) {
                    Text(
                        text = result.message,
                        color = if (result.ok) colors.success else colors.danger,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }
            Surface(
                onClick = { if (!anyTesting) onRetest() },
                enabled = !anyTesting,
                shape = CircleShape,
                color = colors.chipFill,
                border = BorderStroke(0.6.dp, colors.borderSubtle),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    if (isTesting) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(12.dp),
                            strokeWidth = 1.8.dp,
                            color = colors.textPrimary,
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.Speed,
                            contentDescription = null,
                            tint = colors.textPrimary,
                            modifier = Modifier.size(13.dp),
                        )
                    }
                    Text(
                        text = "测速",
                        color = colors.textPrimary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }
    }
}

private fun formatNumber(n: Int): String = "%,d".format(n)

private fun formatStorage(bytes: Double): String {
    val tb = bytes / (1024.0 * 1024.0 * 1024.0 * 1024.0)
    if (tb >= 1.0) return String.format("%.2f TB", tb)
    val gb = bytes / (1024.0 * 1024.0 * 1024.0)
    return String.format("%.1f GB", gb)
}

/** 格式化下载器实时传输速率（B/s ~ GB/s），避免 MB 级速率被误折算为 0.0 GB/s。 */
private fun formatSpeedBytes(bytesPerSec: Double): String {
    val safe = bytesPerSec.coerceAtLeast(0.0)
    return when {
        safe >= 1024.0 * 1024.0 * 1024.0 -> String.format("%.2f GB/s", safe / (1024.0 * 1024.0 * 1024.0))
        safe >= 1024.0 * 1024.0 -> String.format("%.1f MB/s", safe / (1024.0 * 1024.0))
        safe >= 1024.0 -> String.format("%.0f KB/s", safe / 1024.0)
        else -> String.format("%.0f B/s", safe)
    }
}
