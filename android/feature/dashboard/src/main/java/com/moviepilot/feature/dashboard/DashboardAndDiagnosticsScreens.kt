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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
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
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Book
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Terminal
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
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
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.medal3d.CommunityProfile
import com.moviepilot.medal3d.NativeCommunityMedalsWidget
import com.moviepilot.pluginhost.NativePluginDataPageView
import com.moviepilot.pluginhost.VuePluginSessionPayload
import com.moviepilot.pluginhost.parseNativePluginDocument
import com.moviepilot.rustbridge.DashboardResourceSessionSnapshot
import com.moviepilot.rustbridge.DashboardSessionSnapshot
import com.moviepilot.rustbridge.DashboardStatsDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.NetTestResultDto
import com.moviepilot.rustbridge.NetTestTargetDto
import com.moviepilot.rustbridge.PluginDashboardMetaDto
import com.moviepilot.rustbridge.RecognizeResultDto
import com.moviepilot.rustbridge.ScheduledServiceDto
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SystemMessageDto
import com.moviepilot.rustbridge.SystemModuleStatusDto
import com.moviepilot.rustbridge.UserIdentity
import com.moviepilot.rustcore.PermissionsFfi
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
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

/**
 * 「我的」个人中心与仪表盘：顶部展示用户头像与身份铭牌卡（`DashboardUserProfileCard`），
 * 支持自定义模块显隐与顺序编排、媒体库统计、存储环形图、
 * 下载器双速卡、社区勋章陈列墙、7 天整理趋势、系统负载、后台服务与插件仪表盘小组件。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DashboardScreen(
    repository: MoviePilotRepository,
    onOpenMedalShowcase: (CommunityProfile, String) -> Unit,
    permissions: PermissionsFfi? = null,
    isVisible: Boolean = true,
    onBackToDiscover: (() -> Unit)? = null,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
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
    val auth = session as? SessionState.Authenticated
    val isAdmin = permissions?.admin != false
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
    var showModulesSheet by remember(dashboardScopeKey) { mutableStateOf(false) }
    var isInitialLoading by remember(dashboardScopeKey) { mutableStateOf(initialCache == null) }
    var isRefreshing by remember(dashboardScopeKey) { mutableStateOf(false) }
    var dashboardRefreshRevision by remember(dashboardScopeKey) { mutableIntStateOf(0) }
    val modules = remember(dashboardScopeKey) {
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
        )
    }
    val resourceState by resourceMonitor.readings.collectAsState()
    val includeCpu = modules.any { it.id == "cpu" && it.enabled }
    val includeMemory = modules.any { it.id == "memory" && it.enabled }
    val includeDownloader = false && isAdmin && auth?.permissions?.admin == true && modules.any {
        it.id == DOWNLOADER_DASHBOARD_MODULE_ID && it.enabled
    }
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
    val enabledPluginCardIds = modules.filter {
        it.enabled && it.pluginMeta != null && it.id !in unavailable.value
    }.map { it.id }.toSet()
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

    suspend fun loadDashboard(requestRevision: Int) {
        try {
            coroutineScope {
                val statsDef = async { repository.fetchDashboardStats() }
                val medalDef = async { repository.fetchCommunityProfileJson() }
                val svcDef = async { if (isAdmin) repository.fetchScheduledServices() else emptyList() }
                val metaDef = async { fetchCompletePluginMetadata(expected) }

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
                pluginMetas = metas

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
                    pluginMetas = metas,
                    pluginWidgets = widgetMap,
                )
            }
        } finally {
            if (acceptsDashboardRequest(expected, requestRevision)) {
                isInitialLoading = false
                isRefreshing = false
            }
        }
    }

    LaunchedEffect(dashboardScopeKey, dashboardRefreshRevision) {
        if (auth == null) return@LaunchedEffect
        if (initialCache == null || dashboardRefreshRevision > 0) {
            isRefreshing = initialCache != null || dashboardRefreshRevision > 0
            loadDashboard(dashboardRefreshRevision)
        } else {
            fetchMissingEnabledPluginWidgets()
        }
    }

    ExpressiveTintedScaffold(
        title = "我的",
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
                            NativeSectionHeader(title = "存储空间", subtitle = "服务器")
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
                                            fontSize = 17.sp,
                                            fontWeight = FontWeight.Bold,
                                        )
                                        Text("已用 / 总容量", color = colors.textSecondary, fontSize = 13.sp)
                                        Text("剩余 ${formatStorage(freeBytes)}", color = colors.success, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                        }
                    }
                    "cpu" -> {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(title = "CPU 占用")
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
                            NativeSectionHeader(title = "内存占用")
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
                    "trend" -> {
                        val values = stats.transfer7Days.ifEmpty { listOf(0, 0, 0, 0, 0, 0, 0) }
                        val sum = values.sum()
                        val maxVal = (values.maxOrNull() ?: 1).coerceAtLeast(1)
                        val today = remember { LocalDate.now() }
                        val fmt = remember { DateTimeFormatter.ofPattern("MM/dd") }

                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(title = "整理趋势", subtitle = "近 ${values.size} 天共 $sum 项")
                            CinematicPanel(padding = 16.dp, showsShadow = false) {
                                Row(
                                    modifier = Modifier.fillMaxWidth().height(132.dp),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalAlignment = Alignment.Bottom,
                                ) {
                                    values.forEachIndexed { idx, v ->
                                        val frac = (v.toFloat() / maxVal.toFloat()).coerceIn(0.08f, 1f)
                                        val dayOffset = (values.size - 1 - idx).toLong()
                                        val dayLabel = if (dayOffset == 0L) "今天" else today.minusDays(dayOffset).format(fmt)
                                        Column(
                                            modifier = Modifier.weight(1f),
                                            horizontalAlignment = Alignment.CenterHorizontally,
                                            verticalArrangement = Arrangement.Bottom,
                                        ) {
                                            Text("$v", color = colors.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                                            Spacer(Modifier.height(6.dp))
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .height((78f * frac).dp)
                                                    .clip(RoundedCornerShape(topStart = 7.dp, topEnd = 7.dp, bottomStart = 4.dp, bottomEnd = 4.dp))
                                                    .background(Brush.verticalGradient(listOf(colors.accent, colors.pink.copy(alpha = 0.78f)))),
                                            )
                                            Spacer(Modifier.height(6.dp))
                                            Text(dayLabel, color = colors.textMuted, fontSize = 10.sp, maxLines = 1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    "bg_services" -> {
                        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            NativeSectionHeader(
                                title = "后台服务",
                                subtitle = "${bgServices.size} 项",
                            )
                            CinematicPanel(padding = 14.dp, showsShadow = false) {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    bgServices.take(5).forEach { svc ->
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            Icon(Icons.Rounded.History, contentDescription = null, tint = colors.info, modifier = Modifier.size(20.dp))
                                            Column(modifier = Modifier.weight(1f)) {
                                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                    Text(svc.name, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                                    NativeAdaptiveBadge(svc.provider.ifBlank { "系统" }, tint = colors.info)
                                                }
                                                Text(svc.nextRun.ifBlank { svc.status }, color = colors.textMuted, fontSize = 12.sp)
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
                "storage", "cpu", "memory", "trend" -> true
                "bg_services" -> bgServices.isNotEmpty()
                else -> false
            }

            val enabledModules = modules.filter { it.enabled }

            if (isInitialLoading) {
                NativeDashboardSkeleton()
            } else {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = margin,
                        end = margin,
                        top = 16.dp,
                        bottom = bottomOverlayInset + 28.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                if (auth != null) {
                    val earnedMedals = communityProfile?.takeIf { it.hasEarnedMedals }?.orderedKnownMedals.orEmpty()
                    item(key = "dash_user_profile") {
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

                var idx = 0
                while (idx < enabledModules.size) {
                    val mod = enabledModules[idx]
                    val nextMod = enabledModules.getOrNull(idx + 1)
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
                        "media_stats" -> item(key = "dash_media_stats") {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                NativeSectionHeader(title = "媒体库统计", subtitle = "本月入库")
                                if (wideStatsRow) {
                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                        StatGridCard(
                                            count = formatNumber(stats.movieCount),
                                            label = "电影",
                                            delta = "本月 +${stats.movieCountMonth}",
                                            icon = Icons.Rounded.Movie,
                                            tint = colors.warning,
                                            modifier = Modifier.weight(1f),
                                        )
                                        StatGridCard(
                                            count = formatNumber(stats.tvCount),
                                            label = "剧集",
                                            delta = "本月 +${stats.tvCountMonth}",
                                            icon = Icons.Rounded.Tv,
                                            tint = colors.brand,
                                            modifier = Modifier.weight(1f),
                                        )
                                        StatGridCard(
                                            count = stats.episodeCount?.let(::formatNumber) ?: "--",
                                            label = "剧集单集",
                                            delta = "本月 +${stats.episodeCountMonth}",
                                            icon = Icons.Rounded.Layers,
                                            tint = colors.cyan,
                                            modifier = Modifier.weight(1f),
                                        )
                                        if (musicFeatureEnabled) {
                                            StatGridCard(
                                                count = formatNumber(stats.musicCount),
                                                label = "音乐",
                                                delta = "本月 +${stats.musicCountMonth}",
                                                icon = Icons.Rounded.MusicNote,
                                                tint = colors.pink,
                                                modifier = Modifier.weight(1f),
                                            )
                                        }
                                    }
                                } else {
                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                        StatGridCard(
                                            count = formatNumber(stats.movieCount),
                                            label = "电影",
                                            delta = "本月 +${stats.movieCountMonth}",
                                            icon = Icons.Rounded.Movie,
                                            tint = colors.warning,
                                            modifier = Modifier.weight(1f),
                                        )
                                        StatGridCard(
                                            count = formatNumber(stats.tvCount),
                                            label = "剧集",
                                            delta = "本月 +${stats.tvCountMonth}",
                                            icon = Icons.Rounded.Tv,
                                            tint = colors.brand,
                                            modifier = Modifier.weight(1f),
                                        )
                                    }
                                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                        StatGridCard(
                                            count = stats.episodeCount?.let(::formatNumber) ?: "--",
                                            label = "剧集单集",
                                            delta = "本月 +${stats.episodeCountMonth}",
                                            icon = Icons.Rounded.Layers,
                                            tint = colors.cyan,
                                            modifier = Modifier.weight(1f),
                                        )
                                        if (musicFeatureEnabled) {
                                            StatGridCard(
                                                count = formatNumber(stats.musicCount),
                                                label = "音乐",
                                                delta = "本月 +${stats.musicCountMonth}",
                                                icon = Icons.Rounded.MusicNote,
                                                tint = colors.pink,
                                                modifier = Modifier.weight(1f),
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        "storage", "cpu", "memory", "trend" -> {
                            val singleId = mod.id
                            item(key = "dash_$singleId") {
                                RenderPairableDashboardModule(singleId)
                            }
                        }

                        "bg_services" -> if (bgServices.isNotEmpty()) {
                            item(key = "dash_bg_services") {
                                RenderPairableDashboardModule("bg_services")
                            }
                        }

                        "community" -> communityProfile?.takeIf { it.hasEarnedMedals }?.let { profile ->
                            item(key = "dash_community") {
                                NativeCommunityMedalsWidget(
                                    profile = profile,
                                    onSelectMedal = { record -> onOpenMedalShowcase(profile, record.key) },
                                )
                            }
                        }

                        else -> mod.pluginMeta?.let { meta ->
                            val card = pluginState.takeIf {
                                it.session == resourceSession && isCurrentSessionScope()
                            }?.cards?.get(mod.id) ?: PluginDashboardCardState()
                            item(key = "plugin-widget-${mod.id}") {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    NativeSectionHeader(title = meta.name.ifBlank { meta.id }, subtitle = "插件仪表盘")
                                    // 刷新/失败不卸载最后成功的正文；正常状态交给外层下拉刷新，仅在失败时保留重试入口。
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
                                                Text("重试", fontSize = 12.sp)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    idx += 1
                }

                // 底部自定义模块入口（与发现页完全统一）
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
                                Text("自定义我的模块", color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
                }
            }
        }
    }

    if (showModulesSheet) {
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
                        Text("编辑我的模块", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text("开关显隐并调整内置及插件仪表盘展示顺序", color = colors.textSecondary, fontSize = 12.5.sp)
                    }
                    NativeAdaptivePill(
                        title = "恢复默认",
                        selected = false,
                        onClick = {
                            modules.clear()
                            modules.addAll(defaultDashboardModules(pluginMetas))
                            persistVisibleModules(resetToDefaults = true)
                        },
                    )
                }
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                ) {
                    items(modules.size, key = { modules[it].id }) { idx ->
                        val mod = modules[idx]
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
                                            fontSize = 11.5.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                IconButton(
                                    onClick = {
                                        if (idx > 0) {
                                            val item = modules.removeAt(idx)
                                            modules.add(idx - 1, item)
                                            persistVisibleModules()
                                        }
                                    },
                                    enabled = idx > 0,
                                    modifier = Modifier.size(32.dp),
                                ) {
                                    Icon(
                                        Icons.Rounded.ArrowUpward,
                                        contentDescription = "上移",
                                        tint = if (idx > 0) colors.textSecondary else colors.textMuted.copy(alpha = 0.35f),
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                IconButton(
                                    onClick = {
                                        if (idx < modules.lastIndex) {
                                            val item = modules.removeAt(idx)
                                            modules.add(idx + 1, item)
                                            persistVisibleModules()
                                        }
                                    },
                                    enabled = idx < modules.lastIndex,
                                    modifier = Modifier.size(32.dp),
                                ) {
                                    Icon(
                                        Icons.Rounded.ArrowDownward,
                                        contentDescription = "下移",
                                        tint = if (idx < modules.lastIndex) colors.textSecondary else colors.textMuted.copy(alpha = 0.35f),
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                Switch(
                                    checked = mod.enabled,
                                    onCheckedChange = { checked ->
                                        modules[idx] = mod.copy(enabled = checked)
                                        persistVisibleModules()
                                        if (checked && mod.pluginMeta != null) {
                                            scope.launch { fetchMissingEnabledPluginWidgets() }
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
                            tint = colors.textSecondary,
                        )
                    }

                    NativeAdaptiveBadge(
                        text = authStatusLabel,
                        tint = if (isVerified) colors.success else colors.warning,
                    )

                    if (identity.isOtp) {
                        NativeAdaptiveBadge(
                            text = "2FA",
                            tint = colors.cyan,
                        )
                    }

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
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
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

private fun formatNumber(n: Int): String = "%,d".format(n)

private fun formatStorage(bytes: Double): String {
    val tb = bytes / (1024.0 * 1024.0 * 1024.0 * 1024.0)
    if (tb >= 1.0) return String.format("%.2f TB", tb)
    val gb = bytes / (1024.0 * 1024.0 * 1024.0)
    return String.format("%.1f GB", gb)
}
