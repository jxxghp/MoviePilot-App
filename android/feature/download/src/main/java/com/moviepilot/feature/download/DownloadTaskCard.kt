package com.moviepilot.feature.download

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.progressSemantics
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAsyncImage
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.DownloadTaskDto

/** 原生 Compose 复现固定 Web v3 下载卡片：通栏左海报、右侧完整信息与三枚内联操作。 */
@Composable
internal fun DownloadTaskCard(
    task: DownloadTaskDto,
    onToggle: () -> Unit,
    modifier: Modifier = Modifier,
    onSettings: () -> Unit = {},
    onDelete: () -> Unit = {},
    actionPending: Boolean = false,
    togglePending: Boolean = false,
    deletePending: Boolean = false,
) {
    val palette = downloadTaskCardPalette(LocalMoviePilotColors.current.isDark)
    val info = task.cardPresentation(unknownTitle = moviePilotText("未知"))
    val stateColor = if (info.isDownloading) palette.info else palette.warning
    val typeIcon = when (task.media?.type.orEmpty().trim().lowercase(java.util.Locale.ROOT)) {
        "电影", "movie" -> DownloadTaskIcons.Movie
        "电视剧", "tv" -> DownloadTaskIcons.Tv
        "音乐", "music" -> DownloadTaskIcons.Music
        else -> DownloadTaskIcons.Fallback
    }
    var imageFailed by remember(info.poster) { mutableStateOf(false) }
    val hasPoster = info.poster != null && !imageFailed

    BoxWithConstraints(
        modifier = modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(palette.surface),
    ) {
        val compact = maxWidth <= 336.dp
        DownloadTaskCardColumns(
            hasPoster = hasPoster,
            posterWidth = if (compact) 88.dp else 96.dp,
            minHeight = if (compact) 132.dp else 144.dp,
            body = {
                Column(
                    modifier = Modifier.padding(
                        horizontal = if (hasPoster) 14.dp else 16.dp,
                        vertical = if (hasPoster) 12.dp else 14.dp,
                    ).testTag("download-body"),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (!hasPoster) {
                            Box(
                                modifier = Modifier.size(34.dp).clip(RoundedCornerShape(10.5.dp))
                                    .background(stateColor.copy(alpha = if (palette.dark) .16f else .13f))
                                    .border(1.dp, stateColor.copy(alpha = if (palette.dark) .3f else .26f), RoundedCornerShape(10.5.dp))
                                    .testTag("download-type-badge"),
                                contentAlignment = Alignment.Center,
                            ) { Icon(typeIcon, null, tint = stateColor, modifier = Modifier.size(18.dp)) }
                        }
                        Column(Modifier.weight(1f)) {
                            Row(
                                Modifier.fillMaxWidth().testTag("download-heading"),
                                verticalAlignment = Alignment.Top,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    info.title, modifier = Modifier.weight(1f, fill = false).alignByBaseline(),
                                    color = palette.foreground, fontSize = if (compact) 15.2.sp else 16.sp,
                                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                    style = downloadTaskTextStyle(if (compact) 19.76f else 20.8f),
                                )
                                if (info.titleMeta.isNotEmpty()) Text(
                                    info.titleMeta, modifier = Modifier.alignByBaseline(), color = palette.mutedForeground,
                                    fontSize = 12.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                    style = downloadTaskTextStyle(15.6f),
                                )
                            }
                            info.torrentTitle?.let {
                                Text(
                                    it, modifier = Modifier.padding(top = 2.dp), color = palette.mutedForeground,
                                    fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                    style = downloadTaskTextStyle(16.8f),
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(4.dp))
                    DownloadTaskMeta(info, typeIcon, palette)
                    Spacer(Modifier.height(4.dp))
                    // Web margin-block-start:auto：额外高度只留在元信息与进度之间。
                    Spacer(Modifier.weight(1f))
                    DownloadTaskProgress(
                        info = info, palette = palette, stateColor = stateColor, compact = compact,
                        actionPending = actionPending, togglePending = togglePending, deletePending = deletePending,
                        settingsEnabled = task.hash.isNotEmpty(),
                        onToggle = onToggle, onSettings = onSettings, onDelete = onDelete,
                    )
                }
            },
            poster = {
                Box(Modifier.background(palette.muted).testTag("download-poster")) {
                    NativeAsyncImage(
                        model = info.poster, contentDescription = moviePilotText("%@ 海报", info.title), contentScale = ContentScale.Crop,
                        onError = { imageFailed = true }, modifier = Modifier.matchParentSize(),
                    )
                    Box(Modifier.matchParentSize().background(Brush.horizontalGradient(
                        .0f to Color.Transparent, .74f to Color.Transparent, 1f to Color.Black.copy(alpha = .14f),
                    )))
                    Box(Modifier.align(Alignment.CenterEnd).width(1.dp).fillMaxHeight().background(palette.border))
                }
            },
        )
    }
}

/** 底栏按网页 flex-wrap：文案至少保留 5.5rem，放大字号时按钮整体移至下一行。 */
@Composable
private fun DownloadTaskFooter(modifier: Modifier, copy: @Composable () -> Unit, actions: @Composable () -> Unit) {
    val density = LocalDensity.current
    val minCopy = with(density) { 88.sp.toDp() }
    Layout(modifier = modifier.fillMaxWidth(), content = { copy(); actions() }) { children, constraints ->
        val width = constraints.maxWidth
        val gap = 8.dp.roundToPx()
        val action = children[1].measure(Constraints(maxWidth = width, maxHeight = constraints.maxHeight))
        val available = (width - action.width - gap).coerceAtLeast(0)
        val wraps = available < minCopy.roundToPx()
        val textWidth = if (wraps) width else available
        val text = children[0].measure(Constraints(minWidth = textWidth, maxWidth = textWidth))
        val contentHeight = if (wraps) text.height + gap + action.height else maxOf(text.height, action.height)
        layout(width, constraints.constrainHeight(contentHeight)) {
            text.placeRelative(0, if (wraps) 0 else (contentHeight - text.height) / 2)
            action.placeRelative(width - action.width, if (wraps) text.height + gap else (contentHeight - action.height) / 2)
        }
    }
}

@Composable
private fun DownloadTaskAction(
    icon: ImageVector, label: String, tint: Color, enabled: Boolean, onClick: () -> Unit,
    background: Color = Color.Transparent, busy: Boolean = false,
) {
    Box(
        modifier = Modifier.size(32.dp).clip(CircleShape).background(background)
            .semantics { contentDescription = label }
            .clickable(enabled = enabled, role = Role.Button, onClickLabel = label, onClick = onClick)
            .alpha(if (enabled || busy) 1f else .38f),
        contentAlignment = Alignment.Center,
    ) {
        if (busy) CircularProgressIndicator(Modifier.size(18.dp), color = tint, strokeWidth = 2.dp)
        else Icon(icon, null, tint = tint, modifier = Modifier.size(18.dp))
    }
}

/** 朗读速率方向并显示下载器返回的原始速率。 */
@Composable
private fun DownloadTaskSpeed(
    text: String, down: Boolean, active: Boolean, palette: DownloadTaskCardPalette, modifier: Modifier = Modifier,
) {
    Row(modifier.alpha(if (active) 1f else .48f), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.4.dp)) {
        Icon(if (down) DownloadTaskIcons.ArrowDown else DownloadTaskIcons.ArrowUp,
            moviePilotText(if (down) "下载速度" else "上传速度"), tint = if (down) palette.infoForeground else palette.successForeground,
            modifier = Modifier.size(14.dp))
        Text(text, color = if (down) palette.foreground else palette.mutedForeground, fontSize = 12.sp,
            fontWeight = if (down) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1, overflow = TextOverflow.Ellipsis, style = downloadTaskTextStyle(17.1f, numeric = true))
    }
}

