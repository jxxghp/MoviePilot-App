package com.moviepilot.feature.settings

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.outlined.CleaningServices
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SmartToy
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Contrast
import androidx.compose.material.icons.rounded.DarkMode
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Extension
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.LightMode
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.RestartAlt
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.Tune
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
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.moviepilot.designsystem.NativeLanguageSettingsRow
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveCornerStyle
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveMorphingPlayButton
import com.moviepilot.designsystem.ExpressiveNavBarStyle
import com.moviepilot.designsystem.ExpressivePalettes
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.ExpressiveWavySlider
import com.moviepilot.designsystem.LocalAppearanceStore
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeAppearanceMode
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeNetworkEntityLogo
import com.moviepilot.designsystem.NativeSegmentedControl
import com.moviepilot.designsystem.NativeSettingsDivider
import com.moviepilot.designsystem.NativeSettingsItemRow
import com.moviepilot.designsystem.NativeSettingsToggleRow
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.PluginCardAccentColor
import com.moviepilot.designsystem.PluginCardAccentRgb
import com.moviepilot.designsystem.PluginIconAccentCache
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.designsystem.AndroidKeepAlivePreferencesStore
import com.moviepilot.designsystem.SystemNotificationPreferencesStore
import com.moviepilot.designsystem.contrastingForeground
import com.moviepilot.designsystem.pluginCardBannerBackground
import com.moviepilot.pluginhost.IsolatedVuePluginWebView
import com.moviepilot.pluginhost.NativePluginDataPageView
import com.moviepilot.pluginhost.NativePluginFormRenderer
import com.moviepilot.pluginhost.VuePluginChromeController
import com.moviepilot.pluginhost.VuePluginSessionPayload
import com.moviepilot.pluginhost.VuePluginSurface
import com.moviepilot.pluginhost.runtime.AndroidPluginWebViewPool
import com.moviepilot.pluginhost.runtime.PluginRemoteDiskCache
import com.moviepilot.rustbridge.DashboardStatsDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.PluginItemDto
import com.moviepilot.rustbridge.RustCoreBridge
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.SystemUpdateStatusDto
import com.moviepilot.rustcore.PermissionsFfi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import org.json.JSONArray
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import kotlin.math.roundToInt

/**
 * Android Material 3 设置主中心：
 * 真实存储空间卡、三枚快捷统计磁贴、完整基础与个性设置入口、下拉刷新与顶部状态栏渐进模糊。
 */
/** MoviePilot 设置中心；退出结果可反馈持久化失败，避免界面宣称已退出而令牌仍留在磁盘。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SettingsHubScreen(
    repository: MoviePilotRepository,
    serverUrl: String,
    userName: String,
    onBack: (() -> Unit)? = null,
    onOpenSites: () -> Unit,
    onOpenUsers: () -> Unit,
    onOpenSubscribeSearch: () -> Unit,
    onOpenMediaSources: () -> Unit,
    onOpenSystemSettings: () -> Unit,
    onOpenDownloaders: () -> Unit,
    onOpenMediaServers: () -> Unit,
    onOpenMediaServerBindings: () -> Unit = {},
    onOpenDirectories: () -> Unit,
    onOpenPlayback: () -> Unit,
    onOpenNotifications: () -> Unit,
    onOpenAssistantSettings: () -> Unit,
    canShowFloatingAssistant: Boolean,
    onOpenAppearance: () -> Unit,
    onOpenPlugins: () -> Unit,
    onOpenServerUpdate: () -> Unit = {},
    onLogout: () -> Boolean,
    onSwitchServer: (() -> Unit)? = null,
    onOpenChannelAuth: () -> Unit = {},
    onSendTestNotification: (() -> Boolean)? = null,
    onAutomaticAppUpdateChecksChanged: (Boolean) -> Unit = {},
    permissions: PermissionsFfi? = null,
) {
    val strings = rememberMoviePilotStrings()
    val colors = LocalMoviePilotColors.current
    val appearance = LocalAppearanceStore.current
    val snackbar = LocalSnackbarHostState.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val playbackPrefs = remember(context) { PlaybackPreferencesStore(context) }
    val systemNotifPrefs = remember(context) { SystemNotificationPreferencesStore(context) }
    val keepAlivePrefs = remember(context) { AndroidKeepAlivePreferencesStore(context) }
    var osNotifGranted by remember { mutableStateOf(hasAndroidSystemNotificationPermission(context)) }
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(lifecycleOwner, context) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
                osNotifGranted = hasAndroidSystemNotificationPermission(context)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    val notifPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        systemNotifPrefs.markPermissionPrompted()
        osNotifGranted = granted && hasAndroidSystemNotificationPermission(context)
        if (osNotifGranted) {
            systemNotifPrefs.updateEnabled(true)
            scope.launch { snackbar?.showSnackbar(strings.text("已开启安卓手机通知栏提醒")) }
        } else {
            scope.launch { snackbar?.showSnackbar(strings.text("系统通知权限未开启，可在系统设置中允许通知")) }
        }
    }
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val host = serverUrl.substringAfter("://").substringBefore("/")
    val listState = rememberLazyListState()
    val isAdmin = permissions?.admin != false
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    val siteOwner by repository.globalSearchSession.collectAsState()
    val siteSession by repository.session.collectAsState()
    val showSites = resourceSearchEnabled && siteSession == repository.session.value && repository.canManageSites(siteOwner)

    var showGitHubAuthorization by remember(siteOwner) { mutableStateOf(false) }
    val canAuthorizeGitHub = isAdmin && repository.canConfigureSystem(siteOwner)
    if (showGitHubAuthorization && canAuthorizeGitHub) {
        GitHubAuthorizationSheet(repository, siteOwner) { showGitHubAuthorization = false }
    }

    var showPasskeySettings by remember { mutableStateOf(false) }
    if (showPasskeySettings) {
        NativePasskeySettingsSheet(repository) { showPasskeySettings = false }
    }

    val initialSummary = remember { repository.cachedSettingsSummary }
    var stats by remember { mutableStateOf(initialSummary?.stats ?: repository.cachedDashboard?.stats ?: DashboardStatsDto()) }
    var activeSitesCount by remember { mutableIntStateOf(initialSummary?.activeSitesCount ?: 0) }
    var usersCount by remember { mutableIntStateOf(initialSummary?.usersCount ?: 1) }
    var mediaServersCount by remember { mutableIntStateOf(initialSummary?.mediaServersCount ?: 0) }
    var notificationsCount by remember { mutableIntStateOf(initialSummary?.notificationsCount ?: 0) }
    var authorizedCount by remember { mutableIntStateOf(initialSummary?.authorizedCount ?: 0) }
    var isLoading by remember { mutableStateOf(initialSummary == null) }
    var isRefreshing by remember { mutableStateOf(false) }
    var serverUpdate by remember { mutableStateOf<SystemUpdateStatusDto?>(null) }
    var loadedSitesSummary by remember { mutableStateOf(initialSummary != null && resourceSearchEnabled) }

    suspend fun loadAll() {
        val allowSites = repository.canManageSites(siteOwner)
        if (isAdmin) {
            coroutineScope {
                val statsDef = async { repository.fetchDashboardStats() }
                val sitesDef = if (allowSites) async { repository.fetchSites().count { it.isActive } } else null
                val usersDef = async { repository.fetchUsers().size.coerceAtLeast(1) }
                val serversDef = async { repository.fetchMediaServers().count { it.enabled } }
                val notifDef = async {
                    repository.fetchChannelSettings()
                        .getOrNull()
                        ?.connections
                        ?.count { it.enabled }
                        ?: repository.fetchNotificationChannels().count { it.enabled }
                }
                val authDef = async { runCatching { repository.fetchChannelAuthorizations().size }.getOrDefault(0) }
                stats = statsDef.await()
                if (sitesDef != null) {
                    activeSitesCount = sitesDef.await()
                    loadedSitesSummary = true
                }
                usersCount = usersDef.await()
                mediaServersCount = serversDef.await()
                notificationsCount = notifDef.await()
                authorizedCount = authDef.await()
            }
            repository.cachedSettingsSummary = com.moviepilot.rustbridge.SettingsSummarySnapshot(
                stats = stats,
                activeSitesCount = activeSitesCount,
                usersCount = usersCount,
                mediaServersCount = mediaServersCount,
                notificationsCount = notificationsCount,
                authorizedCount = authorizedCount,
            )
        }
        isLoading = false
        isRefreshing = false
    }

    LaunchedEffect(isAdmin, resourceSearchEnabled) {
        if (repository.cachedSettingsSummary == null || (isAdmin && resourceSearchEnabled && !loadedSitesSummary)) {
            loadAll()
        }
    }
    LaunchedEffect(isAdmin) {
        if (isAdmin) {
            repository.fetchSystemUpdateStatus().onSuccess { serverUpdate = it }
        }
    }

    val showInlineShimmer = isLoading && !isRefreshing
    val serverUpdateSummary = serverUpdate?.let {
        formatServerUpdateEntrySummary(it, resourceSearchEnabled, { key -> strings.text(key) })
    } ?: strings.text("检查服务端版本与更新")
    val usedRatio = if (stats.totalBytes > 0) (stats.usedBytes / stats.totalBytes).toFloat().coerceIn(0.02f, 1f) else 0f
    val freeBytes = (stats.totalBytes - stats.usedBytes).coerceAtLeast(0.0)

    ExpressiveTintedScaffold(
        title = strings.text("设置"),
        subtitle = host.ifBlank { strings.text("MoviePilot 实例配置") },
        onBack = onBack,
    ) {
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = {
                isRefreshing = true
                scope.launch { loadAll() }
            },
            modifier = Modifier.fillMaxSize(),
        ) {
            ProvideSkeletonShimmer {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            LazyColumn(
                state = listState,
                modifier = Modifier.widthIn(max = 860.dp).fillMaxSize(),
                contentPadding = PaddingValues(
                    start = margin,
                    end = margin,
                    top = 16.dp,
                    bottom = bottomOverlayInset + 28.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                // 1. 顶部实例存储卡（管理员）或个人账号绑定分组（普通成员）
                if (isAdmin) {
                    item {
                        CinematicPanel(padding = 16.dp) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Box(Modifier.size(8.dp).clip(CircleShape).background(colors.success))
                                        Text(host.ifBlank { "MoviePilot" }, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                                    }
                                    if (showInlineShimmer) {
                                        NativeSkeletonBlock(
                                            cornerRadius = 5.dp,
                                            role = SkeletonSurfaceRole.Bar,
                                            modifier = Modifier.size(width = 112.dp, height = 14.dp),
                                        )
                                    } else {
                                        Text(
                                            text = if (stats.totalBytes > 0) "${fmtStorage(stats.usedBytes)} / ${fmtStorage(stats.totalBytes)}" else "-- / --",
                                            color = colors.textPrimary,
                                            fontSize = 14.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                }
                                if (showInlineShimmer) {
                                    NativeSkeletonBlock(
                                        cornerRadius = 4.dp,
                                        role = SkeletonSurfaceRole.Bar,
                                        modifier = Modifier.fillMaxWidth().height(7.dp),
                                    )
                                } else {
                                    Box(modifier = Modifier.fillMaxWidth().height(7.dp).clip(CircleShape).background(colors.chipFill)) {
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth(usedRatio)
                                                .height(7.dp)
                                                .clip(CircleShape)
                                                .background(Brush.horizontalGradient(listOf(colors.accent, colors.pink))),
                                        )
                                    }
                                }
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    if (showInlineShimmer) {
                                        NativeSkeletonBlock(
                                            cornerRadius = 4.dp,
                                            role = SkeletonSurfaceRole.Bar,
                                            modifier = Modifier.size(width = 58.dp, height = 12.dp),
                                        )
                                        NativeSkeletonBlock(
                                            cornerRadius = 4.dp,
                                            role = SkeletonSurfaceRole.Bar,
                                            modifier = Modifier.size(width = 72.dp, height = 12.dp),
                                        )
                                    } else {
                                        Text(strings.text("• 已用 %@", "${(usedRatio * 100).roundToInt()}%"), color = colors.accent, fontSize = 12.sp)
                                        Text(strings.text("可用 %@", fmtStorage(freeBytes)), color = colors.textSecondary, fontSize = 12.sp)
                                    }
                                }
                            }
                        }
                    }

                    // 2. 并列快捷磁贴（开启资源搜索时展示 站点管理 / 用户管理 / 渠道授权；关闭时收敛为双列 用户管理 / 渠道授权）
                    item {
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            if (showSites) {
                                QuickTile(strings.text("站点管理"), strings.text("%d 启用", activeSitesCount), Icons.Outlined.Language, colors.success, Modifier.weight(1f), isLoading = showInlineShimmer, onClick = onOpenSites)
                            }
                            QuickTile(strings.text("用户管理"), strings.text("%d 位成员", usersCount), Icons.Outlined.Group, colors.accent, Modifier.weight(1f), isLoading = showInlineShimmer, onClick = onOpenUsers)
                            QuickTile(
                                title = strings.text("渠道授权"),
                                subtitle = if (authorizedCount > 0) strings.text("已绑 %d", authorizedCount) else strings.text("5分钟绑定码"),
                                icon = Icons.Outlined.Key,
                                dotColor = colors.success,
                                modifier = Modifier.weight(1f),
                                isLoading = showInlineShimmer,
                                onClick = onOpenChannelAuth,
                            )
                        }
                    }
                } else {
                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(strings.text("账号与绑定"), color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                            CinematicPanel(padding = 0.dp, showsShadow = false) {
                                Column {
                                    if (showSites) {
                                        SettingsRow(Icons.Outlined.Language, strings.text("站点管理"), strings.text("索引与流量"), onOpenSites)
                                    }
                                    SettingsRow(Icons.Outlined.Key, strings.text("渠道授权与绑定"), strings.text("生成 5 分钟机器人绑定码"), onOpenChannelAuth)
                                }
                            }
                        }
                    }
                }

                // 3. 基础分组列表（非管理员展示本机播放偏好，管理员额外包含媒体服务器管理及个人账号绑定）
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(strings.text("基础配置"), color = colors.textSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.padding(start = 6.dp))
                        CinematicPanel(padding = 0.dp, showsShadow = false) {
                            Column {
                                if (isAdmin) {
                                    if (resourceSearchEnabled) {
                                        SettingsRow(Icons.Outlined.Search, strings.text("订阅与搜索"), strings.text("站点范围 · 规则组"), onOpenSubscribeSearch)
                                        NativeSettingsDivider()
                                        SettingsRow(Icons.Outlined.Public, strings.text("媒体数据源"), strings.text("搜索与元数据来源"), onOpenMediaSources)
                                        NativeSettingsDivider()
                                        SettingsRow(Icons.Outlined.Download, strings.text("下载器"), "qBittorrent · Transmission · rTorrent", onOpenDownloaders)
                                        NativeSettingsDivider()
                                    }
                                    SettingsRow(Icons.Outlined.Dns, strings.text("媒体服务器"), strings.text("%d 个", mediaServersCount), onOpenMediaServers, isLoadingValue = showInlineShimmer)
                                    NativeSettingsDivider()
                                    SettingsRow(Icons.Outlined.Folder, strings.text("整理与目录"), strings.text("目录映射与刮削"), onOpenDirectories)
                                    NativeSettingsDivider()
                                }
                                SettingsRow(Icons.Outlined.PlayCircle, strings.text("播放偏好"), playbackPrefs.summaryText(strings), onOpenPlayback)
                                if (isAdmin) {
                                    NativeSettingsDivider()
                                    SettingsRow(Icons.Outlined.Settings, strings.text("高级设置"), strings.text("网络、更新与系统参数"), onOpenSystemSettings)
                                }
                            }
                        }
                        if (isAdmin) {
                            Text(
                                strings.text("底层代理、并发与高级系统参数请在 Web 管理台配置。"),
                                color = colors.textMuted,
                                fontSize = 12.sp,
                                modifier = Modifier.padding(start = 6.dp, top = 2.dp),
                            )
                        }
                    }
                }

                // 4. 通知与个性化
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(strings.text("通知与个性化"), color = colors.textSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.padding(start = 6.dp))
                        CinematicPanel(padding = 0.dp, showsShadow = false) {
                            Column {
                                val notifActive = systemNotifPrefs.systemBarNotificationsEnabled && osNotifGranted
                                NativeSettingsToggleRow(
                                    icon = Icons.Outlined.NotificationsActive,
                                    title = strings.text("手机通知栏提醒"),
                                    subtitle = when {
                                        notifActive -> strings.text("插件与系统消息自动推送到手机通知栏")
                                        systemNotifPrefs.systemBarNotificationsEnabled -> strings.text("需授予系统通知权限以在手机通知栏接收消息")
                                        else -> strings.text("已关闭本机状态栏消息提醒")
                                    },
                                    subtitleMaxLines = 2,
                                    checked = notifActive,
                                    onCheckedChange = { wantEnable ->
                                        if (!wantEnable) {
                                            systemNotifPrefs.updateEnabled(false)
                                        } else {
                                            osNotifGranted = hasAndroidSystemNotificationPermission(context)
                                            if (osNotifGranted) {
                                                systemNotifPrefs.updateEnabled(true)
                                            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !systemNotifPrefs.hasPromptedPermission) {
                                                systemNotifPrefs.updateEnabled(true)
                                                notifPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                                                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                                            ) {
                                                systemNotifPrefs.updateEnabled(true)
                                                notifPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                            } else {
                                                openSystemAppNotificationSettings(context)
                                            }
                                        }
                                    },
                                    bottomContent = if (notifActive) {
                                        {
                                            FlowRow(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                NativeAdaptivePill(
                                                    title = strings.text("插件通知"),
                                                    selected = systemNotifPrefs.includePluginNotifications,
                                                    onClick = {
                                                        systemNotifPrefs.updateIncludePlugin(!systemNotifPrefs.includePluginNotifications)
                                                    },
                                                )
                                                NativeAdaptivePill(
                                                    title = strings.text("MP 系统通知"),
                                                    selected = systemNotifPrefs.includeSystemNotifications,
                                                    onClick = {
                                                        systemNotifPrefs.updateIncludeSystem(!systemNotifPrefs.includeSystemNotifications)
                                                    },
                                                )
                                                if (onSendTestNotification != null) {
                                                    NativeAdaptivePill(
                                                        title = strings.text("测试通知"),
                                                        selected = false,
                                                        onClick = {
                                                            val ok = onSendTestNotification()
                                                            scope.launch {
                                                                snackbar?.showSnackbar(
                                                                    if (ok) strings.text("测试通知已发送到手机通知栏") else strings.text("请先在系统设置中开启通知权限"),
                                                                )
                                                            }
                                                        },
                                                    )
                                                }
                                            }
                                        }
                                    } else {
                                        null
                                    },
                                )
                                NativeSettingsDivider()
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                        Text(
                                            text = strings.text("锁屏后台保活"),
                                            color = colors.textPrimary,
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                        Text(
                                            text = if (keepAlivePrefs.backgroundKeepAliveEnabled) {
                                                strings.text("锁屏或退后台时以常驻通知持续同步消息，尽力维持后台 30 秒轮询，仍受系统限制")
                                            } else {
                                                strings.text("退后台后不再常驻通知，消息同步由 WorkManager 低频兜底")
                                            },
                                            color = colors.textMuted,
                                            fontSize = 12.sp,
                                        )
                                    }
                                    Switch(
                                        checked = keepAlivePrefs.backgroundKeepAliveEnabled,
                                        onCheckedChange = { enabled ->
                                            keepAlivePrefs.updateEnabled(enabled)
                                            scope.launch {
                                                snackbar?.showSnackbar(
                                                    if (enabled) {
                                                        strings.text("已开启锁屏后台保活：尽力同步消息并显示常驻通知，仍受系统后台限制")
                                                    } else {
                                                        strings.text("已关闭锁屏后台保活")
                                                    },
                                                )
                                            }
                                        },
                                        colors = SwitchDefaults.colors(
                                            checkedTrackColor = colors.accent,
                                            checkedThumbColor = colors.primaryButtonFg,
                                        ),
                                    )
                                }
                                NativeSettingsDivider()
                                if (isAdmin) {
                                    SettingsRow(Icons.Outlined.Notifications, strings.text("服务端通知渠道"), strings.text("%d 个已启用", notificationsCount), onOpenNotifications, isLoadingValue = showInlineShimmer)
                                    NativeSettingsDivider()
                                }
                                if (isAdmin || canShowFloatingAssistant) {
                                    SettingsRow(
                                        icon = Icons.Outlined.SmartToy,
                                        title = strings.text("智能助手"),
                                        value = if (isAdmin) {
                                            strings.text("悬浮开关、模型与音频")
                                        } else if (appearance.showAgentMascot) {
                                            strings.text("悬浮助手已开启")
                                        } else {
                                            strings.text("悬浮助手已关闭")
                                        },
                                        onClick = onOpenAssistantSettings,
                                    )
                                    NativeSettingsDivider()
                                }
                                NativeLanguageSettingsRow()
                                NativeSettingsDivider()
                                SettingsRow(Icons.Outlined.Palette, strings.text("外观与主题"), appearance.summaryText(strings), onOpenAppearance)
                                NativeSettingsDivider()
                                SettingsRow(
                                    icon = Icons.Outlined.CleaningServices,
                                    title = strings.text("清理 Vue 插件本地缓存"),
                                    value = strings.text("释放联邦分片缓存"),
                                    onClick = {
                                        AndroidPluginWebViewPool.resetForSessionChange()
                                        PluginRemoteDiskCache.clearAll(context)
                                        scope.launch { snackbar?.showSnackbar(strings.text("已清理 Vue 插件本地缓存")) }
                                    },
                                )
                            }
                        }
                    }
                }

                // 5. 客户端版本与更新（独立卡片分组，彻底消除嵌套面板与错位标题）
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(strings.text("客户端版本"), color = colors.textSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.padding(start = 6.dp))
                        AppUpdateSettingsPanel(
                            updateRepository = remember(context) { AppUpdateRepository(context) },
                            onAutomaticChecksChanged = onAutomaticAppUpdateChecksChanged,
                        )
                    }
                }

                // 6. 服务与账号
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(strings.text("服务与账号"), color = colors.textSecondary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.padding(start = 6.dp))
                        CinematicPanel(padding = 0.dp, showsShadow = false) {
                            Column {
                                if (isAdmin) {
                                    SettingsRow(Icons.Rounded.Refresh, strings.text("服务器更新"), serverUpdateSummary, onOpenServerUpdate)
                                    NativeSettingsDivider()
                                }
                                SettingsRow(Icons.Outlined.Key, strings.text("通行密钥"), strings.text("管理当前账号的登录密钥"), onClick = { showPasskeySettings = true })
                                if (canAuthorizeGitHub) {
                                    NativeSettingsDivider()
                                    SettingsRow(
                                        icon = Icons.Outlined.Key,
                                        title = strings.text("GitHub 授权"),
                                        value = "",
                                        onClick = { showGitHubAuthorization = true },
                                    )
                                }
                                if (onSwitchServer != null) {
                                    NativeSettingsDivider()
                                    SettingsRow(
                                        icon = Icons.Outlined.Dns,
                                        title = strings.text("切换服务"),
                                        value = serverUrl.ifBlank { strings.text("选择或连接其他 MoviePilot 实例") },
                                        onClick = onSwitchServer,
                                    )
                                }
                                NativeSettingsDivider()
                                NativeSettingsItemRow(
                                    icon = Icons.AutoMirrored.Rounded.Logout,
                                    title = strings.text("退出登录（%@）", userName),
                                    iconTint = colors.danger,
                                    iconContainerColor = colors.danger.copy(alpha = 0.14f),
                                    titleColor = colors.danger,
                                    onClick = {
                                        if (!onLogout()) scope.launch {
                                            snackbar?.showSnackbar(strings.text("退出失败，本机登录状态未能安全保存；请重试"))
                                        }
                                    },
                                    trailing = {},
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

@Composable
private fun QuickTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    dotColor: Color,
    modifier: Modifier = Modifier,
    isLoading: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(padding = 14.dp, modifier = modifier.clickable(onClick = onClick)) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(22.dp))
            Text(title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Box(Modifier.size(6.dp).clip(CircleShape).background(dotColor))
                if (isLoading) {
                    NativeSkeletonBlock(
                        cornerRadius = 4.dp,
                        role = SkeletonSurfaceRole.Bar,
                        modifier = Modifier.size(width = 48.dp, height = 11.dp),
                    )
                } else {
                    Text(subtitle, color = colors.textSecondary, fontSize = 11.sp, maxLines = 1)
                }
            }
        }
    }
}

/** 设置首页使用同一行样式显示图标、标题、可选状态和入口箭头。 */
@Composable
private fun SettingsRow(
    icon: ImageVector,
    title: String,
    value: String,
    onClick: () -> Unit,
    isLoadingValue: Boolean = false,
) {
    NativeSettingsItemRow(
        icon = icon,
        title = title,
        subtitle = value.takeIf { it.isNotBlank() },
        isLoadingSubtitle = isLoadingValue,
        onClick = onClick,
    )
}

