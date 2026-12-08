package com.moviepilot.pluginhost

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.AlignmentLine
import androidx.compose.ui.layout.FirstBaseline
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import kotlin.math.roundToInt
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 将已校验的语义色/CSS 色映射到宿主主题；不调用 Android 色彩解析，便于保持相同规则。 */
@Composable
internal fun nativePluginTextColor(spec: NativePluginTextSpec): Color {
    val colors = LocalMoviePilotColors.current
    val color = when (spec.color) {
        "primary" -> colors.accent
        "secondary" -> colors.textSecondary
        "success" -> colors.success
        "error", "danger" -> colors.danger
        "warning" -> colors.warning
        "info" -> colors.info
        else -> nativePluginCssArgb(spec.color)?.let { Color(it.toInt()) } ?: colors.textPrimary
    }
    return color.copy(alpha = color.alpha * spec.opacity)
}

/** 供普通 Text 和 AnnotatedString 各 run 共用；可用结果 .toSpanStyle() 保留独立文字样式。 */
@Composable
internal fun nativePluginComposeTextStyle(spec: NativePluginTextSpec): TextStyle = TextStyle(
    color = nativePluginTextColor(spec),
    fontSize = spec.fontSizeSp.sp,
    fontWeight = FontWeight(spec.weight),
    lineHeight = spec.lineHeightSp?.sp ?: TextUnit.Unspecified,
    textAlign = when (spec.textAlign) {
        NativePluginTextAlign.Start -> TextAlign.Start
        NativePluginTextAlign.Center -> TextAlign.Center
        NativePluginTextAlign.End -> TextAlign.End
        NativePluginTextAlign.Justify -> TextAlign.Justify
    },
)

/** 按简化盒模型应用边距/尺寸；margin 在外，padding 在内，不添加背景或点击行为。 */
internal fun Modifier.nativePluginLayoutBox(spec: NativePluginLayoutSpec): Modifier {
    var result = padding(
        start = spec.margin.startDp.dp, top = spec.margin.topDp.dp,
        end = spec.margin.endDp.dp, bottom = spec.margin.bottomDp.dp,
    )
    val min = spec.minWidthDp
    val max = spec.maxWidthDp?.let { maxOf(it, min ?: 0f) }
    if (min != null || max != null) result = result.widthIn(min = min?.dp ?: Dp.Unspecified, max = max?.dp ?: Dp.Unspecified)
    spec.widthDp?.let { result = result.width(it.dp) }
    spec.heightDp?.let { result = result.height(it.dp) }
    return result.padding(
        start = spec.padding.startDp.dp, top = spec.padding.topDp.dp,
        end = spec.padding.endDp.dp, bottom = spec.padding.bottomDp.dp,
    )
}

/** 直接发射 Text 而不是 Column，保留 FirstBaseline；text 默认不设置三行截断。 */
@Composable
internal fun NativePluginNodeText(
    text: String,
    props: JsonObject,
    component: String = "span",
    modifier: Modifier = Modifier,
    context: NativePluginStyleContext = NativePluginStyleContext(),
    inherited: NativePluginTextSpec? = null,
) {
    val spec = parseNativePluginTextSpec(props, component, context, inherited)
    if (spec.hidden || text.isEmpty()) return
    Text(
        text = text,
        modifier = modifier.nativePluginLayoutBox(parseNativePluginLayout(props, context)),
        style = nativePluginComposeTextStyle(spec),
        maxLines = spec.maxLines ?: Int.MAX_VALUE,
        softWrap = spec.softWrap,
        overflow = if (spec.overflowEllipsis) TextOverflow.Ellipsis else TextOverflow.Clip,
    )
}

/** Flex 测量元数据通过 layoutId 交给宿主最外 Box，不需要 RowScope/FlowRow 实验 API。 */
private data class NativePluginLayoutChild(
    val index: Int,
    val element: JsonElement,
    val spec: NativePluginLayoutSpec,
)

/** 计算后的像素位置，基线由直接子项向上传播，宿主包装必须保留 alignment lines。 */
private data class NativePluginChildPlacement(val placeable: Placeable, val x: Int, val y: Int)

