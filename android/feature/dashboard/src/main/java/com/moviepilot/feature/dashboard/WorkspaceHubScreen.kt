package com.moviepilot.feature.dashboard

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.rounded.Book
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Extension
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Hub
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material.icons.rounded.TravelExplore
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.petCardEdge
import com.moviepilot.rustbridge.MediaServerLibraryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustcore.PermissionsFfi

private data class BentoToolDockItem(
    val title: String,
    val icon: ImageVector,
    val tint: Color,
    val onClick: () -> Unit,
)

private data class BentoFeatureItem(
    val title: String,
    val subtitle: String,
    val icon: ImageVector,
    val tint: Color,
    val onClick: () -> Unit,
)

/**
 * Android「更多（工作台）」一级主 Tab（方案 B：非对称 Bento 拼图 + 品牌紫扩展双卡 + 3×2 极简图标坞）。
 * 与「我的」实时仪表盘解耦，首帧零网络阻塞直出，完整支持 RBAC 权限过滤与横竖屏/平板自适应。
 */
@Composable
fun WorkspaceHubScreen(
    repository: MoviePilotRepository,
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
    onOpenCalendar: () -> Unit = {},
    onOpenSubscribeCommunity: () -> Unit = {},
    onOpenMediaLibrary: (MediaServerLibraryDto) -> Unit = {},
    onOpenDiagnosticTab: (String) -> Unit,
    permissions: PermissionsFfi? = null,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val contentWidth = AdaptiveDeviceLayout.effectiveContentWidthDp()
    val dockCols = if (contentWidth >= 820) 6 else 3
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val listState = rememberLazyListState()

    val canDiscover = permissions?.discovery != false
    val canSearch = permissions?.search != false
    val canManage = permissions?.manage != false
    val isAdmin = permissions?.admin != false
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    val canShowResources = canSearch && resourceSearchEnabled
    val canShowDownloads = canManage && resourceSearchEnabled
    val downloadsTitle = moviePilotText("下载管理")
    val filesTitle = moviePilotText("文件管理")

    val featureItems = buildList {
        if (isAdmin) {
            add(
                BentoFeatureItem(
                    title = "插件中心",
                    subtitle = "已安装 · 市场",
                    icon = Icons.Rounded.Extension,
                    tint = colors.accent,
                    onClick = onOpenPlugins,
                ),
            )
        }
        if (canManage) {
            add(
                BentoFeatureItem(
                    title = "工作流",
                    subtitle = "节点自动化",
                    icon = Icons.Rounded.Hub,
                    tint = Color(0xFF6E75F5),
                    onClick = onOpenWorkflows,
                ),
            )
        }
    }

    val toolItems = buildList {
        if (isAdmin) {
            add(BentoToolDockItem("系统检查", Icons.Rounded.Shield, colors.success) { onOpenDiagnosticTab("健康检查") })
            add(BentoToolDockItem("定时服务", Icons.Rounded.Schedule, colors.info) { onOpenDiagnosticTab("定时服务") })
            add(BentoToolDockItem("实时日志", Icons.Rounded.Terminal, colors.cyan) { onOpenDiagnosticTab("实时日志") })
            add(BentoToolDockItem("词表管理", Icons.Rounded.Book, colors.brand) { onOpenDiagnosticTab("词表") })
        }
        if (canDiscover || isAdmin) {
            add(BentoToolDockItem("识别规则", Icons.Rounded.Search, colors.info) { onOpenDiagnosticTab("名称识别") })
        }
        if (isAdmin) {
            add(BentoToolDockItem("网络测试", Icons.Rounded.Language, colors.cyan) { onOpenDiagnosticTab("网络测试") })
        }
    }

    ExpressiveTintedScaffold(
        title = "更多",
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Outlined.Settings,
                contentDescription = "设置",
                onClick = onOpenSettings,
            )
        },
    ) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = margin,
                end = margin,
                top = 12.dp,
                bottom = bottomOverlayInset + 28.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // 1. 顶部非对称 Bento 拼图（站点资源主卡 + 下载管理/文件管理双叠 + 整理历史横条；关闭资源搜索时收敛为全宽文件管理 + 整理历史）
            if (canShowResources && canManage) {
                item(key = "bento_media_hero") {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            ResourcesHeroBentoCard(
                                onClick = onOpenResources,
                                modifier = Modifier.weight(1f).height(148.dp),
                            )
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                CompactHorizontalBentoCard(
                                    title = downloadsTitle,
                                    icon = Icons.Rounded.Download,
                                    tint = colors.info,
                                    onClick = onOpenDownloads,
                                    modifier = Modifier.fillMaxWidth().height(68.dp),
                                )
                                CompactHorizontalBentoCard(
                                    title = filesTitle,
                                    icon = Icons.Rounded.Folder,
                                    tint = Color(0xFF5CB8FA),
                                    onClick = onOpenFiles,
                                    modifier = Modifier.fillMaxWidth().height(68.dp),
                                )
                            }
                        }

                        HistoryStripBentoCard(
                            onClick = onOpenHistory,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            } else if (canManage && canShowDownloads) {
                item(key = "bento_manage_only") {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            CompactHorizontalBentoCard(
                                title = downloadsTitle,
                                icon = Icons.Rounded.Download,
                                tint = colors.info,
                                onClick = onOpenDownloads,
                                modifier = Modifier.weight(1f).height(68.dp),
                            )
                            CompactHorizontalBentoCard(
                                title = filesTitle,
                                icon = Icons.Rounded.Folder,
                                tint = Color(0xFF5CB8FA),
                                onClick = onOpenFiles,
                                modifier = Modifier.weight(1f).height(68.dp),
                            )
                        }
                        HistoryStripBentoCard(
                            onClick = onOpenHistory,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            } else if (canManage) {
                item(key = "bento_files_only") {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        CompactHorizontalBentoCard(
                            title = filesTitle,
                            icon = Icons.Rounded.Folder,
                            tint = Color(0xFF5CB8FA),
                            onClick = onOpenFiles,
                            modifier = Modifier.fillMaxWidth().height(68.dp),
                        )
                        HistoryStripBentoCard(
                            onClick = onOpenHistory,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            } else if (canShowResources) {
                item(key = "bento_resources_only") {
                    ResourcesHeroBentoCard(
                        onClick = onOpenResources,
                        modifier = Modifier.fillMaxWidth().height(116.dp),
                    )
                }
            }

            // 2. 中段品牌紫扩展双卡（插件中心 + 工作流）
            if (featureItems.isNotEmpty()) {
                item(key = "bento_feature_duo") {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        featureItems.forEach { item ->
                            FeatureAccentBentoCard(
                                item = item,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }

            // 3. 底部 3×2 系统工具极简图标坞
            if (toolItems.isNotEmpty()) {
                item(key = "bento_system_tools") {
                    Column(
                        modifier = Modifier.padding(top = 4.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(
                            text = "系统工具",
                            color = colors.textSecondary,
                            style = MaterialTheme.typography.labelLarge,
                            modifier = Modifier.padding(start = 4.dp),
                        )
                        BentoFlatContainer(
                            cornerRadius = 22.dp,
                            borderColor = if (colors.isDark) Color.White.copy(alpha = 0.10f) else Color.Black.copy(alpha = 0.06f),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 12.dp, vertical = 18.dp),
                                verticalArrangement = Arrangement.spacedBy(16.dp),
                            ) {
                                toolItems.chunked(dockCols).forEach { rowItems ->
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        rowItems.forEach { tool ->
                                            ToolDockTile(
                                                item = tool,
                                                modifier = Modifier.weight(1f),
                                            )
                                        }
                                        repeat(dockCols - rowItems.size) {
                                            Spacer(Modifier.weight(1f))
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
private fun BentoFlatContainer(
    cornerRadius: Dp,
    borderColor: Color,
    tint: Color? = null,
    tintStrength: Float = 0f,
    onClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val shape = RoundedCornerShape(cornerRadius)
    val baseFill = if (colors.isDark) {
        Color.White.copy(alpha = 0.09f)
    } else {
        MaterialTheme.colorScheme.surfaceContainerLowest.copy(alpha = 0.92f)
    }
    val clickModifier = if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier

    Surface(
        shape = shape,
        color = baseFill,
        border = BorderStroke(0.75.dp, borderColor),
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        modifier = modifier.petCardEdge(),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .then(
                    if (tint != null && tintStrength > 0f) {
                        Modifier.background(
                            Brush.linearGradient(
                                colors = listOf(
                                    tint.copy(alpha = tintStrength),
                                    tint.copy(alpha = tintStrength * 0.24f),
                                ),
                            ),
                        )
                    } else {
                        Modifier
                    },
                )
                .then(clickModifier),
        ) {
            content()
        }
    }
}

@Composable
private fun ResourcesHeroBentoCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val heroAccent = colors.accent
    BentoFlatContainer(
        cornerRadius = 22.dp,
        borderColor = heroAccent.copy(alpha = if (colors.isDark) 0.30f else 0.22f),
        tint = heroAccent,
        tintStrength = if (colors.isDark) 0.24f else 0.12f,
        onClick = onClick,
        modifier = modifier,
    ) {
        Icon(
            imageVector = Icons.Rounded.TravelExplore,
            contentDescription = null,
            tint = heroAccent.copy(alpha = if (colors.isDark) 0.16f else 0.11f),
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .offset(x = (-6).dp, y = (-4).dp)
                .size(58.dp),
        )
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(16.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Box(
                modifier = Modifier
                    .size(42.dp)
                    .clip(CircleShape)
                    .background(heroAccent.copy(alpha = if (colors.isDark) 0.88f else 0.16f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.TravelExplore,
                    contentDescription = "站点资源",
                    tint = if (colors.isDark) Color.White else heroAccent,
                    modifier = Modifier.size(22.dp),
                )
            }
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = "站点资源",
                    color = colors.textPrimary,
                    fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = "多站检索",
                    color = heroAccent.copy(alpha = 0.92f),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun CompactHorizontalBentoCard(
    title: String,
    icon: ImageVector,
    tint: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    BentoFlatContainer(
        cornerRadius = 20.dp,
        borderColor = if (colors.isDark) Color.White.copy(alpha = 0.11f) else Color.Black.copy(alpha = 0.06f),
        onClick = onClick,
        modifier = modifier,
    ) {
        Row(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(
                imageVector = icon,
                contentDescription = title,
                tint = tint,
                modifier = Modifier.size(22.dp),
            )
            Text(
                text = title,
                color = colors.textPrimary,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Icon(
                imageVector = Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                contentDescription = null,
                tint = colors.textSecondary.copy(alpha = 0.55f),
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

/** 工作台的整理历史快捷入口，沿用当前实例语言。 */
@Composable
private fun HistoryStripBentoCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    BentoFlatContainer(
        cornerRadius = 20.dp,
        borderColor = if (colors.isDark) Color.White.copy(alpha = 0.11f) else Color.Black.copy(alpha = 0.06f),
        tint = colors.accent,
        tintStrength = if (colors.isDark) 0.06f else 0.04f,
        onClick = onClick,
        modifier = modifier.height(56.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                imageVector = Icons.Rounded.History,
                contentDescription = moviePilotText("整理历史"),
                tint = colors.info,
                modifier = Modifier.size(22.dp),
            )
            Text(
                text = moviePilotText("整理历史"),
                color = colors.textPrimary,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = moviePilotText("入库与重整理"),
                color = colors.textSecondary,
                fontSize = 12.sp,
                maxLines = 1,
            )
            Icon(
                imageVector = Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                contentDescription = null,
                tint = colors.textSecondary.copy(alpha = 0.55f),
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

@Composable
private fun FeatureAccentBentoCard(
    item: BentoFeatureItem,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    BentoFlatContainer(
        cornerRadius = 20.dp,
        borderColor = item.tint.copy(alpha = if (colors.isDark) 0.28f else 0.20f),
        tint = item.tint,
        tintStrength = if (colors.isDark) 0.22f else 0.10f,
        onClick = item.onClick,
        modifier = modifier.heightIn(min = 72.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(11.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .clip(RoundedCornerShape(11.dp))
                    .background(item.tint.copy(alpha = if (colors.isDark) 0.30f else 0.14f))
                    .border(
                        width = 0.6.dp,
                        color = item.tint.copy(alpha = if (colors.isDark) 0.42f else 0.22f),
                        shape = RoundedCornerShape(11.dp),
                    ),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = item.icon,
                    contentDescription = item.title,
                    tint = if (colors.isDark) Color.White.copy(alpha = 0.94f) else item.tint,
                    modifier = Modifier.size(19.dp),
                )
            }
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = item.title,
                    color = colors.textPrimary,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = item.subtitle,
                    color = colors.textSecondary,
                    fontSize = 11.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun ToolDockTile(
    item: BentoToolDockItem,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = item.onClick)
            .padding(vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .size(44.dp)
                .clip(RoundedCornerShape(13.dp))
                .background(item.tint.copy(alpha = if (colors.isDark) 0.22f else 0.13f))
                .border(
                    width = 0.75.dp,
                    color = item.tint.copy(alpha = if (colors.isDark) 0.36f else 0.22f),
                    shape = RoundedCornerShape(13.dp),
                ),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = item.icon,
                contentDescription = item.title,
                tint = item.tint,
                modifier = Modifier.size(20.dp),
            )
        }
        Text(
            text = item.title,
            color = colors.textPrimary.copy(alpha = 0.92f),
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            textAlign = TextAlign.Center,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
