package com.moviepilot.pluginhost

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import kotlinx.serialization.json.JsonObject
import kotlin.math.abs

/** 将插件图表原生绘制为 Compose Canvas，并提供可展开的逐点数据明细。 */
@Composable
internal fun NativePluginChart(props: JsonObject) {
    val spec = remember(props) { parseNativePluginChart(props) }
    val colors = LocalMoviePilotColors.current
    var detailsExpanded by remember(props) { mutableStateOf(false) }
    val chartValues = spec.series.flatMap { series -> series.points.mapIndexed { i, point -> "${series.name} · ${point.x ?: (i + 1)}: ${point.y?.let(::chartValueText) ?: "缺测"}" } }
    val accessibleValues = chartValues.joinToString("；")
    val isCircular = spec.kind in setOf(NativePluginChartKind.PIE, NativePluginChartKind.DONUT, NativePluginChartKind.RADIAL_BAR)
    CinematicPanel(padding = 16.dp, cornerRadius = 20.dp, showsShadow = false) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(spec.title, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
            spec.warnings.forEach { Text(it, color = colors.textMuted, fontSize = 12.sp) }
            when {
                spec.kind == NativePluginChartKind.UNSUPPORTED -> Unit
                spec.dataState == NativePluginChartDataState.NO_DATA -> Text("暂无图表数据", color = colors.textMuted, fontSize = 13.sp)
                spec.dataState == NativePluginChartDataState.ALL_ZERO -> Text("数据均为 0", color = colors.textMuted, fontSize = 13.sp)
                spec.pointCountExceeded -> Text("点数过多，已停止绘图；请展开查看完整数据明细。", color = colors.textMuted, fontSize = 13.sp)
                isCircular -> CircularChart(spec, modifier = Modifier.fillMaxWidth().height(spec.heightDp.coerceAtMost(320f).dp))
                else -> CartesianChart(spec, modifier = Modifier.fillMaxWidth().height(spec.heightDp.dp))
            }
            if (spec.legend && spec.series.size > 1) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    spec.series.forEachIndexed { index, series ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                            Box(Modifier.size(8.dp).clip(CircleShape).background(spec.chartColor(index)))
                            Text(series.name, color = colors.textSecondary, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
            Text(
                text = if (detailsExpanded) "隐藏数据明细" else "显示数据明细（${chartValues.size}）",
                color = colors.textSecondary,
                fontSize = 12.sp,
                modifier = Modifier.fillMaxWidth().clickable { detailsExpanded = !detailsExpanded }
                    .semantics { contentDescription = buildString { append("${spec.title}，图表数值："); append(accessibleValues.ifEmpty { "无数据" }) } }
                    .padding(vertical = 4.dp),
            )
            if (detailsExpanded) {
                if (chartValues.isEmpty()) Text("无数值", color = colors.textMuted, fontSize = 12.sp)
                else Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    chartValues.forEach { Text(it, color = colors.textSecondary, fontSize = 12.sp) }
                }
            }
        }
    }
}

