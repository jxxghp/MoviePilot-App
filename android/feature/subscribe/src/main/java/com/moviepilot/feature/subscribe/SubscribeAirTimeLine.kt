package com.moviepilot.feature.subscribe

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.HelpOutline
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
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

/** 逐卡懒加载上映或首个缺集排期；即将上线、今天、已过和待定保持各自语义样式。 */
@Composable
internal fun SubscribeAirTimeLine(sub: SubscribeItemDto, repository: MoviePilotRepository, refreshToken: Int) {
    val colors = LocalMoviePilotColors.current
    val episode = remember(sub) {
        SubscribeAirSchedule.targetEpisode(
            sub.totalEpisode, sub.startEpisode, sub.lackEpisode, sub.completedEpisode, sub.note,
            sub.bestVersion, sub.bestVersionFull, sub.currentPriority, sub.episodePriority,
        )
    }
    if (sub.mediaId.isBlank() || sub.mediaSource.isBlank() ||
        (sub.type != "电影" && (sub.type != "电视剧" || episode == null))
    ) return
    val key = listOf(sub.mediaSource, sub.mediaId, sub.type, sub.season, sub.episodeGroup)
    var snapshot by remember(key, refreshToken) { mutableStateOf(repository.cachedSubscribeAirSchedule(sub)) }
    var loading by remember(key, refreshToken) { mutableStateOf(snapshot == null) }
    LaunchedEffect(key, refreshToken) {
        snapshot = repository.fetchSubscribeAirSchedule(sub)
        loading = false
    }
    if (loading) {
        Box(Modifier.size(120.dp, 24.dp).background(colors.chipFill, CircleShape))
        return
    }
    val schedule = snapshot ?: return
    val projection = SubscribeAirSchedule.project(
        if (sub.type == "电影") null else episode,
        if (sub.type == "电影") schedule.releaseDate else schedule.episodeAirDates[episode],
    )
    val phase = projection.phase
    val accent = if (sub.state == "S") colors.textMuted else colors.accent
    val active = phase == SubscribeAirPhase.UPCOMING || phase == SubscribeAirPhase.TODAY
    val border = if (active) accent.copy(alpha = 0.3f) else colors.textMuted.copy(alpha = 0.35f)
    Row(
        modifier = Modifier
            .heightIn(min = 24.dp)
            .background(accent.copy(alpha = when (phase) {
                SubscribeAirPhase.UPCOMING -> 0.12f
                SubscribeAirPhase.TODAY -> 0.20f
                else -> 0f
            }), CircleShape)
            .drawBehind {
                if (phase != SubscribeAirPhase.PASSED) drawRoundRect(
                    color = border, cornerRadius = CornerRadius(size.height / 2),
                    style = Stroke(1.dp.toPx(), pathEffect = if (phase == SubscribeAirPhase.PENDING)
                        PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx())) else null),
                )
            }
            .padding(horizontal = if (phase == SubscribeAirPhase.PASSED) 0.dp else 8.dp, vertical = 3.dp)
            .clearAndSetSemantics { contentDescription = projection.accessibilityText },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(
            when (phase) {
                SubscribeAirPhase.UPCOMING -> Icons.Rounded.CalendarMonth
                SubscribeAirPhase.TODAY -> Icons.Rounded.AutoAwesome
                SubscribeAirPhase.PASSED -> Icons.Rounded.CheckCircle
                SubscribeAirPhase.PENDING -> Icons.AutoMirrored.Rounded.HelpOutline
            }, null, Modifier.size(13.dp), tint = if (active) accent else colors.textSecondary,
        )
        Text(
            projection.title, fontSize = 12.sp,
            fontWeight = if (phase == SubscribeAirPhase.TODAY) FontWeight.SemiBold else FontWeight.Normal,
            color = when (phase) {
                SubscribeAirPhase.TODAY -> accent
                SubscribeAirPhase.UPCOMING -> colors.textPrimary
                else -> colors.textSecondary
            }, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false),
        )
        projection.relativeText?.let { relative ->
            Text(
                relative, fontSize = 10.sp, maxLines = 1,
                fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
                color = if (active) accent else colors.textMuted,
            )
        }
    }
}
