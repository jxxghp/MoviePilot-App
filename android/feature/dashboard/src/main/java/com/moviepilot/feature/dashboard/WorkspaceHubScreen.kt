package com.moviepilot.feature.dashboard

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Book
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Hub
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.designsystem.NativeSettingsDivider
import com.moviepilot.designsystem.NativeSettingsItemRow
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.rustbridge.DashboardStatsDto
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SettingsSummarySnapshot
import com.moviepilot.rustcore.PermissionsFfi
import kotlin.math.roundToInt
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

private data class QuickToolTileItem(
    val title: String,
    val icon: ImageVector,
    val onClick: () -> Unit,
)

private data class HubMenuEntry(
    val title: String,
    val subtitle: String,
    val icon: ImageVector,
    val onClick: () -> Unit,
)

/**
 * Android「更多（工作台）」一级主 Tab：统一采用与「设置」一致的毛玻璃卡片与单色线性图标语言。
 * 顶部展示实时存储空间概览、双列管理状态卡（用户管理 / 渠道授权）与 3×2 常用功能（系统工具）；
 * 下方严格对齐 Web 端菜单分类（开始 / 订阅 / 整理 / 系统）收纳全部功能与管理入口，无重复入口。
 */
@Composable
fun WorkspaceHubScreen(
    repository: MoviePilotRepository,
    serverUrl: String = "",
    onOpenSettings: () -> Unit = {},
    onOpenAgent: () -> Unit = {},
    onOpenMusic: () -> Unit = {},
    onOpenResources: () -> Unit,
    onOpenDownloads: () -> Unit,
    onOpenFiles: () -> Unit,
    onOpenHistory: () -> Unit,
    onOpenWorkflows: () -> Unit,
    onOpenPlugins: () -> Unit,
    onOpenSites: () -> Unit = {},
    onOpenUsers: () -> Unit = {},
    onOpenChannelAuth: () -> Unit = {},
    onOpenCalendar: () -> Unit = {},
    onOpenSubscribeCommunity: () -> Unit = {},
    onOpenMediaLibrary: (MediaServerLibraryDto) -> Unit = {},
    onOpenDiagnosticTab: (String) -> Unit,
    permissions: PermissionsFfi? = null,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val contentWidth = AdaptiveDeviceLayout.effectiveContentWidthDp()
    val toolCols = if (contentWidth >= 820) 6 else 3
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val listState = rememberLazyListState()
    val host = serverUrl.substringAfter("://").substringBefore("/")

    val canDiscover = permissions?.discovery != false
    val canSearch = permissions?.search != false
    val canManage = permissions?.manage != false
    val isAdmin = permissions?.admin != false
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    val siteOwner by repository.globalSearchSession.collectAsState()
    val siteSession by repository.session.collectAsState()
    val canShowResources = canSearch && resourceSearchEnabled
    val canShowSites = resourceSearchEnabled && siteSession == repository.session.value &&
        (isAdmin || repository.canManageSites(siteOwner))

    val initialSummary = remember { repository.cachedSettingsSummary }
    var stats by remember {
        mutableStateOf(initialSummary?.stats ?: repository.cachedDashboard?.stats ?: DashboardStatsDto())
    }
    var activeSitesCount by remember { mutableIntStateOf(initialSummary?.activeSitesCount ?: 0) }
    var usersCount by remember { mutableIntStateOf(initialSummary?.usersCount ?: 0) }
    var approvedAuthCount by remember { mutableIntStateOf(initialSummary?.authorizedCount ?: 0) }
    var pendingAuthCount by remember { mutableIntStateOf(initialSummary?.pendingAuthorizedCount ?: 0) }
    var isOverviewLoading by remember { mutableStateOf(isAdmin && initialSummary == null) }

    LaunchedEffect(isAdmin, resourceSearchEnabled) {
        if (!isAdmin) {
            isOverviewLoading = false
            return@LaunchedEffect
        }
        val allowSites = repository.canManageSites(siteOwner) && resourceSearchEnabled
        val previous = repository.cachedSettingsSummary
        coroutineScope {
            val statsDef = async { runCatching { repository.fetchDashboardStats() }.getOrNull() }
            val sitesDef = if (allowSites) async { runCatching { repository.fetchSites().count { it.isActive } }.getOrNull() } else null
            val usersDef = async { runCatching { repository.fetchUsers().size }.getOrNull() }
            val authDef = async { runCatching { repository.fetchChannelAuthorizations() }.getOrNull() }
            statsDef.await()?.let { stats = it }
            sitesDef?.await()?.let { activeSitesCount = it }
            usersDef.await()?.let { usersCount = it }
            authDef.await()?.let { list ->
                pendingAuthCount = list.count { it.status == "pending" }
                approvedAuthCount = list.count { it.status == "approved" }
            }
        }
        repository.cachedSettingsSummary = SettingsSummarySnapshot(
            stats = stats,
            activeSitesCount = activeSitesCount,
            usersCount = usersCount.coerceAtLeast(previous?.usersCount ?: 1),
            mediaServersCount = previous?.mediaServersCount ?: 0,
            notificationsCount = previous?.notificationsCount ?: 0,
            authorizedCount = approvedAuthCount,
            pendingAuthorizedCount = pendingAuthCount,
        )
        isOverviewLoading = false
    }

    val quickTools = buildList {
        if (isAdmin) {
            add(QuickToolTileItem(strings.text("系统检查"), Icons.Outlined.Shield) { onOpenDiagnosticTab("健康检查") })
            add(QuickToolTileItem(strings.text("定时服务"), Icons.Outlined.Schedule) { onOpenDiagnosticTab("定时服务") })
            add(QuickToolTileItem(strings.text("实时日志"), Icons.Outlined.Terminal) { onOpenDiagnosticTab("实时日志") })
            add(QuickToolTileItem(strings.text("词表管理"), Icons.Outlined.Book) { onOpenDiagnosticTab("词表") })
        }
        if (canDiscover || isAdmin) {
            add(QuickToolTileItem(strings.text("识别规则"), Icons.Outlined.Search) { onOpenDiagnosticTab("名称识别") })
        }
        if (isAdmin) {
            add(QuickToolTileItem(strings.text("网络测试"), Icons.Outlined.Language) { onOpenDiagnosticTab("网络测试") })
        }
    }

    val startEntries = buildList {
        if (canShowResources) {
            add(HubMenuEntry(strings.text("站点资源"), strings.text("多站检索"), Icons.Outlined.Search, onOpenResources))
        }
    }
    val subscribeEntries = buildList {
        if (canManage) {
            add(HubMenuEntry(strings.text("工作流"), strings.text("节点自动化"), Icons.Outlined.Hub, onOpenWorkflows))
        }
    }
    val organizeEntries = buildList {
        if (canManage) {
            if (resourceSearchEnabled) {
                add(HubMenuEntry(strings.text("下载管理"), strings.text("任务与传输"), Icons.Outlined.Download, onOpenDownloads))
            }
            add(HubMenuEntry(strings.text("整理历史"), strings.text("入库与重整理"), Icons.Outlined.History, onOpenHistory))
            add(HubMenuEntry(strings.text("文件管理"), strings.text("目录与文件"), Icons.Outlined.Folder, onOpenFiles))
        }
    }
    val systemEntries = buildList {
        if (isAdmin) {
            add(HubMenuEntry(strings.text("插件中心"), strings.text("已安装 · 市场"), Icons.Outlined.Extension, onOpenPlugins))
        }
        if (canShowSites) {
            val sitesSub = if (activeSitesCount > 0) strings.text("%d 启用", activeSitesCount) else strings.text("索引与流量")
            add(HubMenuEntry(strings.text("站点管理"), sitesSub, Icons.Outlined.Language, onOpenSites))
        }
    }

    val usedRatio = if (stats.totalBytes > 0) (stats.usedBytes / stats.totalBytes).toFloat().coerceIn(0.03f, 1f) else 0f
    val freeBytes = (stats.totalBytes - stats.usedBytes).coerceAtLeast(0.0)

    ExpressiveTintedScaffold(
        title = strings.text("更多"),
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Outlined.Settings,
                contentDescription = strings.text("设置"),
                onClick = onOpenSettings,
            )
        },
    ) {
        ProvideSkeletonShimmer {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.widthIn(max = 860.dp).fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = margin,
                        end = margin,
                        top = 12.dp,
                        bottom = bottomOverlayInset + 28.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    // 1. 顶部存储空间概览卡（仅管理员；无伪造分类分段）
                    if (isAdmin && (stats.totalBytes > 0 || isOverviewLoading)) {
                        item(key = "more_storage_telemetry") {
                            CinematicPanel(padding = 16.dp, cornerRadius = 22.dp) {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                                        ) {
                                            Box(Modifier.size(7.dp).clip(CircleShape).background(colors.success))
                                            Text(
                                                text = host.ifBlank { "MoviePilot" },
                                                color = colors.textSecondary,
                                                fontSize = 13.sp,
                                                fontFamily = FontFamily.Monospace,
                                                maxLines = 1,
                                            )
                                        }
                                        if (isOverviewLoading && stats.totalBytes <= 0) {
                                            NativeSkeletonBlock(
                                                cornerRadius = 5.dp,
                                                role = SkeletonSurfaceRole.Bar,
                                                modifier = Modifier.size(width = 112.dp, height = 13.dp),
                                            )
                                        } else {
                                            Text(
                                                text = "${fmtHubBytes(stats.usedBytes)} / ${fmtHubBytes(stats.totalBytes)}",
                                                color = colors.textPrimary,
                                                fontSize = 13.sp,
                                                fontWeight = FontWeight.SemiBold,
                                            )
                                        }
                                    }
                                    if (isOverviewLoading && stats.totalBytes <= 0) {
                                        NativeSkeletonBlock(
                                            cornerRadius = 4.dp,
                                            role = SkeletonSurfaceRole.Bar,
                                            modifier = Modifier.fillMaxWidth().height(8.dp),
                                        )
                                    } else {
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .height(8.dp)
                                                .clip(CircleShape)
                                                .background(colors.chipFill),
                                        ) {
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxWidth(usedRatio)
                                                    .height(8.dp)
                                                    .clip(CircleShape)
                                                    .background(Brush.horizontalGradient(listOf(colors.accent, colors.pink))),
                                            )
                                        }
                                    }
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        if (isOverviewLoading && stats.totalBytes <= 0) {
                                            NativeSkeletonBlock(
                                                cornerRadius = 4.dp,
                                                role = SkeletonSurfaceRole.Bar,
                                                modifier = Modifier.size(width = 64.dp, height = 12.dp),
                                            )
                                            NativeSkeletonBlock(
                                                cornerRadius = 4.dp,
                                                role = SkeletonSurfaceRole.Bar,
                                                modifier = Modifier.size(width = 76.dp, height = 12.dp),
                                            )
                                        } else {
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                                            ) {
                                                Box(Modifier.size(6.dp).clip(CircleShape).background(colors.accent))
                                                Text(
                                                    text = strings.text("已用 %@", "${(usedRatio * 100).roundToInt()}%"),
                                                    color = colors.textSecondary,
                                                    fontSize = 12.sp,
                                                )
                                            }
                                            Text(
                                                text = strings.text("可用 %@", fmtHubBytes(freeBytes)),
                                                color = colors.textSecondary,
                                                fontSize = 12.sp,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 2. 顶部双列状态卡：用户管理 / 渠道授权（非管理员仅保留渠道授权与绑定单卡）
                    item(key = "more_status_grid") {
                        if (isAdmin) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                HubStatusCard(
                                    title = strings.text("用户管理"),
                                    subtitle = if (usersCount > 0) strings.text("%d 位成员", usersCount) else strings.text("权限角色"),
                                    icon = Icons.Outlined.Group,
                                    iconTint = colors.info,
                                    dotColor = colors.success,
                                    isLoading = isOverviewLoading && usersCount <= 0,
                                    onClick = onOpenUsers,
                                    modifier = Modifier.weight(1f),
                                )
                                HubStatusCard(
                                    title = strings.text("渠道授权"),
                                    subtitle = if (pendingAuthCount > 0) {
                                        strings.text("%d 待审批", pendingAuthCount)
                                    } else {
                                        strings.text("已授 %d", approvedAuthCount)
                                    },
                                    icon = Icons.Outlined.Key,
                                    iconTint = colors.accent,
                                    dotColor = if (pendingAuthCount > 0) colors.warning else colors.success,
                                    isLoading = isOverviewLoading,
                                    onClick = onOpenChannelAuth,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        } else {
                            HubStatusCard(
                                title = strings.text("渠道授权与绑定"),
                                subtitle = strings.text("生成 5 分钟渠道关联绑定码"),
                                icon = Icons.Outlined.Key,
                                iconTint = colors.accent,
                                dotColor = colors.success,
                                onClick = onOpenChannelAuth,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }

                    // 3. 常用功能（原系统工具 6 项，统一 3×2 单色玻璃方块）
                    if (quickTools.isNotEmpty()) {
                        item(key = "more_quick_tools") {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    text = strings.text("常用功能"),
                                    color = colors.textSecondary,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium,
                                    modifier = Modifier.padding(start = 6.dp),
                                )
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    quickTools.chunked(toolCols).forEach { rowItems ->
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            rowItems.forEach { tool ->
                                                HubQuickToolTile(
                                                    item = tool,
                                                    modifier = Modifier.weight(1f),
                                                )
                                            }
                                            repeat(toolCols - rowItems.size) {
                                                Spacer(Modifier.weight(1f))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 4. Web 菜单分类分组列表（开始 / 订阅 / 整理 / 系统）
                    if (startEntries.isNotEmpty()) {
                        item(key = "more_group_start") {
                            HubMenuGroup(strings.text("开始"), startEntries)
                        }
                    }
                    if (subscribeEntries.isNotEmpty()) {
                        item(key = "more_group_subscribe") {
                            HubMenuGroup(strings.text("订阅"), subscribeEntries)
                        }
                    }
                    if (organizeEntries.isNotEmpty()) {
                        item(key = "more_group_organize") {
                            HubMenuGroup(strings.text("整理"), organizeEntries)
                        }
                    }
                    if (systemEntries.isNotEmpty()) {
                        item(key = "more_group_system") {
                            HubMenuGroup(strings.text("系统"), systemEntries)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun HubStatusCard(
    title: String,
    subtitle: String,
    icon: ImageVector,
    iconTint: Color,
    dotColor: Color,
    modifier: Modifier = Modifier,
    isLoading: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(
        padding = 15.dp,
        cornerRadius = 22.dp,
        modifier = modifier.clickable(onClick = onClick),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().heightIn(min = 74.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = iconTint,
                modifier = Modifier.size(23.dp),
            )
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = title,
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
                    Box(Modifier.size(6.dp).clip(CircleShape).background(dotColor))
                    if (isLoading) {
                        NativeSkeletonBlock(
                            cornerRadius = 4.dp,
                            role = SkeletonSurfaceRole.Bar,
                            modifier = Modifier.size(width = 52.dp, height = 11.dp),
                        )
                    } else {
                        Text(
                            text = subtitle,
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
}

@Composable
private fun HubQuickToolTile(
    item: QuickToolTileItem,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(
        padding = 12.dp,
        cornerRadius = 18.dp,
        modifier = modifier
            .clip(RoundedCornerShape(18.dp))
            .clickable(onClick = item.onClick),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        ) {
            Icon(
                imageVector = item.icon,
                contentDescription = null,
                tint = colors.textPrimary.copy(alpha = 0.92f),
                modifier = Modifier.size(22.dp),
            )
            Text(
                text = item.title,
                color = colors.textPrimary.copy(alpha = 0.94f),
                fontSize = 12.5.sp,
                fontWeight = FontWeight.Medium,
                textAlign = TextAlign.Center,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun HubMenuGroup(
    title: String,
    entries: List<HubMenuEntry>,
) {
    val colors = LocalMoviePilotColors.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = title,
            color = colors.textSecondary,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.padding(start = 6.dp),
        )
        CinematicPanel(padding = 0.dp, cornerRadius = 22.dp, showsShadow = false) {
            Column {
                entries.forEachIndexed { index, entry ->
                    if (index > 0) {
                        NativeSettingsDivider()
                    }
                    NativeSettingsItemRow(
                        icon = entry.icon,
                        title = entry.title,
                        subtitle = entry.subtitle,
                        iconTint = colors.textPrimary.copy(alpha = 0.92f),
                        iconContainerColor = Color.Transparent,
                        onClick = entry.onClick,
                    )
                }
            }
        }
    }
}

private fun fmtHubBytes(bytes: Double): String {
    if (bytes <= 0) return "0 B"
    val units = listOf("B", "KB", "MB", "GB", "TB", "PB")
    var value = bytes
    var index = 0
    while (value >= 1024 && index < units.lastIndex) {
        value /= 1024
        index++
    }
    return String.format("%.2f %s", value, units[index])
}
