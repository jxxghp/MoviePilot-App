package com.moviepilot.feature.settings

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.media.subtitle.SubtitleFontStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** 字节数格式化为 MB/KB，用于字体占用展示。 */
internal fun formatFontBytes(bytes: Long): String = when {
    bytes >= 1024L * 1024L -> "%.1f MB".format(bytes / 1024.0 / 1024.0)
    bytes >= 1024L -> "%.0f KB".format(bytes / 1024.0)
    else -> "$bytes B"
}

/**
 * 字幕字体管理（独立二级页）：
 * - 顶部展示已用空间与字体数量，下方列表可滚动，方便字体较多时管理；
 * - 底部固定「导入字体」，空列表时额外显示说明；
 * - 字体只影响 MPV 与原生内核的字幕渲染，下次播放生效。
 */
@Composable
fun SubtitleFontsScreen(onBack: () -> Unit) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current

    var fonts by remember { mutableStateOf(SubtitleFontStore.list(context)) }
    var systemMode by remember { mutableStateOf(SubtitleFontStore.isSystemMode(context)) }
    val totalBytes = remember(fonts) { fonts.sumOf { it.length() } }

    val fontPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            val added = withContext(Dispatchers.IO) {
                uris.mapNotNull { uri -> SubtitleFontStore.import(context, uri) }
            }
            fonts = SubtitleFontStore.list(context)
            snackbar?.showSnackbar(
                if (added.isEmpty()) {
                    "字体导入失败，请确认是 ttf / otf / ttc 文件"
                } else {
                    "已导入 ${added.size} 个字体，下次播放生效"
                },
            )
        }
    }

    fun removeFont(font: File) {
        scope.launch {
            withContext(Dispatchers.IO) { SubtitleFontStore.delete(context, font) }
            fonts = SubtitleFontStore.list(context)
            snackbar?.showSnackbar("已删除字体：${font.name}")
        }
    }

    /** 上移/下移字体，顺序决定原生内核默认字体（第 1 项）。 */
    fun moveFont(font: File, delta: Int) {
        scope.launch {
            withContext(Dispatchers.IO) { SubtitleFontStore.move(context, font, delta) }
            fonts = SubtitleFontStore.list(context)
        }
    }

    /** 关闭后仅使用系统字体，已导入的字体文件保留，可随时重新打开。 */
    fun setCustomFontsEnabled(enabled: Boolean) {
        scope.launch {
            withContext(Dispatchers.IO) { SubtitleFontStore.setSystemMode(context, !enabled) }
            systemMode = !enabled
            snackbar?.showSnackbar(
                if (enabled) "已启用自定义字体，下次播放生效" else "已关闭自定义字体，当前使用系统字体",
            )
        }
    }

    ExpressiveTintedScaffold(
        title = "字幕字体",
        subtitle = "MPV 与原生内核共用的字幕字体",
        onBack = onBack,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = margin),
        ) {
            LazyColumn(
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(top = 14.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                item(key = "usage") {
                    CinematicPanel(padding = 0.dp, showsShadow = false) {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = "字库占用",
                                color = colors.textMuted,
                                fontSize = 11.sp,
                            )
                            Text(
                                text = formatFontBytes(totalBytes),
                                color = colors.textPrimary,
                                fontSize = 26.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            if (fonts.isEmpty()) {
                                Text(
                                    text = "还没有导入自定义字体，当前使用系统字体",
                                    color = colors.textMuted,
                                    fontSize = 12.sp,
                                )
                            } else {
                                Text(
                                    text = when {
                                        systemMode -> "当前使用系统字体 · ${fonts.size} 个已导入字体未启用"
                                        else -> "${fonts.size} 个自定义字体 · 第 1 项为原生内核默认字体"
                                    },
                                    color = if (systemMode) colors.textMuted else colors.accent,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.Medium,
                                )
                                if (fonts.size > 1) {
                                    // 多个字体时才展示体积占比色带，单字体满条没有信息量。
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .height(8.dp)
                                            .clip(CircleShape),
                                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        fonts.forEachIndexed { index, font ->
                                            val alpha = when (index % 4) {
                                                0 -> 1.0f
                                                1 -> 0.72f
                                                2 -> 0.5f
                                                else -> 0.32f
                                            }
                                            Box(
                                                modifier = Modifier
                                                    .weight(font.length().coerceAtLeast(1L).toFloat())
                                                    .fillMaxSize()
                                                    .background(colors.accent.copy(alpha = alpha)),
                                            )
                                        }
                                    }
                                    Text(
                                        text = "色带长度 = 各字体体积占比",
                                        color = colors.textMuted,
                                        fontSize = 11.sp,
                                    )
                                }
                            }
                        }
                    }
                }

                if (fonts.isNotEmpty()) {
                    item(key = "mode") {
                        CinematicPanel(padding = 0.dp, showsShadow = false) {
                            NativeFormToggleRow(
                                label = "使用自定义字幕字体",
                                subtitle = if (systemMode) {
                                    "当前使用系统字体；已导入字体保留，打开即恢复"
                                } else {
                                    "关闭后仅使用系统字体，已导入字体保留"
                                },
                                checked = !systemMode,
                                onCheckedChange = { setCustomFontsEnabled(it) },
                            )
                        }
                    }
                }

                if (fonts.isEmpty()) {
                    item(key = "empty") {
                        CinematicPanel(padding = 0.dp, showsShadow = false) {
                            Column(
                                modifier = Modifier.fillMaxWidth().padding(16.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text("尚未导入自定义字体", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                Text(
                                    "字幕字体按「自定义字体 → 系统字体」顺序查找；系统也没有对应字形时会显示为空白。",
                                    color = colors.textMuted,
                                    fontSize = 12.sp,
                                )
                            }
                        }
                    }
                } else {
                    item(key = "section") {
                        Text(
                            text = if (systemMode) "已导入字体（未启用）" else "已导入字体",
                            color = colors.textMuted,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier.padding(start = 4.dp),
                        )
                    }
                    itemsIndexed(fonts, key = { _, font -> font.absolutePath }) { index, font ->
                        val percent = if (totalBytes > 0L) font.length() * 100.0 / totalBytes else 0.0
                        CinematicPanel(padding = 0.dp, showsShadow = false) {
                            Column {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(start = 16.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        ) {
                                            Text(
                                                text = font.name,
                                                color = if (systemMode) colors.textMuted else colors.textPrimary,
                                                fontSize = 14.sp,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f, fill = false),
                                            )
                                            if (index == 0 && !systemMode) {
                                                Text(
                                                    text = "默认",
                                                    color = colors.accent,
                                                    fontSize = 10.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    modifier = Modifier
                                                        .clip(RoundedCornerShape(4.dp))
                                                        .background(colors.accent.copy(alpha = 0.14f))
                                                        .padding(horizontal = 5.dp, vertical = 1.dp),
                                                )
                                            }
                                        }
                                        Text(
                                            text = "${formatFontBytes(font.length())} · ${"%.0f".format(percent)}%",
                                            color = colors.textMuted,
                                            fontSize = 12.sp,
                                        )
                                    }
                                    IconButton(
                                        onClick = { moveFont(font, -1) },
                                        enabled = index > 0,
                                        modifier = Modifier.size(36.dp),
                                    ) {
                                        Icon(
                                            Icons.Rounded.KeyboardArrowUp,
                                            contentDescription = "上移字体",
                                            tint = colors.textMuted.copy(alpha = if (index > 0) 1f else 0.3f),
                                            modifier = Modifier.size(20.dp),
                                        )
                                    }
                                    IconButton(
                                        onClick = { moveFont(font, 1) },
                                        enabled = index < fonts.lastIndex,
                                        modifier = Modifier.size(36.dp),
                                    ) {
                                        Icon(
                                            Icons.Rounded.KeyboardArrowDown,
                                            contentDescription = "下移字体",
                                            tint = colors.textMuted.copy(alpha = if (index < fonts.lastIndex) 1f else 0.3f),
                                            modifier = Modifier.size(20.dp),
                                        )
                                    }
                                    IconButton(
                                        onClick = { removeFont(font) },
                                        modifier = Modifier.size(36.dp),
                                    ) {
                                        Icon(
                                            Icons.Rounded.Delete,
                                            contentDescription = "删除字体",
                                            tint = colors.textMuted,
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                }
                                if (index != fonts.lastIndex) {
                                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(start = 16.dp))
                                }
                            }
                        }
                    }
                }
            }

            // 底部固定导入入口；是否启用自定义字体在上方开关里控制。
            Button(
                onClick = { fontPicker.launch(arrayOf("*/*")) },
                colors = ButtonDefaults.buttonColors(
                    containerColor = colors.accent,
                    contentColor = colors.primaryButtonFg,
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = bottomOverlayInset + 16.dp, top = 8.dp)
                    .height(46.dp),
            ) {
                Text("导入字体", fontSize = 14.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

/** 字体概况：数量、总占用、是否启用自定义字体。 */
data class SubtitleFontSummary(val count: Int, val totalBytes: Long, val enabled: Boolean)

/** 供播放偏好页展示字体概况的轻量摘要。 */
@Composable
fun subtitleFontSummary(): SubtitleFontSummary {
    val context = LocalContext.current
    return remember(context) {
        val files = SubtitleFontStore.list(context)
        SubtitleFontSummary(
            count = files.size,
            totalBytes = files.sumOf { it.length() },
            enabled = !SubtitleFontStore.isSystemMode(context),
        )
    }
}
