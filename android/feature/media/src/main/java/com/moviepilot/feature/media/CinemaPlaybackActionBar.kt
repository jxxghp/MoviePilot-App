package com.moviepilot.feature.media

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import java.util.Locale
import kotlin.math.roundToInt

/** 白色影院播放胶囊的深炭黑前景色，深浅色模式下均保持高对比度。 */
internal val CinemaPillInk = Color(0xFF18181F)

/** 详情页已观看 / 已订阅图标的语义激活绿。 */
internal val CinemaSemanticGreen = Color(0xFF34C759)

/** 详情页收藏图标的语义激活红。 */
internal val CinemaSemanticRed = Color(0xFFFF3B30)

/** 将毫秒级续播位置格式化为固定宽度的 `HH:MM:SS` 影院时间码（如 `00:15:15`）。 */
internal fun formatCinemaTimecode(positionMs: Long): String {
    val totalSec = (positionMs / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L
    val m = (totalSec % 3600L) / 60L
    val s = totalSec % 60L
    return String.format(Locale.US, "%02d:%02d:%02d", h, m, s)
}

/**
 * 计算内嵌于白色播放胶囊中的横向进度填充比例（`0f..1f`）。
 * 存在有效未播完续播点时将视觉下限钳位到 `0.08f`、上限到 `0.95f`，保证起步阶段也能清晰看到左侧进度段。
 */
internal fun computeCinemaProgressFraction(
    resumePositionMs: Long,
    durationMs: Long?,
    playedPercentage: Double,
    isPlayed: Boolean,
): Float {
    if (isPlayed || resumePositionMs <= 0L) return 0f
    val raw = when {
        durationMs != null && durationMs > 0L -> resumePositionMs.toFloat() / durationMs.toFloat()
        playedPercentage > 0.0 -> (playedPercentage / 100.0).toFloat()
        else -> 0f
    }
    return raw.coerceIn(0.08f, 0.95f)
}

/** 将首播/上映日期格式化为居中规格行使用的中文年月日（如 `2026年12月16日`），缺失时回退年份。 */
internal fun formatCinemaPremiereDate(premiereDate: String?, year: String?): String? {
    val raw = premiereDate?.trim().orEmpty()
    val match = Regex("^(\\d{4})-(\\d{1,2})-(\\d{1,2})").find(raw)
    if (match != null) {
        val y = match.groupValues[1]
        val m = match.groupValues[2].toIntOrNull()
        val d = match.groupValues[3].toIntOrNull()
        if (m != null && d != null && m in 1..12 && d in 1..31) {
            return "${y}年${m}月${d}日"
        }
    }
    return year?.trim()?.takeIf { it.isNotBlank() }
}

/** 将有效播放时长格式化为居中规格行使用的简洁小时/分钟文案（如 `2 小时 29 分钟`）。 */
internal fun formatCinemaDuration(durationMs: Long?): String? {
    val ms = durationMs ?: return null
    if (ms <= 0L) return null
    val totalMin = (ms / 60_000L).coerceAtLeast(1L)
    val hours = totalMin / 60L
    val mins = totalMin % 60L
    return when {
        hours > 0L && mins > 0L -> "$hours 小时 $mins 分钟"
        hours > 0L -> "$hours 小时"
        else -> "$totalMin 分钟"
    }
}

/** 将视频轨帧率文本规范化为紧凑标签（如 `23.976` / `24.0` -> `24FPS`）。 */
internal fun formatCinemaFrameRate(frameRate: String?): String? {
    val clean = frameRate?.trim().orEmpty()
    if (clean.isEmpty()) return null
    val numeric = clean.removeSuffix("fps").removeSuffix("FPS").trim().toDoubleOrNull()
    if (numeric != null && numeric > 0.0) {
        return "${numeric.roundToInt()}FPS"
    }
    return if (clean.endsWith("fps", ignoreCase = true)) clean.uppercase(Locale.US) else null
}

/** 将媒体文件体积格式化为紧凑规格文案（如 `30.26G` 或 `850M`）。 */
internal fun formatCinemaCompactFileSize(bytes: Long?): String? {
    val b = bytes ?: return null
    if (b <= 0L) return null
    val gb = b / (1024.0 * 1024.0 * 1024.0)
    return when {
        gb >= 100.0 -> String.format(Locale.US, "%.1fG", gb)
        gb >= 1.0 -> String.format(Locale.US, "%.2fG", gb).replace(Regex("\\.?0+G$"), "G")
        else -> String.format(Locale.US, "%.0fM", b / (1024.0 * 1024.0))
    }
}

/**
 * 居中展示的紧凑分级描边徽标（如 `PG-13` / `TV-MA`），置于片名 Logo 与规格行之间。
 */
@Composable
internal fun CinemaOfficialRatingBadge(
    rating: String,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val shape = RoundedCornerShape(4.dp)
    val borderColor = if (colors.isDark) {
        Color.White.copy(alpha = 0.45f)
    } else {
        colors.textSecondary.copy(alpha = 0.48f)
    }
    Box(
        modifier = modifier
            .clip(shape)
            .border(0.8.dp, borderColor, shape)
            .padding(horizontal = 6.dp, vertical = 1.5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = rating.trim(),
            color = if (colors.isDark) Color.White.copy(alpha = 0.88f) else colors.textPrimary.copy(alpha = 0.82f),
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * 第一层主操作：全宽居中白色跑道型播放胶囊，内嵌左侧观影进度填充与等宽时间码。
 * 手机竖屏贴合左右边距展开，平板/折叠屏/横屏限宽 `460.dp` 保持视觉均衡。
 */
@Composable
internal fun CinemaPlayProgressPill(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    timecode: String? = null,
    progressFraction: Float = 0f,
    icon: ImageVector = Icons.Rounded.PlayArrow,
    enabled: Boolean = true,
    isCompactLandscape: Boolean = false,
) {
    val colors = LocalMoviePilotColors.current
    val height: Dp = if (isCompactLandscape) 44.dp else 50.dp
    val clampedProgress = progressFraction.coerceIn(0f, 1f)
    val borderColor = if (colors.isDark) {
        Color.White.copy(alpha = 0.18f)
    } else {
        Color.Black.copy(alpha = 0.06f)
    }
    val progressOverlayColor = Color.Black.copy(alpha = if (colors.isDark) 0.11f else 0.075f)

    Box(
        modifier = modifier.fillMaxWidth(),
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            onClick = onClick,
            enabled = enabled,
            shape = CircleShape,
            color = Color.White,
            border = BorderStroke(0.6.dp, borderColor),
            shadowElevation = if (colors.isDark) 0.dp else 4.dp,
            modifier = Modifier
                .fillMaxWidth()
                .widthIn(max = 460.dp)
                .height(height)
                .alpha(if (enabled) 1f else 0.56f),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .clip(CircleShape),
            ) {
                if (clampedProgress > 0f) {
                    Box(
                        modifier = Modifier
                            .fillMaxHeight()
                            .fillMaxWidth(clampedProgress)
                            .align(Alignment.CenterStart)
                            .background(progressOverlayColor),
                    )
                }
                Row(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = 20.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center,
                ) {
                    Icon(
                        imageVector = icon,
                        contentDescription = null,
                        tint = CinemaPillInk,
                        modifier = Modifier.size(20.dp),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = label,
                        color = CinemaPillInk,
                        fontSize = if (isCompactLandscape) 14.sp else 15.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (!timecode.isNullOrBlank()) {
                        Spacer(Modifier.width(6.dp))
                        Text(
                            text = timecode,
                            color = CinemaPillInk.copy(alpha = 0.76f),
                            fontSize = if (isCompactLandscape) 14.sp else 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            style = TextStyle(fontFeatureSettings = "tnum"),
                            maxLines = 1,
                            softWrap = false,
                        )
                    }
                }
            }
        }
    }
}

/**
 * 未入库详情页使用的第一层居中主操作胶囊（添加订阅 / 已订阅 / 搜索资源），与播放胶囊共享宽度和高度规范。
 */
@Composable
internal fun CinemaPrimaryActionPill(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    containerColor: Color = Color.White,
    contentColor: Color = CinemaPillInk,
    enabled: Boolean = true,
    isCompactLandscape: Boolean = false,
) {
    val colors = LocalMoviePilotColors.current
    val height: Dp = if (isCompactLandscape) 44.dp else 50.dp
    val borderColor = if (containerColor == Color.White) {
        if (colors.isDark) Color.White.copy(alpha = 0.18f) else Color.Black.copy(alpha = 0.06f)
    } else {
        Color.White.copy(alpha = if (colors.isDark) 0.18f else 0.12f)
    }
    Box(
        modifier = modifier.fillMaxWidth(),
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            onClick = onClick,
            enabled = enabled,
            shape = CircleShape,
            color = containerColor,
            border = BorderStroke(0.6.dp, borderColor),
            shadowElevation = if (colors.isDark) 0.dp else 4.dp,
            modifier = Modifier
                .fillMaxWidth()
                .widthIn(max = 460.dp)
                .height(height)
                .alpha(if (enabled) 1f else 0.56f),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 20.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = contentColor,
                    modifier = Modifier.size(19.dp),
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    text = label,
                    color = contentColor,
                    fontSize = if (isCompactLandscape) 14.sp else 15.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/**
 * 第二层辅助图标行：紧贴主胶囊下方居中排列，提供从头播放、已观看、收藏、订阅、订阅文件详情与搜索资源入口。
 */
@Composable
internal fun CinemaSecondaryActionRow(
    modifier: Modifier = Modifier,
    content: @Composable RowScope.() -> Unit,
) {
    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/**
 * 第二层单个极简无边框圆钮（48dp 触控热区 + 22dp 图标），默认采用柔和前景色，激活态使用语义色。
 */
@Composable
internal fun CinemaSecondaryIconButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    enabled: Boolean = true,
) {
    val colors = LocalMoviePilotColors.current
    val resolvedTint = (tint ?: colors.textPrimary.copy(alpha = 0.68f)).let { base ->
        if (enabled) base else base.copy(alpha = base.alpha * 0.48f)
    }
    Box(
        modifier = modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = resolvedTint,
            modifier = Modifier.size(22.dp),
        )
    }
}
