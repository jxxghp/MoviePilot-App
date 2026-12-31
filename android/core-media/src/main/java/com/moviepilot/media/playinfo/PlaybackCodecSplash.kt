package com.moviepilot.media.playinfo

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** 开播徽章位置。 */
enum class PlaybackSplashPosition {
    BOTTOM_END,
    BOTTOM_START,
    TOP_END,
    TOP_START,
}

/** 设置里的颜色档位映射到实际强调色；`theme` 跟随 App 主题。 */
fun splashAccent(colorKey: String, themeAccent: Color): Color = when (colorKey) {
    "white" -> Color(0xFFF1F3F5)
    "cyan" -> Color(0xFF4DD0E1)
    "gold" -> Color(0xFFE6C36A)
    else -> themeAccent
}

/** 设置里的位置键 → 枚举。 */
fun splashPositionOf(key: String): PlaybackSplashPosition = when (key) {
    "bottom_start" -> PlaybackSplashPosition.BOTTOM_START
    "bottom_end" -> PlaybackSplashPosition.BOTTOM_END
    "top_start" -> PlaybackSplashPosition.TOP_START
    else -> PlaybackSplashPosition.TOP_END
}

/** 位置 → Compose 对齐，播放器与设置页预览共用。 */
fun splashAlignment(key: String): Alignment = when (splashPositionOf(key)) {
    PlaybackSplashPosition.BOTTOM_START -> Alignment.BottomStart
    PlaybackSplashPosition.TOP_END -> Alignment.TopEnd
    PlaybackSplashPosition.TOP_START -> Alignment.TopStart
    PlaybackSplashPosition.BOTTOM_END -> Alignment.BottomEnd
}

/**
 * 开播徽章：进片后短暂浮出，显示视频 HDR 标、音频标、分辨率/帧率/布局与声道图。
 *
 * 与信息面板共用快照与徽章资源；颜色只作用于文字、边框与声道图，品牌图形标保持原样。
 */
@Composable
fun PlaybackCodecSplash(
    visible: Boolean,
    snapshot: PlaybackInfoSnapshot,
    accent: Color,
    modifier: Modifier = Modifier,
    badgeStyle: PlaybackBadgeStyle = PlaybackBadgeStyle.IMAGE,
) {
    if (badgeStyle == PlaybackBadgeStyle.OFF) return
    val video = splashTitle(snapshot)
    val audio = splashSubtitle(snapshot)
    val hasBadges = snapshot.hdrBadges.isNotEmpty() || snapshot.audioBadges.isNotEmpty()
    if (!hasBadges && video.isEmpty() && audio.isEmpty()) return
    AnimatedVisibility(
        visible = visible,
        modifier = modifier,
        enter = fadeIn(tween(260)) + slideInVertically(tween(260)) { it / 4 },
        exit = fadeOut(tween(420)),
    ) {
        Surface(
            shape = RoundedCornerShape(999.dp),
            color = Color(0x78101218),
            border = BorderStroke(0.5.dp, Color.White.copy(alpha = 0.16f)),
        ) {
            Row(
                modifier = Modifier.padding(horizontal = 13.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (hasBadges) Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (snapshot.hdrBadges.isNotEmpty()) {
                        BadgeStrip(snapshot.hdrBadges, badgeStyle, accent, height = 12)
                    }
                    if (snapshot.audioBadges.isNotEmpty()) {
                        BadgeStrip(snapshot.audioBadges, badgeStyle, accent, height = 11)
                    }
                }
                if (video.isNotEmpty() || audio.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    if (video.isNotEmpty()) Text(
                        text = video,
                        color = Color.White,
                        fontSize = 10.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (audio.isNotEmpty()) Text(
                        text = audio,
                        color = Color.White.copy(alpha = 0.62f),
                        fontSize = 9.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/** 开播徽章里的一排图形标；文字胶囊模式由调用方自行渲染。 */
@Composable
private fun BadgeStrip(
    badges: List<Int>,
    style: PlaybackBadgeStyle,
    accent: Color,
    height: Int,
) {
    if (style == PlaybackBadgeStyle.OFF) return
    Row(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        badges.forEach { res ->
            if (style == PlaybackBadgeStyle.IMAGE) {
                CodecBadge(resId = res, modifier = Modifier.height(height.dp))
            } else {
                val label = badgeLabel(res)
                if (label.isNotBlank()) {
                    Text(
                        text = label,
                        color = accent,
                        fontSize = 8.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        modifier = Modifier
                            .clip(RoundedCornerShape(4.dp))
                            .background(accent.copy(alpha = 0.16f))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
            }
        }
    }
}

/** 第一行：4K · 23.976 fps。 */
internal fun splashTitle(snapshot: PlaybackInfoSnapshot): String {
    val resolution = snapshot.videoRows.firstOrNull { it.label == "分辨率" }?.value
    val fps = snapshot.videoRows.firstOrNull { it.label == "帧率" }?.value
    val shortResolution = when {
        resolution == null -> null
        resolution.startsWith("3840") || resolution.startsWith("4096") -> "4K"
        resolution.startsWith("1920") -> "1080p"
        resolution.startsWith("1280") -> "720p"
        else -> resolution
    }
    return listOfNotNull(shortResolution, fps?.substringBefore(" fps")).joinToString(" · ")
}

/** 第二行：编码 · 声道布局。 */
internal fun splashSubtitle(snapshot: PlaybackInfoSnapshot): String {
    val codec = snapshot.audioRows.firstOrNull { it.label == "编码" }?.value
    val channels = snapshot.audioRows.firstOrNull { it.label == "声道" }?.value
    val spatial = snapshot.audioRows.firstOrNull { it.label == "对象" }?.value
    return listOfNotNull(codec, spatial, channels).joinToString(" · ")
}
