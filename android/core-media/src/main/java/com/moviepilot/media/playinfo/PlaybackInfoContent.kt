package com.moviepilot.media.playinfo

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Videocam
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/**
 * 播放信息面板内容区（原版排版复刻）：左「视频」列、右「音频」列，音频列右下角挂声道图，
 * 底部一行放实时 / 蓝光 / 设备三组短信息，最后是文件名。
 *
 * 真面板与设置页预览共用本组件，预览侧通过缩小 `LocalDensity` 得到 1:1 的缩略效果。
 */
@Composable
fun PlaybackInfoContent(
    snapshot: PlaybackInfoSnapshot,
    modifier: Modifier = Modifier,
    accent: Color = Color(0xFF64B5F6),
    titleColor: Color = Color.White,
    labelColor: Color = Color(0xFF98A2AD),
    valueColor: Color = Color(0xFFE9ECEF),
    dividerColor: Color = Color.White.copy(alpha = 0.12f),
    badgeStyle: PlaybackBadgeStyle = PlaybackBadgeStyle.IMAGE,
    highlightValues: Boolean = false,
    highlightMs: Int = 1000,
    headerEndPadding: Int = 36,
    landscape: Boolean = false,
) {
    Column(
        modifier = if (landscape) {
            modifier.fillMaxHeight()
        } else {
            modifier.verticalScroll(rememberScrollState())
        },
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(end = headerEndPadding.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("播放信息", color = titleColor, fontSize = 15.sp, fontWeight = FontWeight.Bold)
            if (snapshot.headerSubtitle.isNotBlank()) {
                Spacer(Modifier.width(8.dp))
                Text(
                    text = snapshot.headerSubtitle,
                    color = labelColor,
                    fontSize = 10.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Spacer(Modifier.height(10.dp))
        val hasVideo = snapshot.videoRows.isNotEmpty()
        val hasAudio = snapshot.audioRows.isNotEmpty() ||
            (snapshot.showChannelDiagram && channelLayoutRes(snapshot.channelCount, snapshot.channelLayout) != null)
        val statusGroups = listOf(
            Triple("实时", Icons.Rounded.Speed, snapshot.realtimeRows),
            Triple("蓝光", Icons.Rounded.Album, snapshot.blurayRows),
            Triple("设备", Icons.Rounded.Memory, snapshot.systemRows),
        ).filter { it.third.isNotEmpty() }

        if (landscape) {
            // 横屏沿用上一版三栏排布：视频 / 音频+声道图 / 实时·设备；行距按列高均分撑满。
            val landscapeStatusGroups = statusGroups.filter { it.first != "设备" }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                if (hasVideo) {
                    InfoSection(
                        title = "视频",
                        icon = Icons.Rounded.Videocam,
                        badges = snapshot.hdrBadges,
                        rows = snapshot.videoRows,
                        accent = accent,
                        titleColor = titleColor,
                        labelColor = labelColor,
                        valueColor = valueColor,
                        badgeStyle = badgeStyle,
                        highlightValues = highlightValues,
                        highlightMs = highlightMs,
                        stretchRows = true,
                        modifier = Modifier
                            .weight(1.12f)
                            .fillMaxHeight(),
                    )
                }
                if (hasAudio) {
                    Column(
                        modifier = Modifier
                            .weight(0.96f)
                            .fillMaxHeight(),
                    ) {
                        InfoSection(
                            title = "音频",
                            icon = Icons.Rounded.VolumeUp,
                            badges = snapshot.audioBadges,
                            rows = snapshot.audioRows,
                            accent = accent,
                            titleColor = titleColor,
                            labelColor = labelColor,
                            valueColor = valueColor,
                            badgeStyle = badgeStyle,
                            highlightValues = highlightValues,
                            highlightMs = highlightMs,
                            stretchRows = true,
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f),
                        )
                    }
                }
                if (landscapeStatusGroups.isNotEmpty() || snapshot.systemRows.isNotEmpty()) {
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight(),
                    ) {
                        if (landscapeStatusGroups.isNotEmpty()) {
                            MiniSection(
                                title = landscapeStatusGroups.first().first,
                                icon = landscapeStatusGroups.first().second,
                                rows = landscapeStatusGroups.first().third,
                                accent = accent,
                                titleColor = titleColor,
                                labelColor = labelColor,
                                valueColor = valueColor,
                                highlightValues = highlightValues,
                                highlightMs = highlightMs,
                                stretchRows = true,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .weight(1f),
                            )
                        }
                        if (landscapeStatusGroups.size > 1) {
                            landscapeStatusGroups.drop(1).forEach { (title, icon, rows) ->
                                Spacer(Modifier.height(6.dp))
                                MiniSection(
                                    title = title,
                                    icon = icon,
                                    rows = rows,
                                    accent = accent,
                                    titleColor = titleColor,
                                    labelColor = labelColor,
                                    valueColor = valueColor,
                                    highlightValues = highlightValues,
                                    highlightMs = highlightMs,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }
                        // 「设备」标题与「设备 HDR」合并成一行。
                        snapshot.systemRows.firstOrNull()?.let { device ->
                            DeviceLine(
                                value = device.display,
                                titleColor = titleColor,
                                valueColor = valueColor,
                            )
                        }
                        if (snapshot.showChannelDiagram) {
                            ChannelLayoutDiagram(
                                channels = snapshot.channelCount,
                                layout = snapshot.channelLayout,
                                accent = accent,
                                modifier = Modifier
                                    .align(Alignment.End)
                                    .padding(top = 8.dp)
                                    .width(132.dp)
                                    .height(80.dp),
                            )
                        }
                    }
                }
            }
        } else {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(24.dp),
            ) {
                if (hasVideo) {
                    InfoSection(
                        title = "视频",
                        icon = Icons.Rounded.Videocam,
                        badges = snapshot.hdrBadges,
                        rows = snapshot.videoRows,
                        accent = accent,
                        titleColor = titleColor,
                        labelColor = labelColor,
                        valueColor = valueColor,
                        badgeStyle = badgeStyle,
                        highlightValues = highlightValues,
                        highlightMs = highlightMs,
                        modifier = Modifier.weight(1f),
                    )
                }
                if (hasAudio) {
                    Column(modifier = Modifier.weight(1f)) {
                        InfoSection(
                            title = "音频",
                            icon = Icons.Rounded.VolumeUp,
                            badges = snapshot.audioBadges,
                            rows = snapshot.audioRows,
                            accent = accent,
                            titleColor = titleColor,
                            labelColor = labelColor,
                            valueColor = valueColor,
                            badgeStyle = badgeStyle,
                            highlightValues = highlightValues,
                            highlightMs = highlightMs,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        if (snapshot.showChannelDiagram) {
                            ChannelLayoutDiagram(
                                channels = snapshot.channelCount,
                                layout = snapshot.channelLayout,
                                accent = accent,
                                modifier = Modifier
                                    .align(Alignment.End)
                                    .padding(top = 8.dp)
                                    .width(132.dp)
                                    .height(80.dp),
                            )
                        }
                    }
                }
            }

            if (statusGroups.isNotEmpty()) {
                Spacer(Modifier.height(10.dp))
                HorizontalDivider(color = dividerColor)
                Spacer(Modifier.height(8.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                ) {
                    statusGroups.forEach { (title, icon, rows) ->
                        MiniSection(
                            title = title,
                            icon = icon,
                            rows = rows,
                            accent = accent,
                            titleColor = titleColor,
                            labelColor = labelColor,
                            valueColor = valueColor,
                            highlightValues = highlightValues,
                            highlightMs = highlightMs,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }

        snapshot.fileName?.takeIf { it.isNotBlank() }?.let { name ->
            Spacer(Modifier.height(8.dp))
            Text(
                text = name,
                color = labelColor.copy(alpha = 0.85f),
                fontSize = 9.5.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

/** 主栏分组：标题 + 徽章 + 固定行位。 */
@Composable
private fun InfoSection(
    title: String,
    icon: ImageVector,
    badges: List<Int>,
    rows: List<InfoRow>,
    accent: Color,
    titleColor: Color,
    labelColor: Color,
    valueColor: Color,
    badgeStyle: PlaybackBadgeStyle,
    highlightValues: Boolean,
    highlightMs: Int,
    stretchRows: Boolean = false,
    modifier: Modifier = Modifier,
) {
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = accent, modifier = Modifier.size(13.dp))
            Spacer(Modifier.width(5.dp))
            Text(title, color = titleColor, fontSize = 11.5.sp, fontWeight = FontWeight.Bold)
            if (badgeStyle != PlaybackBadgeStyle.OFF) {
                badges.forEach { res ->
                    Spacer(Modifier.width(6.dp))
                    if (badgeStyle == PlaybackBadgeStyle.IMAGE) {
                        CodecBadge(resId = res, modifier = Modifier.height(11.dp))
                    } else {
                        val label = badgeLabel(res)
                        if (label.isNotBlank()) BadgeChip(text = label, accent = accent)
                    }
                }
            }
        }
        Spacer(Modifier.height(4.dp))
        Column(
            modifier = if (stretchRows) Modifier.weight(1f) else Modifier,
            verticalArrangement = if (stretchRows) Arrangement.SpaceBetween else Arrangement.Top,
        ) {
            rows.forEach { row ->
                InfoRowLine(
                    row = row,
                    labelWidth = 78.dp,
                    labelSize = 10.5.sp,
                    valueSize = 10.5.sp,
                    labelColor = labelColor,
                    valueColor = valueColor,
                    accent = accent,
                    highlightValues = highlightValues,
                    highlightMs = highlightMs,
                )
            }
        }
    }
}

/** 单行信息；横屏撑满模式下由外层 SpaceBetween 均分行距。 */
@Composable
private fun InfoRowLine(
    row: InfoRow,
    labelWidth: Dp,
    labelSize: TextUnit,
    valueSize: TextUnit,
    labelColor: Color,
    valueColor: Color,
    accent: Color,
    highlightValues: Boolean,
    highlightMs: Int,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 1.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = row.label,
            color = labelColor,
            fontSize = labelSize,
            maxLines = 1,
            modifier = Modifier.width(labelWidth),
        )
        ValueText(
            value = row.display,
            color = valueColor,
            highlightColor = accent,
            highlight = highlightValues,
            highlightMs = highlightMs,
            fontSize = valueSize,
            modifier = Modifier.weight(1f),
        )
    }
}

/** 「设备」小标题与内容合并成一行，避免标题和「设备 HDR」重复出现。 */
@Composable
private fun DeviceLine(
    value: String,
    titleColor: Color,
    valueColor: Color,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = "设备",
            color = titleColor,
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
        Spacer(Modifier.width(8.dp))
        Text(
            text = value,
            color = valueColor,
            fontSize = 9.5.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.End,
            modifier = Modifier.weight(1f),
        )
    }
}

/** 底部三组短信息，标签更窄、字号更小，保证一行放得下。 */
@Composable
private fun MiniSection(
    title: String,
    icon: ImageVector,
    rows: List<InfoRow>,
    accent: Color,
    titleColor: Color,
    labelColor: Color,
    valueColor: Color,
    highlightValues: Boolean,
    highlightMs: Int,
    stretchRows: Boolean = false,
    modifier: Modifier = Modifier,
) {
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = accent, modifier = Modifier.size(11.dp))
            Spacer(Modifier.width(4.dp))
            Text(title, color = titleColor, fontSize = 10.sp, fontWeight = FontWeight.SemiBold)
        }
        Spacer(Modifier.height(3.dp))
        Column(
            modifier = if (stretchRows) Modifier.weight(1f) else Modifier,
            verticalArrangement = if (stretchRows) Arrangement.SpaceBetween else Arrangement.Top,
        ) {
            rows.forEach { row ->
                InfoRowLine(
                    row = row,
                    labelWidth = 56.dp,
                    labelSize = 9.5.sp,
                    valueSize = 9.5.sp,
                    labelColor = labelColor,
                    valueColor = valueColor,
                    accent = accent,
                    highlightValues = highlightValues,
                    highlightMs = highlightMs,
                )
            }
        }
    }
}

/** 数值变化时短暂点亮为强调色，便于观察丢帧、码率、缓冲抖动。 */
@Composable
private fun ValueText(
    value: String,
    color: Color,
    highlightColor: Color,
    highlight: Boolean,
    highlightMs: Int,
    fontSize: TextUnit,
    modifier: Modifier = Modifier,
) {
    var previous by remember { mutableStateOf(value) }
    var lit by remember { mutableStateOf(false) }
    LaunchedEffect(value) {
        if (highlight && value != previous) {
            lit = true
            delay(highlightMs.coerceIn(300, 3000).toLong())
            lit = false
        }
        previous = value
    }
    Text(
        text = value,
        color = if (lit) highlightColor else color,
        fontSize = fontSize,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier,
    )
}

/** 文字胶囊徽章，用于「徽章样式 = 文字」时替代图形标。 */
@Composable
private fun BadgeChip(text: String, accent: Color) {
    Text(
        text = text,
        color = accent,
        fontSize = 8.5.sp,
        fontWeight = FontWeight.SemiBold,
        maxLines = 1,
        modifier = Modifier
            .clip(RoundedCornerShape(4.dp))
            .background(accent.copy(alpha = 0.16f))
            .padding(horizontal = 4.dp, vertical = 1.dp),
    )
}