@Composable
private fun CircularChart(spec: NativePluginChartSpec, modifier: Modifier) {
    val colors = LocalMoviePilotColors.current
    val points = spec.series.flatMap { it.points }
    val values = points.mapNotNull { it.y }
    if (values.isEmpty()) return
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Canvas(Modifier.size(132.dp).semantics {
            contentDescription = points.mapIndexed { i, p -> "${p.x ?: i}: ${p.y?.let(::chartValueText) ?: "缺测"}" }.joinToString("，")
        }) {
            val stroke = 18.dp.toPx()
            val inset = stroke / 2f
            val arcSize = Size(size.width - stroke, size.height - stroke)
            when (spec.kind) {
                NativePluginChartKind.RADIAL_BAR -> {
                    val ringSpacing = minOf(stroke * 0.9f, (size.minDimension - 4.dp.toPx()).coerceAtLeast(1f) / (points.size * 2f))
                    val ringStroke = ringSpacing * 0.72f
                    points.forEachIndexed { index, point ->
                        val y = point.y ?: return@forEachIndexed
                        val diameter = size.minDimension - 4.dp.toPx() - index * ringSpacing * 2f
                        if (diameter <= 0f) return@forEachIndexed
                        val ringSize = Size(diameter, diameter)
                        val offset = Offset((size.width - diameter) / 2f, (size.height - diameter) / 2f)
                        drawArc(spec.chartColor(index).copy(alpha = 0.18f), -90f, 360f, false, offset, ringSize, style = Stroke(ringStroke))
                        drawArc(spec.chartColor(index), -90f, (y.coerceIn(0.0, 100.0) * 3.6).toFloat(), false, offset, ringSize, style = Stroke(ringStroke, cap = StrokeCap.Round))
                    }
                }
                NativePluginChartKind.PIE, NativePluginChartKind.DONUT -> {
                    val positiveTotal = values.filter { it > 0 }.sum()
                    if (positiveTotal > 0.0) {
                        var angle = -90f
                        points.forEachIndexed { index, point ->
                            val value = point.y ?: return@forEachIndexed
                            if (value <= 0.0) return@forEachIndexed
                            val sweep = (value / positiveTotal * 360.0).toFloat()
                            drawArc(spec.chartColor(index), angle, sweep, spec.kind == NativePluginChartKind.PIE, Offset(inset, inset), arcSize,
                                style = if (spec.kind == NativePluginChartKind.DONUT) Stroke(stroke, cap = StrokeCap.Butt) else Fill)
                            angle += sweep
                        }
                    }
                }
                else -> Unit
            }
        }
        if (spec.legend) Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            points.forEachIndexed { index, point ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(spec.chartColor(index)))
                        Text(point.x ?: "项 ${index + 1}", color = colors.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Text(point.y?.let { if (spec.kind == NativePluginChartKind.RADIAL_BAR) "${chartValueText(it)}%" else chartValueText(it) } ?: "缺测",
                        color = colors.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
private fun CartesianChart(spec: NativePluginChartSpec, modifier: Modifier) {
    val colors = LocalMoviePilotColors.current
    val points = spec.series.flatMap { it.points }
    val yValues = points.mapNotNull { it.y }
    if (yValues.isEmpty()) return
    var minY = spec.domainMin
    var maxY = spec.domainMax
    if (minY == maxY) { minY -= 1.0; maxY += 1.0 }
    val numericX = points.filter { it.y != null }.all { it.numericX != null }
    val xValues = points.mapNotNull { it.numericX }
    val minX = xValues.minOrNull() ?: 0.0
    val maxX = xValues.maxOrNull() ?: maxOf(1.0, points.maxOfOrNull { it.x?.toDoubleOrNull() ?: 0.0 } ?: 1.0)
    val horizontal = spec.kind == NativePluginChartKind.BAR && spec.horizontal
    Column(modifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Canvas(Modifier.fillMaxWidth().weight(1f).semantics { contentDescription = points.mapIndexed { i, p -> "${p.x ?: i}: ${p.y?.let(::chartValueText) ?: "缺测"}" }.joinToString("，") }) {
        val padLeft = 8.dp.toPx(); val padRight = 8.dp.toPx(); val padTop = 8.dp.toPx(); val padBottom = 8.dp.toPx()
        val plotW = (size.width - padLeft - padRight).coerceAtLeast(1f)
        val plotH = (size.height - padTop - padBottom).coerceAtLeast(1f)
        val ySpan = (maxY - minY).takeIf { it > 0 } ?: 1.0
        val zeroY = padTop + ((maxY - 0.0) / ySpan).toFloat().coerceIn(0f, 1f) * plotH
        for (step in 0..3) {
            val gy = padTop + plotH * (step / 3f)
            drawLine(colors.divider, Offset(padLeft, gy), Offset(size.width - padRight, gy), 1.dp.toPx())
        }
        if (horizontal) {
            val categoryCount = spec.series.maxOfOrNull { it.points.size }?.coerceAtLeast(1) ?: 1
            val groupH = plotH / categoryCount
            val seriesCount = spec.series.size.coerceAtLeast(1)
            val barH = (groupH * 0.68f / seriesCount).coerceAtMost(22.dp.toPx())
            val zeroX = padLeft + ((0.0 - minY) / ySpan).toFloat().coerceIn(0f, 1f) * plotW
            val positiveStack = DoubleArray(categoryCount)
            val negativeStack = DoubleArray(categoryCount)
            spec.series.forEachIndexed { sIndex, series -> series.points.forEachIndexed { index, point ->
                val value = point.y ?: return@forEachIndexed
                val startValue = if (spec.stacked) if (value >= 0) positiveStack[index] else negativeStack[index] else 0.0
                val endValue = startValue + value
                if (spec.stacked) { if (value >= 0) positiveStack[index] = endValue else negativeStack[index] = endValue }
                val x0 = padLeft + ((startValue - minY) / ySpan).toFloat() * plotW
                val x1 = padLeft + ((endValue - minY) / ySpan).toFloat() * plotW
                val centerY = padTop + groupH * index + groupH / 2f + (sIndex - (seriesCount - 1) / 2f) * barH
                drawRoundRect(spec.chartColor(sIndex), Offset(minOf(x0, x1), centerY - barH / 2), Size(abs(x1 - x0).coerceAtLeast(1f), barH), CornerRadius(4.dp.toPx()))
            } }
            drawLine(colors.textMuted.copy(alpha = .65f), Offset(zeroX, padTop), Offset(zeroX, size.height - padBottom), 1.dp.toPx())
        } else if (spec.kind == NativePluginChartKind.BAR) {
            val categories = spec.series.maxOfOrNull { it.points.size }?.coerceAtLeast(1) ?: 1
            val slotW = plotW / categories
            val seriesCount = spec.series.size.coerceAtLeast(1)
            val barW = (slotW * 0.68f / if (spec.stacked) 1 else seriesCount).coerceAtMost(28.dp.toPx())
            val stackedSegments = if (spec.stacked) planNativePluginStackedBarSegments(spec.series) else emptyList()
            spec.series.forEachIndexed { sIndex, series -> series.points.forEachIndexed { i, point ->
                val value = point.y ?: return@forEachIndexed
                val segment = stackedSegments.getOrNull(sIndex)?.getOrNull(i)
                val startVal = segment?.start ?: 0.0
                val endVal = segment?.end ?: value
                val y0 = padTop + ((maxY - startVal) / ySpan).toFloat() * plotH
                val y1 = padTop + ((maxY - endVal) / ySpan).toFloat() * plotH
                val centerX = if (numericX && !spec.stacked && maxX > minX && point.numericX != null) {
                    padLeft + ((point.numericX - minX) / (maxX - minX)).toFloat() * plotW
                } else padLeft + i * slotW + slotW / 2f
                val x = if (spec.stacked) centerX - barW / 2 else centerX - barW * seriesCount / 2 + sIndex * barW
                drawRoundRect(spec.chartColor(sIndex), Offset(x, minOf(y0, y1)), Size((barW - 2.dp.toPx()).coerceAtLeast(1f), abs(y1 - y0).coerceAtLeast(1f)), CornerRadius(4.dp.toPx()))
            } }
            drawLine(colors.textMuted.copy(alpha = .65f), Offset(padLeft, zeroY), Offset(size.width - padRight, zeroY), 1.dp.toPx())
        } else {
            spec.series.forEachIndexed { sIndex, series ->
                val color = spec.chartColor(sIndex)
                val runs = mutableListOf<MutableList<Offset>>()
                series.points.forEachIndexed { index, point ->
                    val value = point.y
                    if (value == null) { if (runs.lastOrNull()?.isNotEmpty() == true) runs.add(mutableListOf()); return@forEachIndexed }
                        val x = if (numericX) {
                            val axisX = point.numericX ?: if (series.points.size > 1) minX + (maxX - minX) * index.toDouble() / (series.points.size - 1) else minX
                            if (maxX > minX) padLeft + ((axisX - minX) / (maxX - minX)).toFloat() * plotW else padLeft + plotW / 2f
                        } else if (series.points.size > 1) padLeft + index.toFloat() / (series.points.size - 1) * plotW else padLeft + plotW / 2f
                    val y = padTop + ((maxY - value) / ySpan).toFloat() * plotH
                    if (runs.isEmpty()) runs.add(mutableListOf())
                    runs.last().add(Offset(x, y))
                }
                runs.filter { it.isNotEmpty() }.forEach { run ->
                    if (spec.kind == NativePluginChartKind.AREA && run.size >= 2) {
                        val path = Path().apply { moveTo(run.first().x, zeroY); run.forEach { lineTo(it.x, it.y) }; lineTo(run.last().x, zeroY); close() }
                        drawPath(path, color.copy(alpha = .16f))
                    }
                    if (run.size >= 2) {
                        val path = Path().apply { moveTo(run.first().x, run.first().y); run.drop(1).forEach { lineTo(it.x, it.y) } }
                        drawPath(path, color, style = Stroke(2.5.dp.toPx(), cap = StrokeCap.Round))
                    }
                    run.forEach { drawCircle(color, 3.dp.toPx(), it) }
                }
            }
        }
        }
        if (spec.categories.isNotEmpty()) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(spec.categories.first(), color = colors.textMuted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (spec.categories.size >= 3) Text(spec.categories[spec.categories.size / 2], color = colors.textMuted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (spec.categories.size >= 2) Text(spec.categories.last(), color = colors.textMuted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

private fun NativePluginChartSpec.chartColor(index: Int): Color = Color(colors[index % colors.size])
private fun chartValueText(value: Double): String = if (value % 1.0 == 0.0) value.toLong().toString() else String.format("%.2f", value).trimEnd('0').trimEnd('.')
