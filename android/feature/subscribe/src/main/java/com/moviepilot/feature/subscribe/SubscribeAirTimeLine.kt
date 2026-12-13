package com.moviepilot.feature.subscribe

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.HelpOutline
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.History
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SubscribeAirPhase
import com.moviepilot.rustbridge.SubscribeAirSchedule
import com.moviepilot.rustbridge.SubscribeItemDto

private val OnMediaSurface = Color(0xFF0A0F18)
private val OnMediaPrimary = Color(0xFFF8FAFC)

/** 逐卡懒加载上映或首个缺集排期；即将上线、今天、已过和待定保持各自语义样式。 */
@Composable
internal fun SubscribeAirTimeLine(
    sub: SubscribeItemDto,
    repository: MoviePilotRepository,
    refreshToken: Int,
    onDarkMedia: Boolean = false,
) {
    val colors = LocalMoviePilotColors.current
    val episode = remember(sub) {
        SubscribeAirSchedule.targetEpisode(
            sub.totalEpisode, sub.startEpisode, sub.lackEpisode, sub.completedEpisode, sub.note,
            sub.bestVersion, sub.bestVersionFull, sub.currentPriority, sub.episodePriority,
        )
    }
    if (sub.mediaId.isBlank() || sub.mediaSource.isBlank() ||
        (sub.type != "电影" && (sub.type != "电视剧" || sub.season == null || episode == null))
    ) return
    val key = listOf(sub.mediaSource, sub.mediaId, sub.type, sub.season, sub.episodeGroup)
    var snapshot by remember(key, refreshToken) { mutableStateOf(repository.cachedSubscribeAirSchedule(sub)) }
    var loading by remember(key, refreshToken) { mutableStateOf(snapshot == null) }
    LaunchedEffect(key, refreshToken) {
        snapshot = repository.fetchSubscribeAirSchedule(sub)
        loading = false
    }
    if (loading) {
        val skeletonColor = if (onDarkMedia) Color.White.copy(alpha = 0.14f) else colors.chipFill
        Box(Modifier.size(120.dp, 24.dp).background(skeletonColor, CircleShape))
        return
    }
    val schedule = snapshot ?: return
    val projection = SubscribeAirSchedule.project(
        if (sub.type == "电影") null else episode,
        if (sub.type == "电影") schedule.releaseDate else schedule.episodeAirDates[episode],
    )
    val phase = projection.phase
    val paused = sub.state == "S"
    val luminousAccent = lerp(colors.accent, Color.White, 0.36f)
    val accent = when {
        onDarkMedia && paused -> OnMediaPrimary.copy(alpha = 0.68f)
        onDarkMedia -> luminousAccent
        paused -> colors.textMuted
        else -> colors.accent
    }
    val active = phase == SubscribeAirPhase.UPCOMING || phase == SubscribeAirPhase.TODAY
    val hasUpcomingPill = phase == SubscribeAirPhase.UPCOMING && projection.relativeText != null
    val fill = if (onDarkMedia) {
        when (phase) {
            SubscribeAirPhase.UPCOMING -> OnMediaSurface.copy(alpha = 0.58f)
            SubscribeAirPhase.TODAY -> lerp(OnMediaSurface, accent, 0.24f).copy(alpha = 0.72f)
            SubscribeAirPhase.PASSED -> OnMediaSurface.copy(alpha = 0.48f)
            SubscribeAirPhase.PENDING -> OnMediaSurface.copy(alpha = 0.36f)
        }
    } else {
        when (phase) {
            SubscribeAirPhase.UPCOMING -> accent.copy(alpha = if (colors.isDark) 0.14f else 0.10f)
            SubscribeAirPhase.TODAY -> accent.copy(alpha = if (colors.isDark) 0.24f else 0.18f)
            SubscribeAirPhase.PASSED -> colors.textPrimary.copy(alpha = if (colors.isDark) 0.055f else 0.04f)
            SubscribeAirPhase.PENDING -> accent.copy(alpha = 0f)
        }
    }
    val border = if (onDarkMedia) {
        when (phase) {
            SubscribeAirPhase.TODAY -> accent.copy(alpha = 0.68f)
            SubscribeAirPhase.UPCOMING -> Color.White.copy(alpha = 0.22f)
            SubscribeAirPhase.PASSED -> Color.White.copy(alpha = 0.12f)
            SubscribeAirPhase.PENDING -> Color.White.copy(alpha = 0.34f)
        }
    } else {
        when (phase) {
            SubscribeAirPhase.TODAY -> accent.copy(alpha = 0.50f)
            SubscribeAirPhase.UPCOMING -> accent.copy(alpha = 0.30f)
            else -> colors.textMuted.copy(alpha = 0.40f)
        }
    }
    val secondaryColor = if (onDarkMedia) OnMediaPrimary.copy(alpha = 0.78f) else colors.textSecondary
    val mutedColor = if (onDarkMedia) OnMediaPrimary.copy(alpha = 0.62f) else colors.textMuted
    val primaryColor = if (onDarkMedia) OnMediaPrimary.copy(alpha = 0.94f) else colors.textPrimary
    Row(
        modifier = Modifier
            .heightIn(min = 24.dp)
            .background(fill, CircleShape)
            .drawBehind {
                if (onDarkMedia || phase != SubscribeAirPhase.PASSED) drawRoundRect(
                    color = border, cornerRadius = CornerRadius(size.height / 2),
                    style = Stroke(0.85.dp.toPx(), pathEffect = if (phase == SubscribeAirPhase.PENDING)
                        PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx())) else null),
                )
            }
            .padding(start = 8.dp, end = if (hasUpcomingPill) 4.dp else 9.dp, top = 3.dp, bottom = 3.dp)
            .clearAndSetSemantics { contentDescription = projection.accessibilityText },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(
            when (phase) {
                SubscribeAirPhase.UPCOMING -> Icons.Rounded.CalendarMonth
                SubscribeAirPhase.TODAY -> Icons.Rounded.AutoAwesome
                // 已过使用时间回溯图标，避免与剧集「已入库」勾选语义混淆。
                SubscribeAirPhase.PASSED -> Icons.Rounded.History
                SubscribeAirPhase.PENDING -> Icons.AutoMirrored.Rounded.HelpOutline
            }, null, Modifier.size(13.dp), tint = if (active) accent else secondaryColor,
        )
        Text(
            projection.title, fontSize = 12.sp,
            fontWeight = when (phase) {
                SubscribeAirPhase.TODAY -> FontWeight.SemiBold
                SubscribeAirPhase.UPCOMING -> FontWeight.Medium
                else -> FontWeight.Normal
            },
            color = when (phase) {
                SubscribeAirPhase.TODAY -> accent
                SubscribeAirPhase.UPCOMING -> primaryColor
                else -> secondaryColor
            }, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false),
        )
        projection.relativeText?.let { relative ->
            if (phase == SubscribeAirPhase.UPCOMING) {
                val pillBg = if (onDarkMedia) {
                    if (paused) Color.White.copy(alpha = 0.14f) else accent.copy(alpha = 0.24f)
                } else {
                    accent.copy(alpha = if (colors.isDark) 0.24f else 0.16f)
                }
                Text(
                    relative, fontSize = 11.sp, maxLines = 1, softWrap = false,
                    fontWeight = FontWeight.SemiBold,
                    color = if (onDarkMedia && !paused) OnMediaPrimary else accent,
                    modifier = Modifier
                        .background(pillBg, CircleShape)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            } else {
                Text(
                    "· $relative", fontSize = 11.sp, maxLines = 1, softWrap = false,
                    fontWeight = FontWeight.Normal,
                    color = mutedColor,
                )
            }
        }
    }
}
