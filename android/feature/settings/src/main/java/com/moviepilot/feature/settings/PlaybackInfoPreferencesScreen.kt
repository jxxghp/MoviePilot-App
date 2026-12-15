package com.moviepilot.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.MoviePilotColors
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.media.playinfo.PlaybackBadgeStyle
import com.moviepilot.media.playinfo.PlaybackCodecSplash
import com.moviepilot.media.playinfo.PlaybackInfoContent
import com.moviepilot.media.playinfo.applyingSections
import com.moviepilot.media.playinfo.demoPlaybackInfoSnapshot
import com.moviepilot.media.playinfo.splashAccent
import com.moviepilot.media.playinfo.splashAlignment

/**
 * 播放信息面板设置（独立全屏页）：顶部预览 + 面板外观 + 显示内容 + 行为。
 *
 * 预览与播放器内的真面板复用同一个 `PlaybackInfoContent`，通过缩小 `LocalDensity`
 * 做 1:1 缩略，改任何一项都会立刻反映在预览上。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PlaybackInfoPreferencesScreen(onBack: () -> Unit) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val store = remember(context) { PlaybackPreferencesStore(context) }
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val bottomOverlayInset = LocalBottomOverlayInset.current

    val enabledSections = remember(store.infoSections) {
        store.infoSections.split(',').map { it.trim() }.filter { it.isNotBlank() }.toSet()
    }
    val badgeStyle = when (store.infoBadgeStyle) {
        "text" -> PlaybackBadgeStyle.TEXT
        "off" -> PlaybackBadgeStyle.OFF
        else -> PlaybackBadgeStyle.IMAGE
    }
    val splashVisible = store.infoSplashEnabled && badgeStyle != PlaybackBadgeStyle.OFF &&
        ("video" in enabledSections || "audio" in enabledSections)
    val previewSnapshot = remember(enabledSections) {
        demoPlaybackInfoSnapshot().applyingSections(enabledSections)
    }
    // 预览分区切换放在页面层，避免设置变化导致列表项重建时被重置。
    var previewTab by remember { mutableStateOf(0) }
    // 任一外观设置变化都换一个 item key，强制重画预览，避免复用旧排版。
    val previewSignature = listOf(
        store.infoPanelSize,
        store.infoDensity,
        store.infoBadgeStyle,
        store.infoBackgroundOpacity,
        store.infoValueHighlight,
        store.infoHighlightMs,
        store.infoSplashEnabled,
        store.infoSplashPosition,
        store.infoSplashColor,
        store.infoSections,
        previewTab,
    ).joinToString("|")

    ExpressiveTintedScaffold(
        title = "播放信息面板",
        subtitle = store.infoSummaryText,
        onBack = onBack,
    ) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = margin,
                end = margin,
                top = 14.dp,
                bottom = bottomOverlayInset + 28.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item(key = "info_preview_$previewSignature") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "预览",
                        color = colors.textSecondary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        NativeAdaptivePill(
                            title = "播放信息",
                            selected = previewTab == 0,
                            onClick = { previewTab = 0 },
                        )
                        NativeAdaptivePill(
                            title = "开播徽章",
                            selected = previewTab == 1,
                            onClick = { previewTab = 1 },
                        )
                    }
                    val panelFraction = when (store.infoPanelSize) {
                        "compact" -> 0.60f
                        "wide" -> 0.90f
                        else -> 0.84f
                    }
                    val previewScale = 0.46f * when (store.infoDensity) {
                        "small" -> 0.92f
                        "large" -> 1.08f
                        else -> 1f
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .aspectRatio(16f / 9f)
                            .clip(RoundedCornerShape(18.dp))
                            .background(Color(0xFF0C0D10))
                            .border(1.dp, colors.divider, RoundedCornerShape(18.dp)),
                    ) {
                        val density = LocalDensity.current
                        CompositionLocalProvider(
                            LocalDensity provides Density(
                                density = density.density * previewScale,
                                fontScale = density.fontScale,
                            ),
                        ) {
                            Box(modifier = Modifier.fillMaxSize()) {
                                if (previewTab == 0) {
                                    // 模拟播放画面上的面板卡片：宽度/背景不透明度跟随设置。
                                    // 高度与播放器横屏面板保持一致（0.86），预览与真面板同比例。
                                    Box(
                                        modifier = Modifier
                                            .align(Alignment.Center)
                                            .fillMaxWidth(panelFraction)
                                            .fillMaxHeight(0.86f)
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(Color(0xFF15161A).copy(alpha = store.infoBackgroundOpacity / 100f))
                                            .border(1.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(10.dp)),
                                    ) {
                                        PlaybackInfoContent(
                                            snapshot = previewSnapshot,
                                            accent = colors.accent,
                                            badgeStyle = badgeStyle,
                                            highlightValues = store.infoValueHighlight,
                                            highlightMs = store.infoHighlightMs,
                                            headerEndPadding = 0,
                                            landscape = true,
                                            modifier = Modifier
                                                .fillMaxSize()
                                                .padding(8.dp),
                                        )
                                    }
                                } else {
                                    Text(
                                        "模拟播放画面",
                                        color = Color.White.copy(alpha = 0.35f),
                                        fontSize = 11.sp,
                                        modifier = Modifier
                                            .align(Alignment.TopStart)
                                            .padding(6.dp),
                                    )
                                    if (splashVisible) {
                                        PlaybackCodecSplash(
                                            visible = true,
                                            snapshot = previewSnapshot,
                                            accent = splashAccent(store.infoSplashColor, colors.accent),
                                            badgeStyle = badgeStyle,
                                            modifier = Modifier
                                                .align(splashAlignment(store.infoSplashPosition))
                                                .padding(6.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                    Text(
                        "当前：${store.infoSummaryText} · 背景 ${store.infoBackgroundOpacity}% · " +
                            if (splashVisible) "开播徽章开" else "开播徽章关",
                        color = colors.textMuted,
                        fontSize = 12.sp,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            item(key = "info_appearance") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "面板外观",
                        color = colors.textSecondary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    CinematicPanel(padding = 16.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            OptionRow(
                                title = "面板尺寸",
                                options = listOf("compact" to "紧凑 60%", "standard" to "标准 84%", "wide" to "宽敞 90%"),
                                selected = store.infoPanelSize,
                                colors = colors,
                                onSelect = { store.updateInfoPanelSize(it) },
                            )
                            HorizontalDivider(color = colors.divider)
                            OptionRow(
                                title = "字号密度",
                                options = listOf("small" to "小", "standard" to "标准", "large" to "大"),
                                selected = store.infoDensity,
                                colors = colors,
                                onSelect = { store.updateInfoDensity(it) },
                            )
                            HorizontalDivider(color = colors.divider)
                            OptionRow(
                                title = "徽章样式",
                                options = listOf("image" to "图形标", "text" to "文字胶囊", "off" to "关闭"),
                                selected = store.infoBadgeStyle,
                                colors = colors,
                                onSelect = { store.updateInfoBadgeStyle(it) },
                            )
                            HorizontalDivider(color = colors.divider)
                            OptionRow(
                                title = "背景不透明度",
                                options = listOf(
                                    "0" to "0%",
                                    "25" to "25%",
                                    "50" to "50%",
                                    "75" to "75%",
                                    "100" to "100%",
                                ),
                                selected = store.infoBackgroundOpacity.toString(),
                                colors = colors,
                                onSelect = { store.updateInfoBackgroundOpacity(it.toIntOrNull() ?: 75) },
                            )
                            HorizontalDivider(color = colors.divider)
                            OptionRow(
                                title = "自动关闭",
                                options = listOf("0" to "不自动", "5" to "5 秒", "10" to "10 秒"),
                                selected = store.infoAutoHideSeconds.toString(),
                                colors = colors,
                                onSelect = { store.updateInfoAutoHideSeconds(it.toIntOrNull() ?: 0) },
                            )
                        }
                    }
                }
            }

            item(key = "info_sections") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "显示内容",
                        color = colors.textSecondary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    CinematicPanel(padding = 16.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            SectionToggle(
                                title = "视频技术详情",
                                subtitle = "分辨率、编码、位深、帧率、码率、解码器",
                                checked = "video" in enabledSections,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSection("video", it) },
                            )
                            SectionToggle(
                                title = "HDR 深度",
                                subtitle = "HDR 徽章与色彩空间",
                                checked = "hdr" in enabledSections,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSection("hdr", it) },
                            )
                            SectionToggle(
                                title = "音频与声道图",
                                subtitle = "编码、声道、Atmos/DTS:X、采样率、语言与布局图",
                                checked = "audio" in enabledSections,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSection("audio", it) },
                            )
                            SectionToggle(
                                title = "实时状态",
                                subtitle = "丢帧、缓冲、实时码率、音画同步",
                                checked = "realtime" in enabledSections,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSection("realtime", it) },
                            )
                            SectionToggle(
                                title = "蓝光信息",
                                subtitle = "播放列表、章节数、音轨与字幕条数",
                                checked = "bluray" in enabledSections,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSection("bluray", it) },
                            )
                            SectionToggle(
                                title = "设备状态",
                                subtitle = "热状态、本进程内存、设备 HDR 能力",
                                checked = "system" in enabledSections,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSection("system", it) },
                            )
                            SectionToggle(
                                title = "文件名",
                                subtitle = "面板底部居中显示当前片源文件名",
                                checked = "file" in enabledSections,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSection("file", it) },
                            )
                        }
                    }
                }
            }

            item(key = "info_splash") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "开播徽章",
                        color = colors.textSecondary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    CinematicPanel(padding = 16.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            SectionToggle(
                                title = "启用开播徽章",
                                subtitle = "起播 1 秒后在指定位置浮出编解码/HDR 徽章，数秒后淡出",
                                checked = store.infoSplashEnabled,
                                colors = colors,
                                onCheckedChange = { store.updateInfoSplashEnabled(it) },
                            )
                            if (splashVisible) {
                                HorizontalDivider(color = colors.divider)
                                OptionRow(
                                    title = "位置",
                                    options = listOf(
                                        "bottom_end" to "右下",
                                        "bottom_start" to "左下",
                                        "top_end" to "右上",
                                        "top_start" to "左上",
                                    ),
                                    selected = store.infoSplashPosition,
                                    colors = colors,
                                ) { store.updateInfoSplashPosition(it) }
                                HorizontalDivider(color = colors.divider)
                                OptionRow(
                                    title = "颜色",
                                    options = listOf(
                                        "theme" to "跟随主题",
                                        "white" to "白",
                                        "cyan" to "青",
                                        "gold" to "金",
                                    ),
                                    selected = store.infoSplashColor,
                                    colors = colors,
                                ) { store.updateInfoSplashColor(it) }
                                HorizontalDivider(color = colors.divider)
                                OptionRow(
                                    title = "停留时长",
                                    options = listOf("3" to "3 秒", "4" to "4 秒", "6" to "6 秒"),
                                    selected = store.infoSplashSeconds.toString(),
                                    colors = colors,
                                ) { store.updateInfoSplashSeconds(it.toIntOrNull() ?: 4) }
                            }
                        }
                    }
                }
            }

            item(key = "info_behavior") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "行为",
                        color = colors.textSecondary,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    CinematicPanel(padding = 16.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            SectionToggle(
                                title = "在播放器「更多」菜单显示入口",
                                subtitle = "关闭后播放器内不再出现「播放信息」",
                                checked = store.infoMenuEnabled,
                                colors = colors,
                                onCheckedChange = { store.updateInfoMenuEnabled(it) },
                            )
                            HorizontalDivider(color = colors.divider)
                            SectionToggle(
                                title = "数值变化高亮",
                                subtitle = "丢帧、缓冲、码率变化时短暂点亮强调色",
                                checked = store.infoValueHighlight,
                                colors = colors,
                                onCheckedChange = {
                                    store.updateInfoValueHighlight(it, store.infoHighlightMs)
                                },
                            )
                            if (store.infoValueHighlight) {
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    listOf(500 to "0.5 秒", 1000 to "1 秒", 2000 to "2 秒").forEach { (ms, label) ->
                                        NativeAdaptivePill(
                                            title = label,
                                            selected = store.infoHighlightMs == ms,
                                            onClick = { store.updateInfoValueHighlight(true, ms) },
                                        )
                                    }
                                }
                            }
                            HorizontalDivider(color = colors.divider)
                            NativeAdaptivePill(
                                title = "恢复默认",
                                selected = false,
                                onClick = {
                                    store.updateInfoPanelSize("standard")
                                    store.updateInfoDensity("standard")
                                    store.updateInfoBadgeStyle("image")
                                    store.updateInfoValueHighlight(true, 1000)
                                    store.updateInfoBackgroundOpacity(75)
                                    store.updateInfoAutoHideSeconds(0)
                                    store.updateInfoSplashEnabled(true)
                                    store.updateInfoSplashPosition("bottom_end")
                                    store.updateInfoSplashColor("theme")
                                    store.updateInfoSplashSeconds(4)
                                    PlaybackPreferencesStore.INFO_SECTION_ORDER.forEach {
                                        store.updateInfoSection(it, true)
                                    }
                                    store.updateInfoMenuEnabled(true)
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun OptionRow(
    title: String,
    options: List<Pair<String, String>>,
    selected: String,
    colors: MoviePilotColors,
    onSelect: (String) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            options.forEach { (value, label) ->
                NativeAdaptivePill(
                    title = label,
                    selected = selected == value,
                    onClick = { onSelect(value) },
                )
            }
        }
    }
}

@Composable
private fun SectionToggle(
    title: String,
    subtitle: String,
    checked: Boolean,
    colors: MoviePilotColors,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(2.dp))
            Text(subtitle, color = colors.textMuted, fontSize = 11.5.sp)
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}