private fun downloadTaskTextStyle(lineHeight: Float, numeric: Boolean = false) = TextStyle(
    lineHeight = lineHeight.sp,
    platformStyle = PlatformTextStyle(includeFontPadding = false),
    fontFeatureSettings = if (numeric) "tnum" else null,
)

/** 固定网页平面主题的局部令牌；不修改 App 全局主题或其它卡片。 */
private data class DownloadTaskCardPalette(
    val dark: Boolean, val surface: Color, val foreground: Color, val mutedForeground: Color,
    val muted: Color, val faint: Color, val border: Color, val info: Color, val warning: Color,
    val infoForeground: Color, val successForeground: Color, val warningForeground: Color,
)

private fun downloadTaskCardPalette(dark: Boolean): DownloadTaskCardPalette {
    val foreground = if (dark) Color(0xFFF4F4F6) else Color(0xFF18181B)
    return DownloadTaskCardPalette(
        dark = dark, surface = if (dark) Color(0xFF17181C) else Color.White, foreground = foreground,
        mutedForeground = foreground.copy(alpha = .7f),
        muted = if (dark) Color(0xFF131418) else Color(0xFFF4F5F8), faint = foreground.copy(alpha = .46f),
        border = if (dark) Color.White.copy(alpha = .055f) else Color(0xFF18181B).copy(alpha = .05f),
        info = if (dark) Color(0xFF4DA3FF) else Color(0xFF007AFF),
        warning = if (dark) Color(0xFFF5B74F) else Color(0xFFD97706),
        infoForeground = if (dark) Color(0xFF7FBCFF) else Color(0xFF184B94),
        successForeground = if (dark) Color(0xFF7DDFB3) else Color(0xFF1E5337),
        warningForeground = if (dark) Color(0xFFF8CA84) else Color(0xFF764B2F),
    )
}