/**
 * Android Material 3 Expressive 主题与外观中心：
 * 交互式实时预览舞台（染色顶栏 + 胶囊页签 + 流动波浪进度条 + 形变主播放钮）、
 * 深浅/跟随系统与 AMOLED 纯黑模式、5 套表现力主题色板、Android 12+ Material You 壁纸动态取色、
 * 播放封面动态取色、界面圆角尺度与底部导航栏风格自定义。
 */
@Composable
fun AppearanceSettingsScreen(onBack: () -> Unit) {
    val strings = rememberMoviePilotStrings()
    val colors = LocalMoviePilotColors.current
    val store = LocalAppearanceStore.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val paletteCols = if (LocalConfiguration.current.screenWidthDp >= 680) 3 else 2
    var previewPlaying by remember { mutableStateOf(true) }
    var previewProgress by remember { mutableStateOf(0.58f) }

    ExpressiveTintedScaffold(
        title = "主题与外观",
        subtitle = store.summaryText(strings),
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Refresh,
                contentDescription = "恢复默认外观",
                onClick = { store.resetToDefaults() },
            )
        },
    ) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(
            modifier = Modifier.widthIn(max = 860.dp).fillMaxSize(),
            contentPadding = PaddingValues(start = margin, end = margin, top = 16.dp, bottom = 56.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            // 1. 实时表现力预览舞台（可点击测试形变主钮与流动波浪进度条）
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("实时预览", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(colors.sheetRadiusDp.dp))
                            .background(colors.headerTint)
                            .border(0.8.dp, colors.divider, RoundedCornerShape(colors.sheetRadiusDp.dp)),
                    ) {
                        Column {
                            // 模拟染色顶栏 + 表现力胶囊页签
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp, vertical = 14.dp),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = "MoviePilot",
                                        color = colors.headerTitle,
                                        fontSize = 20.sp,
                                        fontWeight = FontWeight.ExtraBold,
                                    )
                                    NativeAdaptiveBadge(
                                        text = if (store.dynamicColorEnabled) "Material You" else store.currentPreset.titleZh,
                                        tint = colors.accent,
                                        filled = true,
                                    )
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(colors.accent)
                                            .padding(horizontal = 14.dp, vertical = 6.dp),
                                    ) {
                                        Text("发现", color = colors.primaryButtonFg, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                    }
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(if (colors.isDark) Color(0xFF0A1220).copy(alpha = 0.72f) else Color.White.copy(alpha = 0.75f))
                                            .padding(horizontal = 14.dp, vertical = 6.dp),
                                    ) {
                                        Text("订阅", color = colors.headerTitle, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(if (colors.isDark) Color(0xFF0A1220).copy(alpha = 0.72f) else Color.White.copy(alpha = 0.75f))
                                            .padding(horizontal = 14.dp, vertical = 6.dp),
                                    ) {
                                        Text("我的", color = colors.headerTitle, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(if (colors.isDark) Color(0xFF0A1220).copy(alpha = 0.72f) else Color.White.copy(alpha = 0.75f))
                                            .padding(horizontal = 14.dp, vertical = 6.dp),
                                    ) {
                                        Text("更多", color = colors.headerTitle, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }

                            // 模拟 28dp 圆角正文区 + 丝绒播控条预览
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(topStart = colors.sheetRadiusDp.dp, topEnd = colors.sheetRadiusDp.dp))
                                    .background(colors.sheetSurface)
                                    .padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(colors.cardRadiusDp.dp))
                                        .background(colors.playerTint)
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(
                                            text = "正在播放 · 交互预览",
                                            color = Color.White,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Bold,
                                        )
                                        ExpressiveWavySlider(
                                            value = previewProgress,
                                            onValueChange = { previewProgress = it },
                                            onValueChangeFinished = {},
                                            isPlaying = previewPlaying,
                                            activeColor = colors.playerAccent,
                                            inactiveColor = Color.White.copy(alpha = 0.28f),
                                            modifier = Modifier.height(22.dp),
                                        )
                                    }
                                    ExpressiveMorphingPlayButton(
                                        isPlaying = previewPlaying,
                                        onClick = { previewPlaying = !previewPlaying },
                                        containerColor = colors.playerAccent,
                                        contentColor = colors.playerOnAccent,
                                        width = 50.dp,
                                        height = 46.dp,
                                        iconSize = 24.dp,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 2. 外观模式 + AMOLED 纯黑开关
            item {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("显示模式", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                    val modes = listOf(
                        Triple(NativeAppearanceMode.Dark, "深色", Icons.Rounded.DarkMode),
                        Triple(NativeAppearanceMode.Light, "浅色", Icons.Rounded.LightMode),
                        Triple(NativeAppearanceMode.System, "跟随系统", Icons.Rounded.Contrast),
                    )
                    val selectedIdx = modes.indexOfFirst { it.first == store.mode }.coerceAtLeast(0)
                    NativeSegmentedControl(
                        options = modes.map { it.second },
                        selectedIndex = selectedIdx,
                        onSelect = { idx -> store.updateMode(modes[idx].first) },
                        icons = modes.map { it.third },
                    )
                    if (colors.isDark) {
                        CinematicPanel(padding = 16.dp) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text("AMOLED 纯黑模式", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                    Text("深色画布切换纯黑 #000000，极致对比与省电", color = colors.textMuted, fontSize = 12.sp)
                                }
                                Switch(
                                    checked = store.pureBlackDark,
                                    onCheckedChange = { store.updatePureBlackDark(it) },
                                    colors = SwitchDefaults.colors(
                                        checkedTrackColor = colors.accent,
                                        checkedThumbColor = colors.primaryButtonFg,
                                    ),
                                )
                            }
                        }
                    }
                }
            }

            // 3. 精选 Material 3 Expressive 主题色板（5 套高辨识度双色调色板，宽屏 3 列自适应）
            item {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("表现力主题色板", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                    ExpressivePalettes.all.chunked(paletteCols).forEach { row ->
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { preset ->
                                val selected = !store.dynamicColorEnabled && store.paletteId == preset.id
                                val tone = if (colors.isDark) preset.dark else preset.light
                                Box(
                                    modifier = Modifier
                                        .weight(1f)
                                        .clip(RoundedCornerShape(colors.cardRadiusDp.dp))
                                        .background(if (selected) colors.activeIndicator else colors.surfaceContainerLow)
                                        .border(
                                            width = if (selected) 1.8.dp else 0.7.dp,
                                            color = if (selected) colors.accent else colors.divider,
                                            shape = RoundedCornerShape(colors.cardRadiusDp.dp),
                                        )
                                        .clickable {
                                            store.updateDynamicColorEnabled(false)
                                            store.updatePalette(preset.id)
                                        }
                                        .padding(14.dp),
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    ) {
                                        // 四分色环徽章：染色顶栏 + 主色 + 播控丝绒 + 画布
                                        Box(modifier = Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                                            Canvas(modifier = Modifier.fillMaxSize()) {
                                                drawArc(tone.headerTint, 180f, 180f, true)
                                                drawArc(tone.primary, 0f, 110f, true)
                                                drawArc(tone.playerTint, 110f, 70f, true)
                                            }
                                            if (selected) {
                                                Box(
                                                    modifier = Modifier
                                                        .size(20.dp)
                                                        .clip(CircleShape)
                                                        .background(tone.primary),
                                                    contentAlignment = Alignment.Center,
                                                ) {
                                                    Icon(
                                                        Icons.Rounded.Check,
                                                        contentDescription = null,
                                                        tint = tone.primary.contrastingForeground(),
                                                        modifier = Modifier.size(13.dp),
                                                    )
                                                }
                                            }
                                        }
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                            Text(
                                                text = preset.titleZh,
                                                color = colors.textPrimary,
                                                fontSize = 14.sp,
                                                fontWeight = FontWeight.Bold,
                                                maxLines = 1,
                                            )
                                            Text(
                                                text = preset.subtitleZh,
                                                color = colors.textSecondary,
                                                fontSize = 11.sp,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                }
                            }
                            repeat(paletteCols - row.size) {
                                Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                }
            }

            // 4. 动态取色开关组（Material You 壁纸 + 播放封面自动着色）
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("动态配色引擎", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                    CinematicPanel(padding = 0.dp) {
                        Column {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 16.dp, vertical = 14.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Text("Material You 壁纸取色", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                            NativeAdaptiveBadge("Android 12+", tint = colors.accent)
                                        }
                                        Text("跟随系统壁纸自动生成表现力主题色", color = colors.textMuted, fontSize = 12.sp)
                                    }
                                    Switch(
                                        checked = store.dynamicColorEnabled,
                                        onCheckedChange = { store.updateDynamicColorEnabled(it) },
                                        colors = SwitchDefaults.colors(
                                            checkedTrackColor = colors.accent,
                                            checkedThumbColor = colors.primaryButtonFg,
                                        ),
                                    )
                                }
                                HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 16.dp))
                            }
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp, vertical = 14.dp),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text("播放封面动态取色", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                    Text("全屏播放与迷你条随封面自动着色", color = colors.textMuted, fontSize = 12.sp)
                                }
                                Switch(
                                    checked = store.albumArtDynamicColor,
                                    onCheckedChange = { store.updateAlbumArtDynamicColor(it) },
                                    colors = SwitchDefaults.colors(
                                        checkedTrackColor = colors.accent,
                                        checkedThumbColor = colors.primaryButtonFg,
                                    ),
                                )
                            }
                        }
                    }
                }
            }

            // 5. 界面形状与导航栏样式自定义
            item {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("形状与导航布局", color = colors.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                    CinematicPanel(padding = 16.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("卡片圆角尺度", color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                val cornerOptions = ExpressiveCornerStyle.entries
                                NativeSegmentedControl(
                                    options = cornerOptions.map { it.title },
                                    selectedIndex = cornerOptions.indexOf(store.cornerStyle).coerceAtLeast(0),
                                    onSelect = { idx -> store.updateCornerStyle(cornerOptions[idx]) },
                                )
                            }
                            HorizontalDivider(color = colors.divider)
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("底部导航栏形态", color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                val navOptions = ExpressiveNavBarStyle.entries
                                NativeSegmentedControl(
                                    options = navOptions.map { it.title },
                                    selectedIndex = navOptions.indexOf(store.navBarStyle).coerceAtLeast(0),
                                    onSelect = { idx -> store.updateNavBarStyle(navOptions[idx]) },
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

/**
 * 判定插件是否声明使用模块联邦（`render_mode == "vue"`）组件自渲染：
 * 联邦组件插件自带标题栏与关闭（`@close`）退出按钮；传统 MoviePilot JSON（`vuetify`）插件由宿主负责顶栏与返回按钮。
 */
fun isDetectedFederationVuePlugin(
    pluginRenderMode: String,
    pageJson: String? = null,
    formJson: String? = null,
): Boolean {
    fun declaresVue(raw: String?): Boolean {
        if (raw.isNullOrBlank()) return false
        val compact = raw.filterNot { it.isWhitespace() }
        return compact.contains("\"render_mode\":\"vue\"", ignoreCase = true)
    }
    return pluginRenderMode.equals("vue", ignoreCase = true) ||
        declaresVue(pageJson) ||
        declaresVue(formJson)
}

/**
 * 判定当前插件详情页是否应隐藏 App 自身的顶栏与返回退出按钮：
 * - 已安装的模块联邦插件（`detectedVuePlugin == true`）且未回退旧版网页壳时隐藏 App 顶栏，交由插件自身退出按钮与系统侧滑返回处理，为上方腾出显示空间；
 * - 未安装插件、传统 `vuetify` 自渲染插件（含手动切换兼容网页模式）及回退旧版 `moviepilot.chrome` v1 壳时，均由 App 显示顶栏与返回退出按钮。
 */
fun shouldHideAppPluginTopBar(
    isInstalled: Boolean,
    detectedVuePlugin: Boolean,
    usingLegacyFallback: Boolean = false,
): Boolean = isInstalled && detectedVuePlugin && !usingLegacyFallback

/**
 * Android 原生插件中心：
 * 支持 HorizontalPager 左右手势在「已安装 / 插件市场」之间丝滑切换、关键词搜索、下拉刷新，
 * 市场一键安装与在线更新（`GET /api/v1/plugin/install/{id}`），
 * 图标回退统一使用官方 `logo_plugin`，点击任意插件进入 `PluginDetailScreen`。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class, ExperimentalFoundationApi::class)
@Composable
fun PluginsCenterScreen(
    repository: MoviePilotRepository,
    initialInstalledOnly: Boolean = true,
    onBack: () -> Unit,
    onOpenPluginDetail: (PluginItemDto, Boolean) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val pagerState = rememberPagerState(initialPage = if (initialInstalledOnly) 0 else 1, pageCount = { 2 })

    val pluginSession by repository.pluginFormSession.collectAsState()
    val installedListSync by repository.pluginInstalledListSync.collectAsState()
    val initialInstalledCache = remember(repository, pluginSession) { repository.installedPluginSnapshot(pluginSession) }
    val initialMarketCache = remember(repository, pluginSession) { repository.cachedMarketPlugins }
    var marketPlugins by remember(repository, pluginSession) { mutableStateOf(initialMarketCache.orEmpty()) }
    // 尚未取得快照不等于市场为空；失败请求不能清掉恢复的筛选选择。
    var hasMarketSnapshot by remember(repository, pluginSession) { mutableStateOf(initialMarketCache != null) }
    var marketSnapshotIsFresh by remember(repository, pluginSession) { mutableStateOf(initialMarketCache != null) }
    var completedUpdateIds by remember(repository, pluginSession) { mutableStateOf<Set<String>>(emptySet()) }
    var readState by remember(repository, pluginSession) { mutableStateOf(PluginCenterReadState()) }
    var startedInitialRead by remember(repository, pluginSession) { mutableStateOf(false) }
    var isLoadingInstalled by remember(repository, pluginSession) { mutableStateOf(initialInstalledCache == null) }
    var isLoadingMarket by remember(repository, pluginSession) { mutableStateOf(initialMarketCache == null) }
    var isRefreshing by remember(repository, pluginSession) { mutableStateOf(false) }
    var isRefreshingUpstream by remember(repository, pluginSession) { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    val facetSession by repository.session.collectAsState()
    val facetScope = (facetSession as? SessionState.Authenticated)?.let {
        Triple(it.serverUrl, it.identity.id, it.identity.name)
    }
    val orderPrefs = remember(context) { context.getSharedPreferences("installed_plugin_order", Context.MODE_PRIVATE) }
    val orderKey = remember(facetScope) { facetScope?.let { JSONArray(it.toList()).toString() } }
    var savedOrder by remember(orderKey, pluginSession) {
        mutableStateOf(runCatching {
            val ids = JSONArray(orderKey?.let { orderPrefs.getString(it, null) } ?: "[]")
            List(ids.length()) { ids.getString(it) }
        }.getOrDefault(emptyList()))
    }
    fun saveOrder(ids: List<String>) {
        if (orderKey == null || pluginSession?.let(repository::isPluginFormSessionCurrent) != true) return
        savedOrder = ids
        orderPrefs.edit().putString(orderKey, JSONArray(ids).toString()).apply()
    }
    val facetSelectionSaver = remember {
        listSaver<Set<String>, String>(save = { it.toList() }, restore = { it.toSet() })
    }
    var selectedMarketAuthors by rememberSaveable(facetScope, stateSaver = facetSelectionSaver) { mutableStateOf<Set<String>>(emptySet()) }
    var selectedMarketLabels by rememberSaveable(facetScope, stateSaver = facetSelectionSaver) { mutableStateOf<Set<String>>(emptySet()) }
    var selectedMarketRepositories by rememberSaveable(facetScope, stateSaver = facetSelectionSaver) { mutableStateOf<Set<String>>(emptySet()) }
    var openMarketFacetMenu by remember(facetScope) { mutableStateOf<String?>(null) }
    var installedSort by remember(facetScope) { mutableStateOf("default") }
    var marketSort by remember { mutableStateOf("default") }
    val sortMode = if (pagerState.currentPage == 0) installedSort else marketSort
    var showSortMenu by remember { mutableStateOf(false) }
    val installingIds = remember { mutableStateMapOf<String, Boolean>() }
    var actionSheetPlugin by remember(facetSession) { mutableStateOf<PluginItemDto?>(null) }
    var managementTarget by remember(facetSession) { mutableStateOf<PluginManagementTarget?>(null) }
    var advancedMenuExpanded by remember(actionSheetPlugin?.id) { mutableStateOf(false) }
    var marketInstallSheetPlugin by remember { mutableStateOf<PluginItemDto?>(null) }
    var logSheetPlugin by remember { mutableStateOf<PluginItemDto?>(null) }
    var pendingResetPlugin by remember { mutableStateOf<PluginItemDto?>(null) }
    var pendingUninstallPlugin by remember { mutableStateOf<PluginItemDto?>(null) }

    // 只投影仓库已接纳的权威列表。网络返回值不直接写界面，也不把 UI 投影回写为权威缓存。
    // 因而即使 reloadBoth 的市场请求较慢、列表失败或被新读取取代，也无法回放旧 state。
    val authoritativeInstalled = installedListSync?.takeIf { it.session == pluginSession }?.snapshot
        ?: initialInstalledCache.orEmpty()
    val installedOrder = remember(savedOrder, authoritativeInstalled) {
        mergeInstalledPluginOrder(savedOrder, authoritativeInstalled.map { it.id })
    }
    LaunchedEffect(orderKey, pluginSession, installedOrder) {
        if (installedOrder != savedOrder) saveOrder(installedOrder)
    }
    val installedPlugins = remember(authoritativeInstalled, marketPlugins, marketSnapshotIsFresh, completedUpdateIds, installedOrder) {
        com.moviepilot.rustbridge.PluginUpdateReconciler.reconcileInstalledUpdates(
            installed = authoritativeInstalled,
            freshMarket = marketPlugins.takeIf { marketSnapshotIsFresh },
            fallbackMarket = marketPlugins,
            completedUpdateIds = completedUpdateIds,
        ).associateBy { it.id }.let { byId -> installedOrder.mapNotNull(byId::get) }
    }

    suspend fun readLists(installed: Boolean, market: Boolean, forceRefresh: Boolean): Boolean {
        val expectedSession = pluginSession ?: return false
        if (!repository.isPluginFormSessionCurrent(expectedSession)) return false
        val (next, ticket) = readState.begin(installed, market)
        readState = next
        isRefreshing = true
        if (installed) isLoadingInstalled = true
        if (market) isLoadingMarket = true
        var successful = false
        var accepted = true
        try {
            val (loadedInstalled, loadedMarket) = coroutineScope {
                val installedRead = async {
                    if (installed) repository.fetchPluginsOrNull(installedOnly = true, forceRefresh = forceRefresh) else null
                }
                val marketRead = async {
                    if (market) repository.fetchPluginsOrNull(installedOnly = false, forceRefresh = forceRefresh) else null
                }
                installedRead.await() to marketRead.await()
            }
            if (!repository.isPluginFormSessionCurrent(expectedSession)) return false
            successful = (!installed || loadedInstalled != null) && (!market || loadedMarket != null)
            if (readState.acceptsMarket(ticket)) {
                marketSnapshotIsFresh = loadedMarket != null
                if (loadedMarket != null) {
                    marketPlugins = loadedMarket
                    hasMarketSnapshot = true
                    completedUpdateIds = emptySet()
                }
            } else if (market) accepted = false
        } finally {
            // 取消也释放本次票据；旧页面/旧认证代次不能触碰新页面的状态。
            if (repository.isPluginFormSessionCurrent(expectedSession)) {
                readState = readState.finish(ticket)
                isLoadingInstalled = readState.isLoadingInstalled
                isLoadingMarket = readState.isLoadingMarket
                isRefreshing = readState.isRefreshing
            }
        }
        return successful && accepted
    }

    suspend fun loadTab(installedOnly: Boolean, forceRefresh: Boolean = true) {
        readLists(installed = installedOnly, market = !installedOnly, forceRefresh = forceRefresh)
    }

    suspend fun reloadBoth(
        forceRefresh: Boolean = false,
        updatedPluginId: String? = null,
        updatedSourcePluginId: String = "",
    ): Boolean {
        if (!updatedPluginId.isNullOrBlank()) {
            completedUpdateIds = completedUpdateIds + buildSet {
                add(updatedPluginId.trim())
                updatedSourcePluginId.trim().takeIf { it.isNotEmpty() }?.let(::add)
            }
            marketPlugins = com.moviepilot.rustbridge.PluginUpdateReconciler.markPluginUpdated(
                items = marketPlugins,
                pluginId = updatedPluginId,
                sourcePluginId = updatedSourcePluginId,
            )
        }
        return readLists(installed = true, market = true, forceRefresh = forceRefresh)
    }

    /** 等待服务端刷新上游插件仓库结束，再强制同步市场和已安装快照。 */
    suspend fun refreshUpstreamPluginMarket(): Boolean {
        if (isRefreshingUpstream) return false
        val expectedAuth = facetSession as? SessionState.Authenticated ?: return false
        isRefreshingUpstream = true
        isRefreshing = true
        try {
            val previousFinishedAt = repository.fetchScheduledServices(expectedAuth)
                .firstOrNull { it.id == "plugin_market_refresh" }?.progressFinishedAt
            val started = repository.authedRequest(
                segments = listOf("system", "runscheduler"),
                query = listOf("jobid" to "plugin_market_refresh"),
                expectedSession = expectedAuth,
            ).getOrNull()?.status in 200..299
            if (!started) throw IllegalStateException("无法启动上游插件仓库刷新")

            var sawRunning = false
            var completed = false
            for (attempt in 0 until 300) {
                delay(1_000)
                if (repository.session.value != expectedAuth) return false
                val task = repository.fetchScheduledServices(expectedAuth)
                    .firstOrNull { it.id == "plugin_market_refresh" }
                val running = task?.isRunning == true || task?.progressEnabled == true
                if (running) sawRunning = true
                val completedSinceRequest = !task?.progressFinishedAt.isNullOrBlank() &&
                    task?.progressFinishedAt != previousFinishedAt
                if (sawRunning && !running || completedSinceRequest) {
                    if (task?.progressSuccess == false) {
                        throw IllegalStateException(task.progressError.ifBlank { "上游插件仓库刷新失败" })
                    }
                    completed = true
                    break
                }
            }
            if (!completed) throw IllegalStateException("等待上游插件仓库刷新超时")
            if (repository.session.value != expectedAuth) return false
            if (!reloadBoth(forceRefresh = true)) throw IllegalStateException("插件列表刷新失败")
            snackbar?.showSnackbar("上游插件仓库已刷新，插件列表已更新")
            return true
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            snackbar?.showSnackbar("刷新插件仓库失败，请稍后重试")
            return false
        } finally {
            isRefreshingUpstream = false
            isRefreshing = readState.isRefreshing
        }
    }

    LaunchedEffect(repository, pluginSession, installedListSync?.revision ?: 0L) {
        val currentSession = pluginSession ?: return@LaunchedEffect
        val sync = repository.pluginInstalledListSync.value?.takeIf { it.session == currentSession }
        if (!startedInitialRead || sync?.isPending == true) {
            startedInitialRead = true
            val needsInstalled = initialInstalledCache == null || sync?.isPending == true
            val needsMarket = !hasMarketSnapshot
            if (needsInstalled || needsMarket) {
                readLists(installed = needsInstalled, market = needsMarket, forceRefresh = sync?.isPending == true)
            }
        }
    }

    val marketAuthors = remember(marketPlugins) { pluginMarketAuthorOptions(marketPlugins) }
    val marketLabels = remember(marketPlugins) { pluginMarketLabelOptions(marketPlugins) }
    val marketRepositories = remember(marketPlugins) { pluginMarketRepositoryOptions(marketPlugins) }
    val hasMarketFacetFilters = selectedMarketAuthors.isNotEmpty() ||
        selectedMarketLabels.isNotEmpty() || selectedMarketRepositories.isNotEmpty()

    LaunchedEffect(hasMarketSnapshot, marketAuthors, marketLabels, marketRepositories) {
        if (hasMarketSnapshot) {
            selectedMarketAuthors = selectedMarketAuthors intersect marketAuthors.toSet()
            selectedMarketLabels = selectedMarketLabels intersect marketLabels.toSet()
            selectedMarketRepositories = selectedMarketRepositories intersect marketRepositories.map { it.key }.toSet()
        }
    }

    val installedTabTitle = if (isLoadingInstalled && installedPlugins.isEmpty()) "已安装" else "已安装 (${installedPlugins.size})"
    val marketTabTitle = if (isLoadingMarket && marketPlugins.isEmpty()) "插件市场" else "插件市场 (${marketPlugins.size})"

    val sortOptions = remember {
        listOf(
            "default" to "默认顺序",
            "latest" to "最新发布",
            "installs" to "安装量最高",
            "rating" to "评分最高",
            "name" to "名称排序",
        )
    }

    @Composable
    fun MarketFacetPill(
        key: String,
        title: String,
        options: List<Pair<String, String>>,
        selection: Set<String>,
        onSelectionChange: (Set<String>) -> Unit,
    ) {
        val expanded = openMarketFacetMenu == key
        val active = selection.isNotEmpty()
        Box {
            NativeAdaptivePill(
                title = if (active) "$title ${selection.size}" else title,
                selected = active || expanded,
                icon = Icons.Rounded.KeyboardArrowDown,
                onClick = { openMarketFacetMenu = if (expanded) null else key },
            )
            DropdownMenu(
                expanded = expanded,
                onDismissRequest = { if (openMarketFacetMenu == key) openMarketFacetMenu = null },
                modifier = Modifier.heightIn(max = 360.dp),
            ) {
                if (options.isEmpty()) {
                    DropdownMenuItem(
                        text = { Text("暂无可选项", color = colors.textMuted) },
                        enabled = false,
                        onClick = {},
                    )
                } else {
                    options.forEach { (value, label) ->
                        val selected = value in selection
                        DropdownMenuItem(
                            text = { Text(label, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal) },
                            trailingIcon = if (selected) {
                                { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp)) }
                            } else null,
                            onClick = {
                                onSelectionChange(if (selected) selection - value else selection + value)
                            },
                        )
                    }
                    if (active) {
                        HorizontalDivider()
                        DropdownMenuItem(
                            text = { Text("清空$title", color = colors.danger) },
                            onClick = {
                                onSelectionChange(emptySet())
                                openMarketFacetMenu = null
                            },
                        )
                    }
                }
            }
        }
    }

    ExpressiveTintedScaffold(
        title = "插件中心",
        onBack = onBack,
        actions = {
            Box {
                ExpressiveHeaderActionButton(
                    icon = Icons.Rounded.Tune,
                    contentDescription = "插件排序",
                    onClick = { showSortMenu = true },
                )
                DropdownMenu(
                    expanded = showSortMenu,
                    onDismissRequest = { showSortMenu = false },
                ) {
                    sortOptions.forEach { (key, label) ->
                        DropdownMenuItem(
                            text = {
                                val title = if (pagerState.currentPage == 0 && key == "default") "自定义顺序（长按拖动）" else label
                                Text(title, fontWeight = if (sortMode == key) FontWeight.Bold else FontWeight.Normal)
                            },
                            trailingIcon = if (sortMode == key) {
                                { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent) }
                            } else {
                                null
                            },
                            onClick = {
                                if (pagerState.currentPage == 0) installedSort = key else marketSort = key
                                showSortMenu = false
                            },
                        )
                    }
                }
            }
        },
        headerExtra = {
            ExpressivePillTabRow(
                tabs = listOf(installedTabTitle, marketTabTitle),
                selectedIndex = pagerState.currentPage,
                onSelect = { idx -> scope.launch { pagerState.animateScrollToPage(idx) } },
                onTintedHeader = true,
            )
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Spacer(Modifier.height(14.dp))
            // 搜索栏
            CinematicPanel(padding = 12.dp, cornerRadius = 22.dp, showsShadow = false, modifier = Modifier.padding(horizontal = margin)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                    Box(modifier = Modifier.weight(1f)) {
                        if (searchQuery.isEmpty()) Text("搜索插件名称、作者或标签", color = colors.textMuted, fontSize = 14.sp)
                        BasicTextField(
                            value = searchQuery,
                            onValueChange = { searchQuery = it },
                            singleLine = true,
                            textStyle = TextStyle(color = colors.textPrimary, fontSize = 14.sp),
                            cursorBrush = SolidColor(colors.accent),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (searchQuery.isNotEmpty()) {
                        IconButton(onClick = { searchQuery = "" }, modifier = Modifier.size(22.dp)) {
                            Icon(Icons.Rounded.Close, contentDescription = "清除", tint = colors.textMuted, modifier = Modifier.size(16.dp))
                        }
                    }
                }
            }

            Spacer(Modifier.height(12.dp))

            if (pagerState.currentPage == 1) {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = margin),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    item {
                        MarketFacetPill("author", "作者", marketAuthors.map { it to it }, selectedMarketAuthors) {
                            selectedMarketAuthors = it
                        }
                    }
                    item {
                        MarketFacetPill("label", "标签", marketLabels.map { it to it }, selectedMarketLabels) {
                            selectedMarketLabels = it
                        }
                    }
                    item {
                        MarketFacetPill("repository", "仓库", marketRepositories.map { it.key to it.label }, selectedMarketRepositories) {
                            selectedMarketRepositories = it
                        }
                    }
                    if ((facetSession as? SessionState.Authenticated)?.identity?.isSuperuser == true) {
                        item(key = "refresh_upstream_plugin_market") {
                            IconButton(
                                enabled = !isRefreshingUpstream && !isRefreshing,
                                onClick = { scope.launch { refreshUpstreamPluginMarket() } },
                            ) {
                                if (isRefreshingUpstream) {
                                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                                } else {
                                    Icon(Icons.Rounded.Refresh, contentDescription = "刷新上游插件仓库", tint = colors.accent)
                                }
                            }
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }

            HorizontalPager(state = pagerState, modifier = Modifier.weight(1f)) { pageIdx ->
                val raw = if (pageIdx == 0) installedPlugins else marketPlugins
                val pageSort = if (pageIdx == 0) installedSort else marketSort
                val filtered = remember(raw, searchQuery, pageSort, selectedMarketAuthors, selectedMarketLabels, selectedMarketRepositories) {
                    val q = searchQuery.trim().lowercase()
                    val searched = if (q.isEmpty()) raw else raw.filter { p ->
                        p.name.lowercase().contains(q) ||
                            p.desc.lowercase().contains(q) ||
                            p.author.lowercase().contains(q) ||
                            p.labels.any { it.lowercase().contains(q) }
                    }
                    val faceted = if (pageIdx == 1) {
                        filterPluginMarketItems(
                            items = searched,
                            authors = selectedMarketAuthors,
                            labels = selectedMarketLabels,
                            repositories = selectedMarketRepositories,
                        )
                    } else searched
                    when (pageSort) {
                        "latest" -> faceted.sortedWith { a, b ->
                            when {
                                a.addTime > 0 && b.addTime > 0 && a.addTime != b.addTime -> a.addTime.compareTo(b.addTime)
                                a.addTime > 0 && b.addTime <= 0 -> -1
                                a.addTime <= 0 && b.addTime > 0 -> 1
                                else -> a.name.compareTo(b.name, ignoreCase = true)
                            }
                        }
                        "installs" -> faceted.sortedByDescending { it.installCount }
                        "rating" -> faceted.sortedByDescending { it.averageRating }
                        "name" -> faceted.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
                        else -> faceted
                    }
                }
                PullToRefreshBox(
                    isRefreshing = isRefreshing,
                    onRefresh = {
                        isRefreshing = true
                        scope.launch { loadTab(pageIdx == 0) }
                    },
                    modifier = Modifier.fillMaxSize(),
                ) {
                    val pageLoading = if (pageIdx == 0) {
                        isLoadingInstalled && installedPlugins.isEmpty()
                    } else {
                        isLoadingMarket && marketPlugins.isEmpty()
                    }
                    if (pageLoading) {
                        NativeCardListSkeleton(
                            style = SkeletonCardStyle.PluginCard,
                            count = 5,
                            contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 28.dp),
                        )
                    } else {
                        val listState = rememberLazyListState()
                        val reorderState = rememberReorderableLazyListState(
                            listState,
                            scrollThresholdPadding = PaddingValues(bottom = bottomOverlayInset),
                        ) { from, to ->
                            val visible = filtered.map { it.id }
                            val source = from.key as String
                            val target = to.key as String
                            if (source != target && source in visible && target in visible) {
                                saveOrder(moveInstalledPlugin(installedOrder, visible, source, target))
                                installedSort = "default"
                            }
                        }
                        LazyColumn(
                            state = listState,
                            contentPadding = PaddingValues(start = margin, end = margin, bottom = bottomOverlayInset + 28.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                            modifier = Modifier.fillMaxSize(),
                        ) {
                            if (filtered.isEmpty()) {
                                item {
                                    CinematicPanel(padding = 24.dp, showsShadow = false) {
                                        Column(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalAlignment = Alignment.CenterHorizontally,
                                            verticalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            Icon(Icons.Rounded.Extension, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(36.dp))
                                            Text(
                                                text = if (searchQuery.isNotBlank() || (pageIdx == 1 && hasMarketFacetFilters)) "未找到匹配的插件" else if (pageIdx == 0) "暂未安装插件" else "暂无可用市场插件",
                                                color = colors.textPrimary,
                                                fontSize = 15.sp,
                                                fontWeight = FontWeight.Bold,
                                            )
                                            Text(
                                                text = if (pageIdx == 1 && hasMarketFacetFilters) "可调整作者、标签或仓库条件后重试。" else if (searchQuery.isNotBlank()) "可尝试其他插件名称、作者或标签关键词。" else if (pageIdx == 0) "切换至「插件市场」即可一键安装官方与社区插件。" else "下拉可重新同步插件仓库。",
                                                color = colors.textSecondary,
                                                fontSize = 12.5.sp,
                                            )
                                        }
                                    }
                                }
                            }
                            items(filtered, key = { it.id }) { plugin ->
                                val isInstalling = installingIds[plugin.id] == true
                                @Composable
                                fun Card(cardModifier: Modifier) = PluginCardItem(
                                    modifier = cardModifier,
                                    plugin = plugin,
                                    authorAvatarUrl = repository.resolveImageUrl(
                                        resolvePluginAuthorAvatarUrl(plugin.authorUrl, plugin.author),
                                        maxWidth = 64,
                                    ),
                                    isInstalledContext = pageIdx == 0,
                                    isInstalling = isInstalling,
                                    onCardClick = {
                                        if (pageIdx == 1) {
                                            val installedMatch = installedPlugins.find { it.id.equals(plugin.id, ignoreCase = true) }
                                            marketInstallSheetPlugin = plugin.copy(
                                                installed = plugin.installed || installedMatch != null,
                                                hasUpdate = plugin.hasUpdate || installedMatch?.hasUpdate == true,
                                            )
                                        } else {
                                            onOpenPluginDetail(plugin, false)
                                        }
                                    },
                                    onCardLongClick = if (pageIdx == 1 && plugin.installed) ({
                                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                        actionSheetPlugin = plugin
                                    }) else null,
                                    onInstallOrUpdate = {
                                        scope.launch {
                                            installingIds[plugin.id] = true
                                            val (ok, msg) = repository.installPlugin(
                                                pluginId = plugin.id,
                                                repoUrl = plugin.repoUrl,
                                                force = plugin.hasUpdate || plugin.installed,
                                            )
                                            if (ok) {
                                                reloadBoth(
                                                    forceRefresh = true,
                                                    updatedPluginId = plugin.id,
                                                    updatedSourcePluginId = plugin.sourcePluginId,
                                                )
                                            }
                                            installingIds.remove(plugin.id)
                                            snackbar?.showSnackbar(msg)
                                        }
                                    },
                                    onMoreClick = { actionSheetPlugin = plugin },
                                )
                                if (pageIdx == 0) {
                                    ReorderableItem(reorderState, key = plugin.id) { dragging ->
                                        val handle = Modifier.longPressDraggableHandle(
                                            onDragStarted = { haptic.performHapticFeedback(HapticFeedbackType.LongPress) },
                                        )
                                        Card(if (dragging) handle.border(2.dp, colors.accent, RoundedCornerShape(colors.cardRadiusDp.dp)) else handle)
                                    }
                                } else Card(Modifier)
                            }
                        }
                    }
                }
            }
        }
    }

    // 插件卡片原生菜单：补齐网页关于、分身与高级操作，保持低频功能折叠和小屏滚动。
    actionSheetPlugin?.let { plugin ->
        val isInstalling = installingIds[plugin.id] == true
        val canManage = (facetSession as? SessionState.Authenticated)?.identity?.isSuperuser == true
        val runtimeAvailable = pluginRuntimeActionsAvailable(plugin) && !isInstalling
        val validHomeUrl = safePluginExternalUrl(plugin.repoUrl) ?: safePluginExternalUrl(plugin.authorUrl)
        fun openManagement(page: PluginManagementPage) {
            actionSheetPlugin = null
            managementTarget = PluginManagementTarget(plugin, page)
        }
        NativeGlassSheet(onDismissRequest = { actionSheetPlugin = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    NativeNetworkEntityLogo(
                        imageUrl = plugin.icon,
                        kind = "plugin",
                        value = plugin.name,
                        size = 44.dp,
                        cornerRadius = 12.dp,
                    )
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(plugin.name, color = colors.textPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(
                            "v${plugin.version} · ${plugin.author.ifBlank { "MoviePilot" }}",
                            color = colors.textSecondary,
                            fontSize = 12.5.sp,
                            maxLines = 1,
                        )
                    }
                    NativeAdaptiveBadge(
                        if (plugin.state) "已启用" else "未启用",
                        tint = if (plugin.state) colors.success else colors.textMuted,
                    )
                }

                CinematicPanel(padding = 4.dp, showsShadow = false) {
                    Column {
                        PluginSheetActionRow(
                            icon = Icons.Rounded.Info,
                            title = "关于",
                            onClick = { openManagement(PluginManagementPage.About) },
                        )
                        HorizontalDivider(color = colors.divider)
                        if (plugin.hasPage) {
                            PluginSheetActionRow(
                                icon = Icons.Rounded.Extension,
                                title = "打开数据页",
                                tint = colors.accent,
                                enabled = runtimeAvailable,
                                onClick = {
                                    actionSheetPlugin = null
                                    onOpenPluginDetail(plugin, false)
                                },
                            )
                            HorizontalDivider(color = colors.divider)
                        }
                        PluginSheetActionRow(
                            icon = Icons.Rounded.Build,
                            title = if (advancedMenuExpanded) "高级操作 · 收起" else "高级操作 · 展开",
                            onClick = { advancedMenuExpanded = !advancedMenuExpanded },
                        )
                        if (advancedMenuExpanded) {
                            PluginSheetActionRow(
                                icon = Icons.Rounded.Extension,
                                title = "运行能力",
                                onClick = { openManagement(PluginManagementPage.Capabilities) },
                            )
                            PluginSheetActionRow(
                                icon = Icons.Rounded.Description,
                                title = "数据摘要",
                                onClick = { openManagement(PluginManagementPage.DataSummary) },
                            )
                            PluginSheetActionRow(
                                icon = Icons.Rounded.Tune,
                                title = "实例管理",
                                onClick = { openManagement(PluginManagementPage.Instances) },
                            )
                            PluginSheetActionRow(
                                icon = Icons.Rounded.Refresh,
                                title = "重新加载插件",
                                enabled = canManage && !isInstalling,
                                onClick = {
                                    actionSheetPlugin = null
                                    scope.launch {
                                        installingIds[plugin.id] = true
                                        try {
                                            val (ok, msg) = repository.reloadPlugin(plugin.id)
                                            if (ok) reloadBoth(forceRefresh = true)
                                            snackbar?.showSnackbar(msg)
                                        } finally {
                                            installingIds.remove(plugin.id)
                                        }
                                    }
                                },
                            )
                        }
                        HorizontalDivider(color = colors.divider)
                        PluginSheetActionRow(
                            icon = Icons.Rounded.Tune,
                            title = "参数配置",
                            enabled = canManage && runtimeAvailable,
                            onClick = {
                                actionSheetPlugin = null
                                onOpenPluginDetail(plugin, true)
                            },
                        )
                        HorizontalDivider(color = colors.divider)
                        PluginSheetActionRow(
                            icon = Icons.Rounded.Description,
                            title = "查看插件日志",
                            onClick = {
                                actionSheetPlugin = null
                                logSheetPlugin = plugin
                            },
                        )
                        HorizontalDivider(color = colors.divider)
                        PluginSheetActionRow(
                            icon = Icons.Rounded.ContentCopy,
                            title = "分身",
                            enabled = canManage && runtimeAvailable,
                            onClick = { openManagement(PluginManagementPage.Clone) },
                        )
                        if (plugin.hasUpdate) {
                            HorizontalDivider(color = colors.divider)
                            PluginSheetActionRow(
                                icon = Icons.Rounded.Download,
                                title = "更新插件版本",
                                tint = colors.warning,
                                enabled = canManage && !isInstalling,
                                onClick = {
                                    actionSheetPlugin = null
                                    if (!isInstalling) {
                                        scope.launch {
                                            installingIds[plugin.id] = true
                                            val (ok, msg) = repository.installPlugin(
                                                pluginId = plugin.id,
                                                repoUrl = plugin.repoUrl,
                                                force = true,
                                            )
                                            if (ok) {
                                                reloadBoth(
                                                    forceRefresh = true,
                                                    updatedPluginId = plugin.id,
                                                    updatedSourcePluginId = plugin.sourcePluginId,
                                                )
                                            }
                                            installingIds.remove(plugin.id)
                                            snackbar?.showSnackbar(msg)
                                        }
                                    }
                                },
                            )
                        }
                        if (!plugin.hasUpdate) {
                            HorizontalDivider(color = colors.divider)
                            PluginSheetActionRow(
                                icon = Icons.Rounded.History,
                                title = "版本历史",
                                onClick = { openManagement(PluginManagementPage.History) },
                            )
                        }
                        if (validHomeUrl != null) {
                            HorizontalDivider(color = colors.divider)
                            PluginSheetActionRow(
                                icon = Icons.Rounded.OpenInNew,
                                title = "项目主页",
                                onClick = {
                                    actionSheetPlugin = null
                                    runCatching {
                                        context.startActivity(
                                            Intent(Intent.ACTION_VIEW, Uri.parse(validHomeUrl)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                                        )
                                    }
                                },
                            )
                        }
                        HorizontalDivider(color = colors.divider)
                        PluginSheetActionRow(
                            icon = Icons.Rounded.RestartAlt,
                            title = "重置插件数据",
                            tint = colors.warning,
                            enabled = canManage && runtimeAvailable,
                            onClick = {
                                actionSheetPlugin = null
                                pendingResetPlugin = plugin
                            },
                        )
                        HorizontalDivider(color = colors.divider)
                        PluginSheetActionRow(
                            icon = Icons.Rounded.Delete,
                            title = "卸载此插件",
                            tint = colors.danger,
                            isDanger = true,
                            enabled = canManage && !isInstalling,
                            onClick = {
                                actionSheetPlugin = null
                                pendingUninstallPlugin = plugin
                            },
                        )
                    }
                }
                Spacer(Modifier.height(14.dp))
            }
        }
    }

    managementTarget?.let { target ->
        PluginManagementSheet(
            plugin = target.plugin,
            page = target.page,
            repository = repository,
            onDismiss = { managementTarget = null },
            onChanged = { scope.launch { reloadBoth(forceRefresh = true) } },
        )
    }

    marketInstallSheetPlugin?.let { target ->
        val isInstalling = installingIds[target.id] == true
        val validHomeUrl = target.repoUrl.trim().takeIf { it.startsWith("http://") || it.startsWith("https://") }
        val ctaBg = if (target.hasUpdate) colors.warning else colors.accent
        NativeGlassSheet(onDismissRequest = { marketInstallSheetPlugin = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    NativeNetworkEntityLogo(
                        imageUrl = target.icon,
                        kind = "plugin",
                        value = target.name,
                        size = 52.dp,
                        cornerRadius = 14.dp,
                    )
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(target.name, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text(
                            "v${target.version} · 作者 ${target.author.ifBlank { "MoviePilot" }}",
                            color = colors.textSecondary,
                            fontSize = 12.5.sp,
                        )
                    }
                }
                if (target.desc.isNotBlank()) {
                    Text(target.desc, color = colors.textSecondary, fontSize = 13.5.sp)
                }
                if (target.labels.isNotEmpty()) {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        target.labels.forEach { lbl -> NativeAdaptiveBadge(lbl) }
                    }
                }
                Button(
                    enabled = !isInstalling,
                    onClick = {
                        scope.launch {
                            installingIds[target.id] = true
                            val (ok, msg) = repository.installPlugin(
                                pluginId = target.id,
                                repoUrl = target.repoUrl,
                                force = true,
                            )
                            if (ok) {
                                reloadBoth(
                                    forceRefresh = true,
                                    updatedPluginId = target.id,
                                    updatedSourcePluginId = target.sourcePluginId,
                                )
                            }
                            installingIds.remove(target.id)
                            marketInstallSheetPlugin = null
                            snackbar?.showSnackbar(msg)
                        }
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = ctaBg,
                        contentColor = Color.White,
                        disabledContainerColor = ctaBg.copy(alpha = 0.55f),
                        disabledContentColor = Color.White.copy(alpha = 0.85f),
                    ),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                ) {
                    if (isInstalling) {
                        CircularProgressIndicator(
                            color = Color.White,
                            strokeWidth = 2.dp,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(8.dp))
                    } else {
                        Icon(
                            if (target.installed) Icons.Rounded.Refresh else Icons.Rounded.Download,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                    }
                    Text(
                        when {
                            isInstalling -> "正在处理…"
                            target.hasUpdate -> "更新插件"
                            target.installed -> "重新安装"
                            else -> "安装插件"
                        },
                        fontWeight = FontWeight.Bold,
                        fontSize = 15.sp,
                    )
                }
                if (target.installed) {
                    TextButton(
                        onClick = {
                            val current = installedPlugins.find { it.id.equals(target.id, ignoreCase = true) } ?: target
                            marketInstallSheetPlugin = null
                            onOpenPluginDetail(current, false)
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(if (target.hasPage) "打开插件数据页 / 配置" else "打开插件配置", color = colors.accent, fontWeight = FontWeight.SemiBold)
                    }
                } else if (validHomeUrl != null) {
                    TextButton(
                        onClick = {
                            marketInstallSheetPlugin = null
                            runCatching {
                                context.startActivity(
                                    Intent(Intent.ACTION_VIEW, Uri.parse(validHomeUrl)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                                )
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text("查看项目主页", color = colors.textSecondary)
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
    }

    logSheetPlugin?.let { target ->
        PluginLogsSheet(
            plugin = target,
            repository = repository,
            onDismiss = { logSheetPlugin = null },
        )
    }

    pendingResetPlugin?.let { target ->
        AlertDialog(
            onDismissRequest = { pendingResetPlugin = null },
            title = { Text("确认重置插件数据？") },
            text = { Text("确定要重置「${target.name}」的配置与缓存数据吗？此操作不可撤销。") },
            dismissButton = {
                TextButton(onClick = { pendingResetPlugin = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingResetPlugin = null
                        scope.launch {
                            val (_, msg) = repository.resetPlugin(target.id)
                            snackbar?.showSnackbar(msg)
                        }
                    },
                ) {
                    Text("确认重置", color = colors.warning)
                }
            },
        )
    }

    pendingUninstallPlugin?.let { target ->
        AlertDialog(
            onDismissRequest = { pendingUninstallPlugin = null },
            title = { Text("确认卸载插件？") },
            text = { Text("卸载后将从 MoviePilot 实例移除「${target.name}」。") },
            dismissButton = {
                TextButton(onClick = { pendingUninstallPlugin = null }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingUninstallPlugin = null
                        scope.launch {
                            val (ok, msg) = repository.uninstallPlugin(target.id)
                            if (ok) {
                                reloadBoth(forceRefresh = true)
                            }
                            snackbar?.showSnackbar(msg)
                        }
                    },
                ) {
                    Text("卸载", color = colors.danger)
                }
            },
        )
    }
}

/** 对齐 Web `formatCardCount` 紧凑格式化插件下载量（`<1k` 整数、`<100k` 保留一位小数去零、`<1M` 整数 k、`>=1M` M）。 */
private fun formatPluginInstallCount(count: Int): String {
    if (count <= 0) return "0"
    if (count < 1_000) return count.toString()
    if (count < 99_950) {
        val text = String.format("%.1f", count / 1_000.0).removeSuffix(".0")
        return "${text}k"
    }
    if (count < 999_500) return "${kotlin.math.round(count / 1_000.0).toInt()}k"
    val text = String.format("%.1f", count / 1_000_000.0).removeSuffix(".0")
    return "${text}M"
}

/** 对齐 Web `formatAuthorDisplay`：联合署名紧凑显示主作者与协作者人数后缀，为下载量和评分留出横向空间。 */
private fun formatPluginAuthorDisplay(raw: String): String {
    val parts = raw.split(",", "，").map { it.trim() }.filter { it.isNotEmpty() }
    return when {
        parts.isEmpty() -> "MoviePilot"
        parts.size == 1 -> parts[0]
        else -> "${parts[0]} +${parts.size - 1}"
    }
}

/**
 * 双区插件卡片（对标 Web `PluginCard.vue` / `PluginAppCard.vue`）：
 * - 顶部染色区根据插件图标动态提取 OKLCH 归一化品牌色渲染柔光渐变（深色 135° 柔光渐变+压暗遮罩+镜面高光，浅色轻柔过渡+右侧图标径向光晕）；
 * - 底部创作者铭牌栏展示作者、下载量、星级评分与操作入口。
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
private fun PluginCardItem(
    modifier: Modifier,
    plugin: PluginItemDto,
    authorAvatarUrl: String?,
    isInstalledContext: Boolean,
    isInstalling: Boolean,
    onCardClick: () -> Unit,
    onCardLongClick: (() -> Unit)?,
    onInstallOrUpdate: () -> Unit,
    onMoreClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val isInactive = isInstalledContext && !plugin.state
    val iconKey = plugin.icon?.trim().orEmpty()
    var extractedAccent by remember(iconKey) {
        mutableStateOf(if (iconKey.isNotEmpty()) PluginIconAccentCache.get(iconKey) else null)
    }
    val fallbackHexAccent = remember(plugin.color) { PluginCardAccentColor.normalizeHex(plugin.color) }
    val targetAccent = (extractedAccent ?: fallbackHexAccent)?.toComposeColor() ?: colors.accent
    val animatedAccent by animateColorAsState(
        targetValue = targetAccent,
        animationSpec = tween(durationMillis = 220),
        label = "pluginCardAccent",
    )
    val cardBorderColor = animatedAccent.copy(
        alpha = when {
            colors.isDark && isInactive -> 0.10f
            colors.isDark -> 0.22f
            isInactive -> 0.08f
            else -> 0.18f
        },
    )
    val versionPillBg = (if (colors.isDark) Color.White else Color.Black).copy(alpha = if (colors.isDark) 0.08f else 0.05f)
    val versionPillBorder = (if (colors.isDark) Color.White else Color.Black).copy(alpha = if (colors.isDark) 0.14f else 0.10f)
    val dockBg = if (colors.isDark) Color.Black.copy(alpha = 0.08f) else Color.Black.copy(alpha = 0.025f)

    CinematicPanel(
        padding = 0.dp,
        showsShadow = !colors.isDark,
        borderColor = cardBorderColor,
        modifier = Modifier.combinedClickable(
            onClick = onCardClick,
            onLongClick = onCardLongClick,
        ).then(modifier),
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            // 上半区：图标主色渐变 Banner
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .pluginCardBannerBackground(
                        accent = animatedAccent,
                        isDark = colors.isDark,
                        isInactive = isInactive,
                    )
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(
                        modifier = Modifier.weight(1f),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (isInstalledContext) {
                            Box(
                                modifier = Modifier
                                    .size(7.dp)
                                    .clip(CircleShape)
                                    .background(if (isInactive) colors.textMuted.copy(alpha = 0.55f) else colors.success),
                            )
                        }
                        Text(
                            text = plugin.name,
                            color = if (isInactive) colors.textSecondary else colors.textPrimary,
                            fontSize = 15.5.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        if (plugin.version.isNotBlank()) {
                            Box(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(versionPillBg)
                                    .border(0.6.dp, versionPillBorder, CircleShape)
                                    .padding(horizontal = 6.dp, vertical = 1.5.dp),
                            ) {
                                Text(
                                    text = "v${plugin.version}",
                                    color = colors.textSecondary,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                )
                            }
                        }
                    }
                    if (plugin.hasUpdate) {
                        NativeAdaptiveBadge("有更新", tint = colors.warning)
                    } else if (!isInstalledContext && plugin.installed) {
                        NativeAdaptiveBadge("已安装", tint = colors.success)
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (plugin.desc.isNotBlank()) {
                            Text(
                                text = plugin.desc,
                                color = colors.textSecondary,
                                fontSize = 12.5.sp,
                                lineHeight = 18.sp,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (plugin.labels.isNotEmpty()) {
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                                verticalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                plugin.labels.take(3).forEach { lbl ->
                                    Box(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(6.dp))
                                            .background(if (colors.isDark) Color.White.copy(alpha = 0.13f) else Color.Black.copy(alpha = 0.06f))
                                            .border(
                                                width = 0.5.dp,
                                                color = if (colors.isDark) Color.White.copy(alpha = 0.20f) else Color.Black.copy(alpha = 0.10f),
                                                shape = RoundedCornerShape(6.dp),
                                            )
                                            .padding(horizontal = 6.5.dp, vertical = 2.dp),
                                    ) {
                                        Text(
                                            text = lbl,
                                            color = if (colors.isDark) Color.White.copy(alpha = 0.90f) else colors.textPrimary.copy(alpha = 0.84f),
                                            fontSize = 10.5.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                        )
                                    }
                                }
                            }
                        }
                    }

                    NativeNetworkEntityLogo(
                        imageUrl = plugin.icon,
                        kind = "plugin",
                        value = plugin.name,
                        size = 48.dp,
                        cornerRadius = 13.dp,
                        inactive = isInactive,
                        frameless = true,
                        onAccentResolved = { resolved ->
                            if (extractedAccent != resolved) {
                                extractedAccent = resolved
                            }
                        },
                    )
                }
            }

            HorizontalDivider(
                color = if (colors.isDark) Color.White.copy(alpha = 0.08f) else colors.divider,
            )

            // 下半区：创作者生态铭牌栏（左作者，右下载量 + 星级评分 + 安装/更新与更多操作，对齐 Web `PluginCard.vue`）
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(dockBg)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    modifier = Modifier.weight(1f),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    PluginAuthorAvatar(imageUrl = authorAvatarUrl)
                    Text(
                        text = formatPluginAuthorDisplay(plugin.author),
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                Spacer(Modifier.width(8.dp))

                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (plugin.installCount > 0) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Icon(
                                Icons.Rounded.Download,
                                contentDescription = null,
                                tint = colors.textSecondary,
                                modifier = Modifier.size(13.5.dp),
                            )
                            Text(
                                text = formatPluginInstallCount(plugin.installCount),
                                color = colors.textSecondary,
                                fontSize = 11.5.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                            )
                        }
                    }
                    if (plugin.ratingCount > 0 || plugin.averageRating > 0.0) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Icon(
                                Icons.Rounded.Star,
                                contentDescription = null,
                                tint = colors.warning,
                                modifier = Modifier.size(13.5.dp),
                            )
                            Text(
                                text = String.format("%.1f", plugin.averageRating),
                                color = colors.textPrimary,
                                fontSize = 11.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                            )
                        }
                    }
                    if (!plugin.installed || plugin.hasUpdate) {
                        val ctaBg = if (plugin.hasUpdate) colors.warning else colors.accent
                        val ctaFg = ctaBg.contrastingForeground()
                        Button(
                            enabled = !isInstalling,
                            onClick = onInstallOrUpdate,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = ctaBg,
                                contentColor = ctaFg,
                                disabledContainerColor = ctaBg.copy(alpha = 0.55f),
                                disabledContentColor = ctaFg.copy(alpha = 0.85f),
                            ),
                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                            shape = CircleShape,
                            modifier = Modifier.height(30.dp),
                        ) {
                            Icon(
                                if (plugin.hasUpdate) Icons.Rounded.Refresh else Icons.Rounded.Download,
                                contentDescription = null,
                                modifier = Modifier.size(14.dp),
                            )
                            Spacer(Modifier.width(3.dp))
                            Text(
                                when {
                                    isInstalling -> "处理中…"
                                    plugin.hasUpdate -> "更新"
                                    else -> "安装"
                                },
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                    if (plugin.installed) {
                        IconButton(
                            onClick = onMoreClick,
                            modifier = Modifier.size(32.dp),
                        ) {
                            Icon(
                                Icons.Rounded.MoreVert,
                                contentDescription = "插件更多操作",
                                tint = colors.textSecondary,
                                modifier = Modifier.size(18.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

/**
 * 独立全屏插件详情与运行时宿主页面（完整对齐 JSON 表单 + 数据页 + Vue 模块联邦）：
 * - 彻底移除任何伪造默认表单回退，防止空表单误覆盖服务端真实插件配置；
 * - 支持未安装插件一键安装（`GET /api/v1/plugin/install/{id}`）、在线更新、重置插件（`GET /api/v1/plugin/reset/{id}`）与卸载插件（`DELETE /api/v1/plugin/{id}`）；
 * - 支持 `HorizontalPager` 在「数据页 / 参数配置」之间丝滑滑动与未保存修改离开拦截。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PluginDetailScreen(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    openConfigFirst: Boolean = false,
    onBack: () -> Unit,
) {
    val formSession by repository.pluginFormSession.collectAsState()
    androidx.compose.runtime.key(plugin.id, repository, formSession) {
        PluginDetailContent(plugin, repository, formSession, openConfigFirst, onBack)
    }
}

/** 详情草稿固定在加载它的认证会话内；切实例或账号时销毁旧表单与在途保存。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PluginDetailContent(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    formSession: com.moviepilot.rustbridge.PluginFormSessionSnapshot?,
    openConfigFirst: Boolean,
    onBack: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current

    val authState by repository.session.collectAsState()
    val auth = authState as? SessionState.Authenticated
    val canManagePlugin = auth?.identity?.isSuperuser == true
    var managementPage by remember(authState, plugin.id) { mutableStateOf<PluginManagementPage?>(null) }
    val vueSession = remember(auth) {
        VuePluginSessionPayload(
            serverUrl = auth?.serverUrl ?: "http://127.0.0.1:3000",
            authToken = auth?.token.orEmpty(),
            userId = auth?.identity?.id ?: 1,
            userName = auth?.identity?.name ?: "admin",
            avatar = auth?.identity?.avatar.orEmpty(),
            isSuperuser = auth?.identity?.isSuperuser ?: true,
            originCookies = repository.exportOriginCookieEntries(),
        )
    }

    var isInstalled by remember(plugin.id) { mutableStateOf(plugin.installed) }
    var hasUpdate by remember(plugin.id) { mutableStateOf(plugin.hasUpdate) }
    var isInstallingOrMutating by remember(plugin.id) { mutableStateOf(false) }

    val hasDataPage = plugin.hasPage
    val pageCount = if (hasDataPage) 2 else 1
    val initialTab = if (hasDataPage && openConfigFirst) 1 else 0
    val pagerState = rememberPagerState(initialPage = initialTab, pageCount = { pageCount })

    var pageJson by remember(plugin.id) { mutableStateOf<String?>(null) }
    var formJson by remember(plugin.id) { mutableStateOf<String?>(null) }
    var isLoading by remember(plugin.id) { mutableStateOf(plugin.installed) }
    var forceVueWebMode by remember(plugin.id) { mutableStateOf(false) }
    var usingLegacyVueFallback by remember(plugin.id) { mutableStateOf(false) }
    var showOverflowMenu by remember { mutableStateOf(false) }
    var showAdvancedMenu by remember(plugin.id) { mutableStateOf(false) }
    var refreshState by remember(plugin.id) { mutableStateOf(PluginDetailRefreshState()) }
    val hasUnsavedChanges = refreshState.formDirty
    val isSavingConfig = refreshState.formSaving
    var showDiscardDialog by remember { mutableStateOf(false) }
    var showResetConfirm by remember { mutableStateOf(false) }
    var showUninstallConfirm by remember { mutableStateOf(false) }
    var showPluginLogSheet by remember { mutableStateOf(false) }
    val vueChrome = remember(plugin.id) { VuePluginChromeController(plugin.name) }

    /** 请求下一代刷新；由详情自己的生命周期执行，不挂在即将更新的表单协程上。 */
    fun requestPluginRefresh() {
        if (isInstalled && formSession != null && repository.isPluginFormSessionCurrent(formSession)) {
            refreshState = refreshState.request()
        }
    }

    /** 现有文档静默更新，避免用骨架屏卸载草稿、焦点和正在发布成功回执的表单。 */
    val pageTicket = refreshState.pageTicket
    val formTicket = refreshState.formTicket
    LaunchedEffect(isInstalled, formSession, pageTicket) {
        val ticket = pageTicket ?: return@LaunchedEffect
        val session = formSession ?: return@LaunchedEffect
        if (!isInstalled || !repository.isPluginFormSessionCurrent(session)) return@LaunchedEffect
        val document = try {
            if (hasDataPage) repository.fetchPluginPageJson(plugin.id, expectedSession = session) else null
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            null
        }
        currentCoroutineContext().ensureActive()
        if (repository.isPluginFormSessionCurrent(session) && refreshState.acceptsPage(ticket)) {
            if (!document.isNullOrBlank()) pageJson = document
            refreshState = refreshState.completePage(ticket)
        }
    }
    LaunchedEffect(isInstalled, formSession, formTicket) {
        val ticket = formTicket ?: return@LaunchedEffect
        val session = formSession ?: return@LaunchedEffect
        if (!isInstalled || !repository.isPluginFormSessionCurrent(session)) return@LaunchedEffect
        val document = try {
            repository.fetchPluginFormJson(plugin.id, expectedSession = session)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            null
        }
        currentCoroutineContext().ensureActive()
        if (repository.isPluginFormSessionCurrent(session) && refreshState.acceptsForm(ticket)) {
            if (!document.isNullOrBlank()) formJson = document
            refreshState = refreshState.completeForm(ticket, received = !document.isNullOrBlank())
        }
    }
    LaunchedEffect(isInstalled, refreshState.pageAttempted, refreshState.formAttempted) {
        if (!isInstalled || (refreshState.pageAttempted > 0 && refreshState.formAttempted > 0)) isLoading = false
    }

    /** HTTP/业务成功且仍属当前认证代次的动作才使页面失效。 */
    suspend fun triggerPluginAction(api: String, method: String, params: String?): Pair<Boolean, String> {
        val result = repository.triggerPluginAction(api, method, params, expectedSession = formSession)
        currentCoroutineContext().ensureActive()
        if (result.first) requestPluginRefresh()
        scope.launch { snackbar?.showSnackbar(result.second) }
        return result
    }

    LaunchedEffect(vueChrome.shouldDismiss) {
        if (vueChrome.shouldDismiss) {
            onBack()
        }
    }

    var detectedVuePlugin by remember(plugin.id, plugin.renderMode) {
        mutableStateOf(isDetectedFederationVuePlugin(plugin.renderMode, null, null))
    }
    LaunchedEffect(pageJson, formJson, hasUnsavedChanges, isSavingConfig) {
        // 数据页可以静默更新，但未保存输入期间不能因 render_mode 变化切走整个原生表单。
        if (!hasUnsavedChanges && !isSavingConfig) {
            detectedVuePlugin = isDetectedFederationVuePlugin(plugin.renderMode, pageJson, formJson)
        }
    }
    val openInVueWebView = isInstalled && (forceVueWebMode || detectedVuePlugin)
    val hideAppTopBar = shouldHideAppPluginTopBar(
        isInstalled = isInstalled,
        detectedVuePlugin = detectedVuePlugin,
        usingLegacyFallback = usingLegacyVueFallback,
    )

    val attemptLeave: () -> Unit = {
        when {
            isSavingConfig -> scope.launch { snackbar?.showSnackbar("配置正在保存，请稍候。") }
            openInVueWebView && vueChrome.requestClose() -> Unit
            hasUnsavedChanges -> showDiscardDialog = true
            else -> onBack()
        }
    }

    BackHandler(enabled = hasUnsavedChanges || isSavingConfig || openInVueWebView || hideAppTopBar) {
        attemptLeave()
    }

    val currentIsConfigTab = !hasDataPage || pagerState.currentPage == 1
    val resolvedTopTitle = if (openInVueWebView && vueChrome.title.isNotBlank()) {
        vueChrome.title
    } else {
        plugin.name
    }

    if (hideAppTopBar) {
        // 模块联邦插件自带顶部栏与关闭退出按钮：隐藏 App 顶栏与返回按钮，释放上方空间交由插件全屏展示
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.sheetSurface)
                .statusBarsPadding()
                .navigationBarsPadding(),
        ) {
            IsolatedVuePluginWebView(
                pluginId = plugin.id,
                session = vueSession,
                surface = if (currentIsConfigTab) VuePluginSurface.Config else VuePluginSurface.DataPage,
                chromeController = vueChrome,
                pluginHasPage = hasDataPage,
                onLegacyFallbackChanged = { usingLegacyVueFallback = it },
                onRequestExit = onBack,
                modifier = Modifier.fillMaxSize(),
            )
        }
    } else {
        ExpressiveTintedScaffold(
        title = resolvedTopTitle,
        onBack = attemptLeave,
        actions = {
            if (isInstalled) {
                Box {
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.MoreVert,
                        contentDescription = "插件菜单",
                        onClick = { showOverflowMenu = true },
                    )
                    DropdownMenu(
                        expanded = showOverflowMenu,
                        onDismissRequest = { showOverflowMenu = false },
                    ) {
                        DropdownMenuItem(
                            text = { Text("关于") },
                            leadingIcon = { Icon(Icons.Rounded.Info, contentDescription = null) },
                            onClick = { showOverflowMenu = false; managementPage = PluginManagementPage.About },
                        )
                        DropdownMenuItem(
                            text = { Text("分身") },
                            enabled = canManagePlugin && !isInstallingOrMutating && pluginRuntimeActionsAvailable(plugin),
                            leadingIcon = { Icon(Icons.Rounded.ContentCopy, contentDescription = null) },
                            onClick = { showOverflowMenu = false; managementPage = PluginManagementPage.Clone },
                        )
                        DropdownMenuItem(
                            text = { Text(if (showAdvancedMenu) "高级操作 · 收起" else "高级操作 · 展开") },
                            leadingIcon = { Icon(Icons.Rounded.Build, contentDescription = null) },
                            onClick = { showAdvancedMenu = !showAdvancedMenu },
                        )
                        if (showAdvancedMenu) {
                            listOf(
                                "运行能力" to PluginManagementPage.Capabilities,
                                "数据摘要" to PluginManagementPage.DataSummary,
                                "实例管理" to PluginManagementPage.Instances,
                            ).forEach { (label, page) ->
                                DropdownMenuItem(
                                    text = { Text(label) },
                                    onClick = { showOverflowMenu = false; managementPage = page },
                                )
                            }
                        }
                        if (!hasUpdate) {
                            DropdownMenuItem(
                                text = { Text("版本历史") },
                                leadingIcon = { Icon(Icons.Rounded.History, contentDescription = null) },
                                onClick = { showOverflowMenu = false; managementPage = PluginManagementPage.History },
                            )
                        }
                        if (openInVueWebView && vueChrome.actions.isNotEmpty()) {
                            vueChrome.actions.forEach { act ->
                                DropdownMenuItem(
                                    text = { Text(act.title) },
                                    enabled = act.enabled,
                                    leadingIcon = {
                                        Icon(
                                            when {
                                                act.icon?.contains("cog") == true || act.icon?.contains("tune") == true -> Icons.Rounded.Tune
                                                act.icon?.contains("refresh") == true || act.icon?.contains("sync") == true -> Icons.Rounded.Refresh
                                                else -> Icons.Rounded.Extension
                                            },
                                            contentDescription = null,
                                        )
                                    },
                                    onClick = {
                                        showOverflowMenu = false
                                        vueChrome.invokeAction(act.id)
                                    },
                                )
                            }
                        }
                        if (hasUpdate) {
                            DropdownMenuItem(
                                text = { Text("更新插件版本") },
                                enabled = !hasUnsavedChanges && !isSavingConfig,
                                leadingIcon = { Icon(Icons.Rounded.Download, contentDescription = null) },
                                onClick = {
                                    showOverflowMenu = false
                                    scope.launch {
                                        isInstallingOrMutating = true
                                        val (ok, msg) = repository.installPlugin(plugin.id, plugin.repoUrl, force = true)
                                        isInstallingOrMutating = false
                                        if (ok) {
                                            hasUpdate = false
                                            requestPluginRefresh()
                                        }
                                        snackbar?.showSnackbar(msg)
                                    }
                                },
                            )
                        }
                        if (!detectedVuePlugin) {
                            DropdownMenuItem(
                                text = { Text(if (forceVueWebMode) "标准视图查看" else "网页视图查看") },
                                enabled = !hasUnsavedChanges && !isSavingConfig,
                                leadingIcon = {
                                    Icon(
                                        if (forceVueWebMode) Icons.Rounded.Tune else Icons.Rounded.Language,
                                        contentDescription = null,
                                    )
                                },
                                onClick = {
                                    showOverflowMenu = false
                                    forceVueWebMode = !forceVueWebMode
                                },
                            )
                        }
                        DropdownMenuItem(
                            text = { Text("查看插件日志") },
                            leadingIcon = { Icon(Icons.Rounded.Description, contentDescription = null) },
                            onClick = {
                                showOverflowMenu = false
                                showPluginLogSheet = true
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("重新加载插件") },
                            enabled = !hasUnsavedChanges && !isSavingConfig,
                            leadingIcon = { Icon(Icons.Rounded.Refresh, contentDescription = null) },
                            onClick = {
                                showOverflowMenu = false
                                scope.launch {
                                    isInstallingOrMutating = true
                                    val (ok, msg) = repository.reloadPlugin(plugin.id)
                                    isInstallingOrMutating = false
                                    if (ok) requestPluginRefresh()
                                    snackbar?.showSnackbar(msg)
                                }
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("刷新插件数据") },
                            enabled = !hasUnsavedChanges && !isSavingConfig,
                            leadingIcon = { Icon(Icons.Rounded.Refresh, contentDescription = null) },
                            onClick = {
                                showOverflowMenu = false
                                scope.launch { requestPluginRefresh() }
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("重置插件数据") },
                            enabled = !isSavingConfig && !isInstallingOrMutating,
                            leadingIcon = { Icon(Icons.Rounded.RestartAlt, contentDescription = null) },
                            onClick = {
                                showOverflowMenu = false
                                showResetConfirm = true
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("卸载此插件", color = colors.danger) },
                            enabled = !isSavingConfig,
                            leadingIcon = { Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger) },
                            onClick = {
                                showOverflowMenu = false
                                showUninstallConfirm = true
                            },
                        )
                    }
                }
            }
        },
        headerExtra = if (isInstalled && !isLoading && !openInVueWebView && hasDataPage) {
            {
                ExpressivePillTabRow(
                    tabs = listOf("数据页", "参数配置"),
                    selectedIndex = pagerState.currentPage,
                    onSelect = { idx -> scope.launch { pagerState.animateScrollToPage(idx) } },
                    scrollable = false,
                    onTintedHeader = true,
                )
            }
        } else {
            null
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            if (!isInstalled) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = margin, vertical = 24.dp),
                    contentAlignment = Alignment.TopCenter,
                ) {
                    CinematicPanel(padding = 20.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                NativeNetworkEntityLogo(
                                    imageUrl = plugin.icon,
                                    kind = "plugin",
                                    value = plugin.name,
                                    size = 56.dp,
                                    cornerRadius = 16.dp,
                                )
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(plugin.name, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                                    Text(
                                        "v${plugin.version} · 作者 ${plugin.author.ifBlank { "MoviePilot" }}",
                                        color = colors.textSecondary,
                                        fontSize = 12.5.sp,
                                    )
                                }
                            }
                            if (plugin.desc.isNotBlank()) {
                                Text(plugin.desc, color = colors.textSecondary, fontSize = 13.5.sp)
                            }
                            if (plugin.labels.isNotEmpty()) {
                                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    plugin.labels.forEach { lbl -> NativeAdaptiveBadge(lbl) }
                                }
                            }
                            Button(
                                enabled = !isInstallingOrMutating,
                                onClick = {
                                    scope.launch {
                                        isInstallingOrMutating = true
                                        val (ok, msg) = repository.installPlugin(plugin.id, plugin.repoUrl, force = false)
                                        isInstallingOrMutating = false
                                        snackbar?.showSnackbar(msg)
                                        if (ok) {
                                            isInstalled = true
                                        }
                                    }
                                },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = colors.accent,
                                    contentColor = Color.White,
                                    disabledContainerColor = colors.accent.copy(alpha = 0.55f),
                                    disabledContentColor = Color.White.copy(alpha = 0.85f),
                                ),
                                shape = CircleShape,
                                modifier = Modifier.fillMaxWidth().height(48.dp),
                            ) {
                                if (isInstallingOrMutating) {
                                    CircularProgressIndicator(
                                        color = colors.primaryButtonFg,
                                        strokeWidth = 2.dp,
                                        modifier = Modifier.size(18.dp),
                                    )
                                    Spacer(Modifier.width(8.dp))
                                }
                                Text(if (isInstallingOrMutating) "正在安装插件…" else "立即安装插件", fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }
            } else if (isLoading && !forceVueWebMode && !plugin.renderMode.equals("vue", ignoreCase = true)) {
                NativeCardListSkeleton(
                    style = SkeletonCardStyle.FormPanel,
                    count = 3,
                    contentPadding = PaddingValues(start = margin, end = margin, top = 16.dp, bottom = 32.dp),
                    modifier = Modifier.weight(1f),
                )
            } else if (openInVueWebView) {
                IsolatedVuePluginWebView(
                    pluginId = plugin.id,
                    session = vueSession,
                    surface = if (currentIsConfigTab) VuePluginSurface.Config else VuePluginSurface.DataPage,
                    chromeController = vueChrome,
                    pluginHasPage = hasDataPage,
                    onLegacyFallbackChanged = { usingLegacyVueFallback = it },
                    onRequestExit = onBack,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                )
            } else {
                HorizontalPager(
                    state = pagerState,
                    // 最多两页；保留配置页的 remember 草稿，切到数据页不得销毁未保存输入。
                    beyondViewportPageCount = pageCount - 1,
                    modifier = Modifier.weight(1f),
                ) { idx ->
                    val isPageTab = hasDataPage && idx == 0
                    if (isPageTab) {
                        val raw = pageJson
                        if (raw.isNullOrBlank()) {
                            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                Text("该插件暂未返回数据页内容", color = colors.textSecondary, fontSize = 14.sp)
                            }
                        } else if (raw.contains("\"render_mode\":\"vue\"") || raw.contains("\"render_mode\": \"vue\"")) {
                            IsolatedVuePluginWebView(
                                pluginId = plugin.id,
                                session = vueSession,
                                surface = VuePluginSurface.DataPage,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            NativePluginDataPageView(
                                rawPageJson = raw,
                                resolveImageUrl = { repository.resolveImageUrl(it) },
                                onTriggerAction = { api, method, params ->
                                    triggerPluginAction(api, method, params)
                                },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    } else {
                        val realFormJson = formJson
                        if (realFormJson.isNullOrBlank()) {
                            Box(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .padding(horizontal = margin),
                                contentAlignment = Alignment.Center,
                            ) {
                                CinematicPanel(padding = 20.dp) {
                                    Column(
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(10.dp),
                                        modifier = Modifier.fillMaxWidth(),
                                    ) {
                                        Text("暂未获取到插件配置表单", color = colors.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                                        Text(
                                            "为防止空数据覆盖服务端真实配置，系统不会生成虚拟表单。您可点击刷新重试或切换网页视图查看。",
                                            color = colors.textSecondary,
                                            fontSize = 12.5.sp,
                                        )
                                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                            NativeAdaptivePill(
                                                title = "重新加载",
                                                selected = true,
                                                icon = Icons.Rounded.Refresh,
                                                onClick = { scope.launch { requestPluginRefresh() } },
                                            )
                                            NativeAdaptivePill(
                                                title = "网页视图查看",
                                                selected = false,
                                                icon = Icons.Rounded.Language,
                                                onClick = { forceVueWebMode = true },
                                            )
                                        }
                                    }
                                }
                            }
                        } else {
                            NativePluginFormRenderer(
                                pluginId = plugin.id,
                                pluginName = plugin.name,
                                documentJson = realFormJson,
                                vueSession = vueSession,
                                documentVersion = refreshState.formDocumentVersion,
                                saveEnabled = !isInstallingOrMutating,
                                onSaveFullModel = { fullModel ->
                                    // 读取最新宿主状态，防止重组前的旧点击与重置请求交错发送。
                                    if (isInstallingOrMutating) false
                                    else repository.savePluginFormModel(plugin.id, fullModel, expectedSession = formSession)
                                },
                                onTriggerAction = { api, method, params ->
                                    triggerPluginAction(api, method, params)
                                },
                                onDirtyChanged = { refreshState = refreshState.dirtyChanged(it) },
                                onSavingChanged = { refreshState = refreshState.savingChanged(it) },
                                onSaved = { requestPluginRefresh() },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }
                }
            }
        }
    }
    }

    managementPage?.let { page ->
        PluginManagementSheet(
            plugin = plugin.copy(installed = isInstalled, hasUpdate = hasUpdate),
            page = page,
            repository = repository,
            onDismiss = { managementPage = null },
            onChanged = { scope.launch { requestPluginRefresh() } },
        )
    }

    if (showPluginLogSheet) {
        PluginLogsSheet(
            plugin = plugin,
            repository = repository,
            onDismiss = { showPluginLogSheet = false },
        )
    }

    if (showResetConfirm) {
        AlertDialog(
            onDismissRequest = { showResetConfirm = false },
            title = { Text("确认重置插件数据？") },
            text = { Text("确定要重置「${plugin.name}」的配置与缓存数据吗？此操作不可撤销。") },
            dismissButton = {
                TextButton(onClick = { showResetConfirm = false }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    enabled = !isSavingConfig && !isInstallingOrMutating,
                    onClick = {
                        if (isSavingConfig || isInstallingOrMutating) return@TextButton
                        showResetConfirm = false
                        // 点击时同步占用门控，不等协程调度或下一次重组。
                        isInstallingOrMutating = true
                        scope.launch {
                            try {
                                val (ok, msg) = repository.resetPlugin(plugin.id)
                                if (ok) {
                                    // 旧 renderer 即将作废，宿主必须自行释放 saving/dirty。
                                    formJson = null
                                    refreshState = refreshState.resetCompleted()
                                }
                                snackbar?.showSnackbar(msg)
                            } finally {
                                isInstallingOrMutating = false
                            }
                        }
                    },
                ) {
                    Text("确认重置", color = colors.warning)
                }
            },
        )
    }

    if (showUninstallConfirm) {
        AlertDialog(
            onDismissRequest = { showUninstallConfirm = false },
            title = { Text("确认卸载插件？") },
            text = { Text("卸载后将从 MoviePilot 实例移除「${plugin.name}」。") },
            dismissButton = {
                TextButton(onClick = { showUninstallConfirm = false }) { Text("取消") }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showUninstallConfirm = false
                        scope.launch {
                            isInstallingOrMutating = true
                            val (ok, msg) = repository.uninstallPlugin(plugin.id)
                            isInstallingOrMutating = false
                            snackbar?.showSnackbar(msg)
                            if (ok) {
                                refreshState = refreshState.dirtyChanged(false)
                                onBack()
                            }
                        }
                    },
                ) {
                    Text("卸载", color = colors.danger)
                }
            },
        )
    }

    // Vue 联邦插件系统确认框原生接管（Material 3 AlertDialog）
    vueChrome.confirmation?.let { confirm ->
        AlertDialog(
            onDismissRequest = { vueChrome.respondConfirmation(false) },
            title = { Text(confirm.title) },
            text = { Text(confirm.message) },
            dismissButton = {
                TextButton(
                    onClick = { vueChrome.respondConfirmation(false) },
                    enabled = confirm.cancelEnabled,
                ) {
                    Text(confirm.cancelText)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = { vueChrome.respondConfirmation(true) },
                    enabled = confirm.confirmEnabled,
                ) {
                    Text(
                        confirm.confirmText,
                        color = if (confirm.destructive) colors.danger else colors.accent,
                    )
                }
            },
        )
    }

    // Android Material 3 标准未保存离开确认对话框（左对齐内容 + 右下角 取消 / 放弃）
    if (showDiscardDialog) {
        AlertDialog(
            onDismissRequest = { showDiscardDialog = false },
            title = { Text("放弃未保存的配置？") },
            text = { Text("您对「${plugin.name}」所做的参数修改尚未保存，离开页面将丢失这些更改。") },
            dismissButton = {
                TextButton(onClick = { showDiscardDialog = false }) {
                    Text("继续编辑")
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    showDiscardDialog = false
                    refreshState = refreshState.dirtyChanged(false)
                    onBack()
                }) {
                    Text("放弃修改", color = colors.danger)
                }
            },
        )
    }
}

@Composable
private fun PluginSheetActionRow(
    icon: ImageVector,
    title: String,
    tint: Color? = null,
    isDanger: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val resolvedTint = if (enabled) tint ?: colors.textPrimary else colors.textMuted
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(icon, contentDescription = null, tint = resolvedTint, modifier = Modifier.size(20.dp))
        Text(
            text = title,
            color = if (!enabled) colors.textMuted else if (isDanger) colors.danger else colors.textPrimary,
            fontSize = 15.sp,
            fontWeight = if (isDanger) FontWeight.SemiBold else FontWeight.Medium,
        )
    }
}

/**
 * 插件日志快照底部弹窗；与 iOS 一致，手动刷新最近 200 行而不等待持续 SSE 结束。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PluginLogsSheet(
    plugin: PluginItemDto,
    repository: MoviePilotRepository,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var lines by remember(plugin.id) { mutableStateOf<List<String>>(emptyList()) }
    var loading by remember(plugin.id) { mutableStateOf(true) }

    /** 请求完成、失败或取消时均释放加载状态。 */
    suspend fun reloadLogs() {
        loading = true
        try {
            lines = repository.fetchPluginLogs(plugin.id, length = 200)
        } finally {
            loading = false
        }
    }

    LaunchedEffect(plugin.id) { reloadLogs() }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("${plugin.name} · 运行日志", color = colors.textPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text("plugins/${plugin.id.lowercase()}.log", color = colors.textMuted, fontSize = 11.5.sp, fontFamily = FontFamily.Monospace)
                }
                NativeAdaptivePill(
                    title = if (loading) "刷新中" else "刷新",
                    selected = false,
                    icon = Icons.Rounded.Refresh,
                    onClick = { if (!loading) scope.launch { reloadLogs() } },
                )
            }

            if (loading && lines.isEmpty()) {
                Box(modifier = Modifier.fillMaxWidth().height(180.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.accent, strokeWidth = 2.5.dp, modifier = Modifier.size(26.dp))
                }
            } else if (lines.isEmpty()) {
                CinematicPanel(padding = 20.dp, showsShadow = false) {
                    Text("当前插件暂无输出日志记录。", color = colors.textSecondary, fontSize = 13.5.sp)
                }
            } else {
                CinematicPanel(padding = 10.dp, showsShadow = false, modifier = Modifier.weight(1f, fill = false)) {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        items(lines.size) { i ->
                            val ln = lines[i]
                            val upper = ln.uppercase()
                            val lineColor = when {
                                "ERROR" in upper || "CRITICAL" in upper -> colors.danger
                                "WARN" in upper -> colors.warning
                                "DEBUG" in upper -> colors.textMuted
                                else -> colors.textPrimary
                            }
                            Text(
                                text = ln,
                                color = lineColor,
                                fontSize = 11.5.sp,
                                lineHeight = 16.sp,
                                fontFamily = FontFamily.Monospace,
                            )
                        }
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
        }
    }
}

private fun fmtStorage(bytes: Double): String {
    val tb = bytes / (1024.0 * 1024.0 * 1024.0 * 1024.0)
    if (tb >= 1.0) return String.format("%.2f TB", tb)
    val gb = bytes / (1024.0 * 1024.0 * 1024.0)
    return String.format("%.1f GB", gb)
}

private fun hasAndroidSystemNotificationPermission(context: Context): Boolean {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
    ) {
        return false
    }
    return NotificationManagerCompat.from(context).areNotificationsEnabled()
}

private fun openSystemAppNotificationSettings(context: Context) {
    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    runCatching { context.startActivity(intent) }
}