private fun Placeable.firstBaselineOrNull(): Int? = this[FirstBaseline].takeUnless { it == AlignmentLine.Unspecified }

private fun NativePluginLayoutSpec.isAtomicHorizontalGroup(): Boolean =
    display in setOf(NativePluginDisplay.Flex, NativePluginDisplay.InlineFlex) &&
        direction in setOf(NativePluginFlexDirection.Row, NativePluginFlexDirection.RowReverse) && wrap == NativePluginFlexWrap.NoWrap

/**
 * 受限 Flex/Block 容器：支持任意数量子项、整组换行、方向、间距、justify 和基线对齐。
 *
 * renderChild 必须只产生一个可测量根节点，并把提供的 modifier 放到该节点，例如
 * Box(modifier, propagateMinConstraints = true) { RenderNode(...) }；叶 Text 不再套 Column。
 * 无 wrap 的嵌套水平 Flex 作为原子组测量，因此外层只能在金额组与状态标签之间换行。
 * 未实现浏览器完整 flex-basis/shrink 算法；grow 仅分配 nowrap 且主轴有界时的剩余空间。
 */
@Composable
internal fun NativePluginLayout(
    props: JsonObject,
    children: List<JsonElement>,
    modifier: Modifier = Modifier,
    context: NativePluginStyleContext = NativePluginStyleContext(),
    renderChild: @Composable (JsonElement, Modifier) -> Unit,
) {
    val spec = parseNativePluginLayout(props, context)
    if (spec.hidden) return
    val entries = children.mapIndexedNotNull { index, child ->
        val childProps = (child as? JsonObject)?.get("props") as? JsonObject ?: JsonObject(emptyMap())
        val childSpec = parseNativePluginLayout(childProps, context)
        if (childSpec.hidden) null else NativePluginLayoutChild(index, child, childSpec)
    }.sortedWith(compareBy<NativePluginLayoutChild> { it.spec.order }.thenBy { it.index })
    Layout(
        content = { entries.forEach { renderChild(it.element, Modifier.layoutId(it)) } },
        modifier = modifier.nativePluginLayoutBox(spec),
    ) { measurables, constraints ->
        val isFlex = spec.display in setOf(NativePluginDisplay.Flex, NativePluginDisplay.InlineFlex)
        val horizontal = isFlex && spec.direction in setOf(NativePluginFlexDirection.Row, NativePluginFlexDirection.RowReverse)
        val reversed = isFlex && spec.direction in setOf(NativePluginFlexDirection.RowReverse, NativePluginFlexDirection.ColumnReverse)
        val maxMain = (if (horizontal) constraints.maxWidth else constraints.maxHeight).takeUnless { it == Constraints.Infinity }
        val wrap = isFlex && spec.wrap != NativePluginFlexWrap.NoWrap && maxMain != null
        val mainGap = (if (horizontal) spec.columnGapDp else spec.rowGapDp).dp.roundToPx()
        val crossGap = (if (horizontal) spec.rowGapDp else spec.columnGapDp).dp.roundToPx()
        val metadata = measurables.mapIndexed { index, measurable ->
            (measurable.layoutId as? NativePluginLayoutChild) ?: entries.getOrNull(index)
        }
        val measured = arrayOfNulls<Placeable>(measurables.size)
        val growIndices = if (isFlex && !wrap && maxMain != null) measurables.indices.filter { metadata[it]?.spec?.flexGrow?.let { grow -> grow > 0f } == true } else emptyList()
        fun measure(index: Int, allocatedMain: Int? = null): Placeable {
            val childSpec = metadata[index]?.spec
            val align = childSpec?.alignSelf ?: spec.align
            val childConstraints = if (horizontal) {
                val limit = when {
                    allocatedMain != null -> allocatedMain
                    childSpec?.isAtomicHorizontalGroup() == true -> Constraints.Infinity
                    else -> constraints.maxWidth
                }
                val crossMin = if (align == NativePluginAlign.Stretch && childSpec?.heightDp == null && constraints.minHeight == constraints.maxHeight) constraints.minHeight else 0
                Constraints(
                    minWidth = allocatedMain ?: 0, maxWidth = limit,
                    minHeight = crossMin, maxHeight = constraints.maxHeight,
                )
            } else {
                val crossMin = if (align == NativePluginAlign.Stretch && constraints.hasBoundedWidth) constraints.maxWidth else 0
                Constraints(
                    minWidth = crossMin, maxWidth = constraints.maxWidth,
                    minHeight = allocatedMain ?: 0,
                    maxHeight = allocatedMain ?: if (wrap) constraints.maxHeight else Constraints.Infinity,
                )
            }
            return measurables[index].measure(childConstraints).also { measured[index] = it }
        }
        measurables.indices.filterNot { it in growIndices }.forEach { measure(it) }
        if (growIndices.isNotEmpty()) {
            val occupied = measured.filterNotNull().sumOf { if (horizontal) it.width.toLong() else it.height.toLong() }
            var remaining = ((maxMain ?: 0).toLong() - occupied - mainGap.toLong() * (measurables.size - 1).coerceAtLeast(0))
                .coerceIn(0, 1_000_000).toInt()
            var remainingGrow = growIndices.sumOf { (metadata[it]?.spec?.flexGrow ?: 0f).toDouble() }.toFloat()
            growIndices.forEach { index ->
                val grow = metadata[index]?.spec?.flexGrow ?: 0f
                val allocation = if (remainingGrow > 0f) (remaining * grow / remainingGrow).roundToInt().coerceIn(0, remaining) else 0
                measure(index, allocation)
                remaining -= allocation; remainingGrow -= grow
            }
        }
        val items = measured.mapIndexedNotNull { index, placeable -> placeable?.let {
            NativePluginFlowItem(
                index, if (horizontal) it.width else it.height, if (horizontal) it.height else it.width,
                if (horizontal) it.firstBaselineOrNull() else null,
                metadata[index]?.spec?.alignSelf ?: spec.align,
            )
        } }
        val lines = planNativePluginFlowLines(items, maxMain, mainGap, wrap)
        val naturalMain = lines.maxOfOrNull { it.mainSize } ?: 0
        val naturalCross = (lines.sumOf { it.crossSize.toLong() } + crossGap.toLong() * (lines.size - 1).coerceAtLeast(0)).coerceAtMost(1_000_000).toInt()
        val desiredWidth = if (horizontal) {
            if (spec.display != NativePluginDisplay.InlineFlex && constraints.hasBoundedWidth) constraints.maxWidth else naturalMain
        } else {
            if (spec.display != NativePluginDisplay.InlineFlex && constraints.hasBoundedWidth) constraints.maxWidth else naturalCross
        }
        val width = constraints.constrainWidth(desiredWidth)
        val height = constraints.constrainHeight(if (horizontal) naturalCross else naturalMain)
        val availableMain = if (horizontal) width else height
        val availableCross = if (horizontal) height else width
        val placements = mutableListOf<NativePluginChildPlacement>()
        var crossCursor = 0
        lines.forEach { line ->
            val distribution = nativePluginAxisSpacing(spec.justify, availableMain, line.mainSize, line.items.size)
            var cursor = distribution.startPx
            // 单行/单列必须使用容器实际交叉轴空间，否则 fillMaxWidth 的 Column 居中无效。
            val lineExtent = if (lines.size == 1) availableCross else line.crossSize
            val lineCross = if (spec.wrap == NativePluginFlexWrap.WrapReverse) availableCross - crossCursor - lineExtent else crossCursor
            line.items.forEach { item ->
                val p = measured[item.index] ?: return@forEach
                val alignedCross = when (item.align) {
                    NativePluginAlign.Center -> (lineExtent - item.crossSize) / 2
                    NativePluginAlign.End -> lineExtent - item.crossSize
                    NativePluginAlign.Baseline -> if (horizontal) (line.baseline ?: item.crossSize) - (item.baseline ?: item.crossSize) else 0
                    else -> 0
                }
                val main = if (reversed) availableMain - cursor.roundToInt() - item.mainSize else cursor.roundToInt()
                val cross = lineCross + alignedCross
                placements += NativePluginChildPlacement(p, if (horizontal) main else cross, if (horizontal) cross else main)
                cursor += item.mainSize + mainGap + distribution.extraGapPx
            }
            crossCursor += line.crossSize + crossGap
        }
        val baseline = placements.mapNotNull { p -> p.placeable.firstBaselineOrNull()?.let { p.y + it } }.minOrNull()
        layout(width, height, if (baseline != null) mapOf(FirstBaseline to baseline) else emptyMap()) {
            placements.forEach { it.placeable.placeRelative(it.x, it.y) }
        }
    }
}