/** 与 Web grid 等价：先测量内容，再让绝对定位海报填满卡片实际高度。 */
@Composable
private fun DownloadTaskCardColumns(
    hasPoster: Boolean,
    posterWidth: Dp,
    minHeight: Dp,
    body: @Composable () -> Unit,
    poster: @Composable () -> Unit,
) {
    Layout(content = { body(); if (hasPoster) poster() }) { children, constraints ->
        val width = constraints.maxWidth
        val imageWidth = if (hasPoster) posterWidth.roundToPx().coerceAtMost(width) else 0
        val bodyWidth = (width - imageWidth).coerceAtLeast(0)
        val bodyPlaceable = children[0].measure(Constraints(
            minWidth = bodyWidth, maxWidth = bodyWidth,
            minHeight = minHeight.roundToPx(), maxHeight = Constraints.Infinity,
        ))
        val height = constraints.constrainHeight(bodyPlaceable.height)
        val image = if (hasPoster) children[1].measure(Constraints.fixed(imageWidth, height)) else null
        layout(width, height) {
            image?.placeRelative(0, 0)
            bodyPlaceable.placeRelative(imageWidth, 0)
        }
    }
}

/** 只翻译已识别的媒体类别，保留站点与其它来源文本。 */
@Composable
private fun DownloadTaskMeta(info: DownloadTaskPresentation, typeIcon: ImageVector, palette: DownloadTaskCardPalette) {
    Row(
        Modifier.fillMaxWidth().testTag("download-meta"), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.6.dp),
    ) {
        if (info.mediaType.isNotEmpty()) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.2.dp)) {
                Icon(typeIcon, null, tint = palette.foreground, modifier = Modifier.size(14.dp))
                Text(
                    when (info.mediaType) {
                        "电影", "电视剧", "音乐" -> moviePilotText(info.mediaType)
                        else -> info.mediaType
                    }, color = palette.foreground, fontSize = 12.sp, fontWeight = FontWeight.Medium,
                    maxLines = 1, style = downloadTaskTextStyle(16.2f))
            }
            Text("·", color = palette.faint, fontSize = 12.sp, style = downloadTaskTextStyle(16.2f))
        }
        Text(info.size, color = palette.mutedForeground, fontSize = 12.sp, maxLines = 1,
            style = downloadTaskTextStyle(16.2f))
        if (info.sourceSite.isNotEmpty()) {
            Text("·", color = palette.faint, fontSize = 12.sp, style = downloadTaskTextStyle(16.2f))
            Text(info.sourceSite, modifier = Modifier.weight(1f), color = palette.mutedForeground, fontSize = 12.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis, style = downloadTaskTextStyle(16.2f))
        }
    }
}

/** 展示当前进度、状态和可用的任务操作及其无障碍名称。 */
@Composable
private fun DownloadTaskProgress(
    info: DownloadTaskPresentation, palette: DownloadTaskCardPalette, stateColor: Color, compact: Boolean,
    actionPending: Boolean, togglePending: Boolean, deletePending: Boolean, settingsEnabled: Boolean,
    onToggle: () -> Unit, onSettings: () -> Unit, onDelete: () -> Unit,
) {
    Column(Modifier.fillMaxWidth().testTag("download-progress-area"), verticalArrangement = Arrangement.spacedBy(5.6.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(if (compact) 7.2.dp else 10.4.dp)) {
                DownloadTaskSpeed(info.downloadSpeed, down = true, active = info.hasDownloadSpeed, palette = palette,
                    modifier = Modifier.weight(1f, fill = false))
                DownloadTaskSpeed(info.uploadSpeed, down = false, active = info.hasUploadSpeed, palette = palette,
                    modifier = Modifier.weight(1f, fill = false))
            }
            Text(info.progressText, color = stateColor, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, style = downloadTaskTextStyle(18.525f, numeric = true))
        }
        Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(stateColor.copy(alpha = .16f))
            .progressSemantics(info.progress).testTag("download-progress")) {
            Box(Modifier.fillMaxWidth(info.progress).height(4.dp).clip(CircleShape)
                .background(stateColor).testTag("download-progress-fill"))
        }
        DownloadTaskFooter(
            modifier = Modifier.padding(top = 2.dp).drawBehind {
                drawRect(palette.border, size = androidx.compose.ui.geometry.Size(size.width, 1.dp.toPx()))
            }.padding(top = 5.8.dp).testTag("download-footer"),
            copy = {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.2.dp)) {
                        Icon(if (info.isDownloading) DownloadTaskIcons.Download else DownloadTaskIcons.Pause,
                            null, tint = stateColor, modifier = Modifier.size(14.dp))
                        Text(moviePilotText(info.stateText), color = stateColor, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                            style = downloadTaskTextStyle(15.6f))
                    }
                    info.remainingTime?.let {
                        Text(moviePilotText("剩余时间 %@", it), color = palette.mutedForeground, fontSize = 12.sp,
                            style = downloadTaskTextStyle(15.6f), modifier = Modifier.fillMaxWidth())
                    }
                }
            },
            actions = {
                Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
                    DownloadTaskAction(
                        icon = if (info.isDownloading) DownloadTaskIcons.Pause else DownloadTaskIcons.Play,
                        label = moviePilotText(if (info.isDownloading) "暂停下载" else "恢复下载"),
                        tint = if (info.isDownloading) palette.infoForeground else palette.warningForeground,
                        background = stateColor.copy(alpha = if (palette.dark) .16f else .13f), enabled = !actionPending, busy = togglePending,
                        onClick = onToggle,
                    )
                    DownloadTaskAction(DownloadTaskIcons.Settings, moviePilotText("任务设置"), palette.mutedForeground,
                        enabled = !actionPending && settingsEnabled, onClick = onSettings)
                    DownloadTaskAction(DownloadTaskIcons.Delete, moviePilotText("删除下载任务"), palette.mutedForeground,
                        enabled = !actionPending, busy = deletePending, onClick = onDelete)
                }
            },
        )
    }
}