/** 已测量栅格单元的数据；固定跨度与 offset 都相对完整父宽除以 12，余量不会重新分摊。 */
private data class NativePluginMeasuredGridCell(
    val index: Int,
    val column: NativePluginResponsiveColumn,
    val offsetPx: Int,
    val fixedWidthPx: Int?,
)

/**
 * 受限响应式 12 栅格，按容器 dp 宽度选择断点，支持 Auto/Flex、offset、order 和基线。
 *
 * renderChild 与 NativePluginLayout 使用同一单根/modifier 契约。固定 cols6 单独一行也只占一半。
 * 水平 gutter 使用单元内部左右各半间距，不用 weight 归一；不实现网页的负外边距。
 * widthDp 可供宿主明确选择断点；为空时取 BoxWithConstraints 的实际可用宽度。
 */
@Composable
internal fun NativePluginResponsiveGrid(
    props: JsonObject,
    children: List<JsonObject>,
    modifier: Modifier = Modifier,
    widthDp: Float? = null,
    breakpoints: NativePluginGridBreakpoints = NativePluginGridBreakpoints(),
    renderChild: @Composable (JsonObject, Modifier) -> Unit,
) {
    val baseSpec = parseNativePluginLayout(props)
    if (baseSpec.hidden) return
    val classes = nativePluginClassTokens(props)
    val style = nativePluginStyleDeclarations(props)
    fun flag(name: String): Boolean = (props[name] as? JsonPrimitive)?.content?.lowercase() in setOf("true", "", "1")
    val noGutters = flag("no-gutters") || flag("noGutters")
    val defaultGap = if (flag("dense")) 6f else 10f
    val horizontalGutter = when {
        noGutters -> 0f
        "gap" in style || "column-gap" in style || classes.any { it.startsWith("ga-") || it.startsWith("gx-") } -> baseSpec.columnGapDp
        else -> defaultGap
    }
    val verticalGutter = when {
        noGutters -> 0f
        "gap" in style || "row-gap" in style || classes.any { it.startsWith("ga-") || it.startsWith("gy-") } -> baseSpec.rowGapDp
        else -> defaultGap
    }
    BoxWithConstraints(modifier = modifier.nativePluginLayoutBox(baseSpec), propagateMinConstraints = true) {
        val breakpointWidth = widthDp?.takeIf { it.isFinite() && it >= 0f }
            ?: maxWidth.value.takeIf { it.isFinite() } ?: 360f
        val columns = planNativePluginResponsiveColumns(children, breakpointWidth, breakpoints)
        Layout(
            content = {
                columns.forEach { column ->
                    renderChild(column.node, Modifier.layoutId(column).padding(horizontal = (horizontalGutter / 2f).dp))
                }
            },
        ) { measurables, constraints ->
            val width = constraints.constrainWidth(
                if (constraints.hasBoundedWidth) constraints.maxWidth else breakpointWidth.dp.roundToPx().coerceAtLeast(0),
            )
            val measured = arrayOfNulls<Placeable>(measurables.size)
            val cells = measurables.mapIndexed { index, measurable ->
                val column = (measurable.layoutId as? NativePluginResponsiveColumn) ?: columns[index]
                val offset = (width.toLong() * column.offset / 12).toInt()
                val fixedWidth = when (val policy = column.width) {
                    is NativePluginResponsiveWidth.Span -> (width.toLong() * policy.cols / 12).toInt()
                    NativePluginResponsiveWidth.Auto -> {
                        // Auto 要以固有宽度测量；否则 VCol 内的块容器会误把 maxWidth 当成整行宽。
                        measured[index] = measurable.measure(Constraints(maxHeight = constraints.maxHeight))
                        measured[index]!!.width
                    }
                    NativePluginResponsiveWidth.Flex -> null
                }
                if (column.width is NativePluginResponsiveWidth.Span) measured[index] = measurable.measure(
                    Constraints(minWidth = fixedWidth!!, maxWidth = fixedWidth, maxHeight = constraints.maxHeight),
                )
                NativePluginMeasuredGridCell(index, column, offset, fixedWidth)
            }
            val rows = mutableListOf<List<NativePluginMeasuredGridCell>>()
            val current = mutableListOf<NativePluginMeasuredGridCell>()
            var reserved = 0L
            fun flush() {
                if (current.isNotEmpty()) rows += current.toList()
                current.clear(); reserved = 0
            }
            cells.forEach { cell ->
                // Flex 至少预留一个像素，避免与占满 12 份的列错误挤在同一行。
                val needed = cell.offsetPx.toLong() + (cell.fixedWidthPx ?: if (width > 0) 1 else 0)
                if (current.isNotEmpty() && reserved + needed > width) flush()
                current += cell; reserved += needed
            }
            flush()
            val rowGap = verticalGutter.dp.roundToPx()
            val placements = mutableListOf<NativePluginChildPlacement>()
            var y = 0
            rows.forEach { row ->
                var remaining = (width.toLong() - row.sumOf { it.offsetPx.toLong() + (it.fixedWidthPx ?: 0) })
                    .coerceIn(0, width.toLong()).toInt()
                var flexLeft = row.count { it.fixedWidthPx == null }
                row.filter { it.fixedWidthPx == null }.forEach { cell ->
                    val allocation = if (flexLeft > 0) remaining / flexLeft else 0
                    measured[cell.index] = measurables[cell.index].measure(
                        Constraints(minWidth = allocation, maxWidth = allocation, maxHeight = constraints.maxHeight),
                    )
                    remaining -= allocation; flexLeft -= 1
                }
                val items = row.map { cell ->
                    val p = measured[cell.index]!!
                    val childProps = cell.column.node["props"] as? JsonObject ?: JsonObject(emptyMap())
                    NativePluginFlowItem(
                        cell.index, p.width, p.height, p.firstBaselineOrNull(),
                        parseNativePluginLayout(childProps).alignSelf ?: baseSpec.align,
                    )
                }
                val line = planNativePluginFlowLines(items).firstOrNull()
                val rowHeight = line?.crossSize ?: 0
                val occupied = row.sumOf { it.offsetPx.toLong() + measured[it.index]!!.width }.coerceAtMost(1_000_000).toInt()
                val distribution = nativePluginAxisSpacing(baseSpec.justify, width, occupied, row.size)
                var x = distribution.startPx
                row.zip(items).forEach { (cell, item) ->
                    x += cell.offsetPx
                    val cross = when (item.align) {
                        NativePluginAlign.Center -> (rowHeight - item.crossSize) / 2
                        NativePluginAlign.End -> rowHeight - item.crossSize
                        NativePluginAlign.Baseline -> (line?.baseline ?: item.crossSize) - (item.baseline ?: item.crossSize)
                        else -> 0
                    }
                    val p = measured[cell.index]!!
                    placements += NativePluginChildPlacement(p, x.roundToInt(), y + cross)
                    x += p.width + distribution.extraGapPx
                }
                y = (y.toLong() + rowHeight + rowGap).coerceAtMost(1_000_000).toInt()
            }
            if (rows.isNotEmpty()) y -= rowGap
            val height = constraints.constrainHeight(y.coerceAtLeast(0))
            val baseline = placements.mapNotNull { p -> p.placeable.firstBaselineOrNull()?.let { p.y + it } }.minOrNull()
            layout(width, height, if (baseline != null) mapOf(FirstBaseline to baseline) else emptyMap()) {
                placements.forEach { it.placeable.placeRelative(it.x, it.y) }
            }
        }
    }
}
