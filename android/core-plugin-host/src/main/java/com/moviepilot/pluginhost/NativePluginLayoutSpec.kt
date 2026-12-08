package com.moviepilot.pluginhost

import java.util.Locale
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 受限 CSS 的取值基准；CSS px 映射 dp/sp，字体最终仍由 Compose 系统字体缩放。 */
internal data class NativePluginStyleContext(
    val viewportWidthDp: Float = 360f,
    val rootFontSizeSp: Float = 16f,
    val inheritedFontSizeSp: Float = 14f,
)

/** 原生容器支持的 display；不实现浏览器行内格式化上下文。 */
internal enum class NativePluginDisplay { Block, Flex, InlineFlex, None }

/** Flex 主轴方向，反向只影响摆放，不改变数据/无障碍遍历顺序。 */
internal enum class NativePluginFlexDirection { Row, RowReverse, Column, ColumnReverse }

/** Flex 换行策略；Column 换列仅在父高度有界时生效。 */
internal enum class NativePluginFlexWrap { NoWrap, Wrap, WrapReverse }

/** 主轴剩余空间的分配方式。 */
internal enum class NativePluginJustify { Start, Center, End, SpaceBetween, SpaceAround, SpaceEvenly }

/** 交叉轴对齐方式；Baseline 仅对水平 Flex 行有意义。 */
internal enum class NativePluginAlign { Start, Center, End, Stretch, Baseline }

/** 简化盒模型的逻辑边距，均为有限非负 dp；不实现负边距/边距折叠/auto。 */
internal data class NativePluginEdges(
    val topDp: Float = 0f,
    val endDp: Float = 0f,
    val bottomDp: Float = 0f,
    val startDp: Float = 0f,
)

/** 不依赖 Android/Compose 的通用布局规格，不根据插件名、子项数量或子树组件猜方向。 */
internal data class NativePluginLayoutSpec(
    val display: NativePluginDisplay = NativePluginDisplay.Block,
    val direction: NativePluginFlexDirection = NativePluginFlexDirection.Row,
    val wrap: NativePluginFlexWrap = NativePluginFlexWrap.NoWrap,
    val justify: NativePluginJustify = NativePluginJustify.Start,
    val align: NativePluginAlign = NativePluginAlign.Stretch,
    val alignSelf: NativePluginAlign? = null,
    val rowGapDp: Float = 0f,
    val columnGapDp: Float = 0f,
    val padding: NativePluginEdges = NativePluginEdges(),
    val margin: NativePluginEdges = NativePluginEdges(),
    val widthDp: Float? = null,
    val minWidthDp: Float? = null,
    val maxWidthDp: Float? = null,
    val heightDp: Float? = null,
    val flexGrow: Float = 0f,
    val flexShrink: Float = 1f,
    val order: Int = 0,
) {
    /** display:none/d-none 的节点应在递归渲染入口提前退出。 */
    val hidden: Boolean get() = display == NativePluginDisplay.None
}

/** 通用文字对齐，不依赖 Compose 类型，以便 JVM 直接测试生产解析器。 */
internal enum class NativePluginTextAlign { Start, Center, End, Justify }

/** 完整可读的文字规格；color 为已校验的 CSS/主题色名，null 表示沿用宿主颜色。 */
internal data class NativePluginTextSpec(
    val fontSizeSp: Float = 14f,
    val weight: Int = 400,
    val lineHeightSp: Float? = null,
    val opacity: Float = 1f,
    val color: String? = null,
    val maxLines: Int? = null,
    val softWrap: Boolean = true,
    val overflowEllipsis: Boolean = false,
    val textAlign: NativePluginTextAlign = NativePluginTextAlign.Start,
    val hidden: Boolean = false,
)

private fun JsonObject.layoutString(key: String): String? =
    (this[key] as? JsonPrimitive)?.content?.takeUnless { it == "null" }

private fun cssKey(value: String): String = value.trim()
    .replace(Regex("([a-z])([A-Z])"), "$1-$2").lowercase(Locale.ROOT)

/** 读取 Vue 字符串/数组/布尔对象 class；限制深度和数量，不求值表达式。 */
internal fun nativePluginClassTokens(props: JsonObject): Set<String> {
    val result = linkedSetOf<String>()
    fun visit(value: JsonElement?, depth: Int) {
        if (depth > 4 || result.size >= 256) return
        when (value) {
            is JsonPrimitive -> if (value.isString) value.content.take(8192)
                .lowercase(Locale.ROOT).split(Regex("\\s+")).filter(String::isNotBlank)
                .take(256 - result.size).forEach(result::add)
            is JsonArray -> value.take(256).forEach { visit(it, depth + 1) }
            is JsonObject -> value.entries.take(256).forEach { (key, enabled) ->
                if ((enabled as? JsonPrimitive)?.content?.lowercase(Locale.ROOT) !in setOf(null, "false", "0", "null", "")) {
                    visit(JsonPrimitive(key), depth + 1)
                }
            }
            else -> Unit
        }
    }
    visit(props["class"], 0)
    return result
}

/** 读取内联 style 的字符串/对象/数组形式；同名属性后者优先，仅保存数据不执行 CSS。 */
internal fun nativePluginStyleDeclarations(props: JsonObject): Map<String, String> {
    val result = linkedMapOf<String, String>()
    fun put(key: String, value: String) {
        if (result.size >= 128 && cssKey(key) !in result) return
        val normalizedKey = cssKey(key)
        // LinkedHashMap 更新不改变插入位置；先移除保证 shorthand 与单边属性保持最后声明顺序。
        result.remove(normalizedKey)
        result[normalizedKey] = value.trim().removeSuffix("!important").trim().take(512)
    }
    fun visit(value: JsonElement?, depth: Int) {
        if (depth > 4) return
        when (value) {
            is JsonPrimitive -> if (value.isString) value.content.take(16384).split(';').take(128).forEach {
                val pair = it.split(':', limit = 2)
                if (pair.size == 2) put(pair[0], pair[1])
            }
            is JsonObject -> value.entries.take(128).forEach { (key, item) ->
                (item as? JsonPrimitive)?.takeUnless { it is JsonNull }?.let { put(key, it.content) }
            }
            is JsonArray -> value.take(128).forEach { visit(it, depth + 1) }
            else -> Unit
        }
    }
    visit(props["style"], 0)
    return result
}

private val cssLengthPattern = Regex("^([+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+))(px|dp|sp|rem|em|vw)?$")

/** 解析有限长度子集（数字、px/dp/sp/rem/em/vw、三原子项 clamp），不支持 calc/var/%/脚本。 */
internal fun resolveNativePluginCssLength(
    raw: String?,
    context: NativePluginStyleContext = NativePluginStyleContext(),
    emBasis: Float = context.inheritedFontSizeSp,
): Float? {
    val value = raw?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.length <= 160 } ?: return null
    fun atom(text: String): Float? {
        val match = cssLengthPattern.matchEntire(text.trim()) ?: return null
        val number = match.groupValues[1].toFloatOrNull()?.takeIf { it.isFinite() && it >= 0f } ?: return null
        val root = context.rootFontSizeSp.takeIf { it.isFinite() && it > 0f }?.coerceIn(8f, 48f) ?: 16f
        val parent = emBasis.takeIf { it.isFinite() && it > 0f }?.coerceIn(8f, 96f) ?: 14f
        val viewport = context.viewportWidthDp.takeIf { it.isFinite() && it >= 0f }?.coerceAtMost(7680f) ?: 360f
        val multiplier = when (match.groupValues[2]) {
            "rem" -> root
            "em" -> parent
            "vw" -> viewport / 100f
            else -> 1f
        }
        return (number * multiplier).takeIf { it.isFinite() }
    }
    if (!value.startsWith("clamp(")) return atom(value)
    if (!value.endsWith(')')) return null
    val parts = value.substring(6, value.length - 1).split(',')
    if (parts.size != 3) return null
    val min = atom(parts[0]) ?: return null
    val preferred = atom(parts[1]) ?: return null
    val max = atom(parts[2]) ?: return null
    // CSS clamp 的最小值优先，因此上下限颠倒时仍返回 min，而不是抛异常。
    return maxOf(min, minOf(preferred, max))
}

private fun boundedLength(raw: String?, context: NativePluginStyleContext, maximum: Float = 256f): Float? =
    resolveNativePluginCssLength(raw, context)?.coerceIn(0f, maximum)

private fun alignValue(raw: String?): NativePluginAlign? = when (raw?.trim()?.lowercase(Locale.ROOT)) {
    "start", "flex-start", "top", "left" -> NativePluginAlign.Start
    "center" -> NativePluginAlign.Center
    "end", "flex-end", "bottom", "right" -> NativePluginAlign.End
    "stretch" -> NativePluginAlign.Stretch
    "baseline" -> NativePluginAlign.Baseline
    else -> null
}

private fun justifyValue(raw: String?): NativePluginJustify? = when (raw?.trim()?.lowercase(Locale.ROOT)) {
    "start", "flex-start", "left" -> NativePluginJustify.Start
    "center" -> NativePluginJustify.Center
    "end", "flex-end", "right" -> NativePluginJustify.End
    "space-between" -> NativePluginJustify.SpaceBetween
    "space-around" -> NativePluginJustify.SpaceAround
    "space-evenly" -> NativePluginJustify.SpaceEvenly
    else -> null
}

private fun parseEdges(
    prefix: String,
    classes: Set<String>,
    style: Map<String, String>,
    context: NativePluginStyleContext,
): NativePluginEdges {
    var edges = NativePluginEdges()
    fun apply(side: String, value: Float) {
        edges = when (side) {
            "a" -> NativePluginEdges(value, value, value, value)
            "x" -> edges.copy(startDp = value, endDp = value)
            "y" -> edges.copy(topDp = value, bottomDp = value)
            "t", "top" -> edges.copy(topDp = value)
            "r", "e", "right", "inline-end" -> edges.copy(endDp = value)
            "b", "bottom" -> edges.copy(bottomDp = value)
            "l", "s", "left", "inline-start" -> edges.copy(startDp = value)
            else -> edges
        }
    }
    val pattern = Regex("^${prefix.first()}([axytrbles])-(\\d{1,2})$")
    classes.forEach { token ->
        val match = pattern.matchEntire(token) ?: return@forEach
        val step = match.groupValues[2].toIntOrNull()?.takeIf { it in 0..16 } ?: return@forEach
        apply(match.groupValues[1], step * 4f)
    }
    style.forEach { (key, raw) ->
        if (key == prefix) {
            val lengths = raw.split(Regex("\\s+")).takeIf { it.size in 1..4 }
                ?.map { boundedLength(it, context) }
            if (lengths != null && lengths.all { it != null }) {
                val top = lengths[0]!!
                val end = lengths.getOrNull(1) ?: top
                val bottom = lengths.getOrNull(2) ?: top
                val start = lengths.getOrNull(3) ?: end
                edges = NativePluginEdges(top, end, bottom, start)
            }
        } else if (key.startsWith("$prefix-")) {
            boundedLength(raw, context)?.let { apply(key.removePrefix("$prefix-"), it) }
        }
    }
    return edges
}

/** 解析 class/style 的有限 Flex、盒模型与项目属性；inline style 优先，不实现完整 CSS 层叠。 */
internal fun parseNativePluginLayout(
    props: JsonObject,
    context: NativePluginStyleContext = NativePluginStyleContext(),
): NativePluginLayoutSpec {
    val classes = nativePluginClassTokens(props)
    val style = nativePluginStyleDeclarations(props)
    var display = NativePluginDisplay.Block
    var direction = NativePluginFlexDirection.Row
    var wrap = NativePluginFlexWrap.NoWrap
    var justify = justifyValue(props.layoutString("justify")) ?: NativePluginJustify.Start
    var align = alignValue(props.layoutString("align")) ?: NativePluginAlign.Stretch
    var self: NativePluginAlign? = null
    var rowGap = 0f
    var columnGap = 0f
    var grow = 0f
    var shrink = 1f
    var order = 0
    classes.forEach { token ->
        when (token) {
            "d-flex" -> display = NativePluginDisplay.Flex
            "d-inline-flex" -> display = NativePluginDisplay.InlineFlex
            "d-none" -> display = NativePluginDisplay.None
            "d-block" -> display = NativePluginDisplay.Block
            "flex-row" -> direction = NativePluginFlexDirection.Row
            "flex-row-reverse" -> direction = NativePluginFlexDirection.RowReverse
            "flex-column" -> direction = NativePluginFlexDirection.Column
            "flex-column-reverse" -> direction = NativePluginFlexDirection.ColumnReverse
            "flex-wrap" -> wrap = NativePluginFlexWrap.Wrap
            "flex-nowrap" -> wrap = NativePluginFlexWrap.NoWrap
            "flex-wrap-reverse" -> wrap = NativePluginFlexWrap.WrapReverse
            "flex-grow-0" -> grow = 0f
            "flex-grow-1" -> grow = 1f
            "flex-shrink-0" -> shrink = 0f
            "flex-shrink-1" -> shrink = 1f
            "text-center" -> if (display == NativePluginDisplay.Block) align = NativePluginAlign.Center
            "text-right", "text-end" -> if (display == NativePluginDisplay.Block) align = NativePluginAlign.End
        }
        if (token.startsWith("justify-")) justifyValue(token.removePrefix("justify-"))?.let { justify = it }
        if (token.startsWith("align-self-")) alignValue(token.removePrefix("align-self-"))?.let { self = it }
        else if (token.startsWith("align-")) alignValue(token.removePrefix("align-"))?.let { align = it }
        Regex("^g([axy])-(\\d{1,2})$").matchEntire(token)?.let { match ->
            match.groupValues[2].toIntOrNull()?.takeIf { it in 0..16 }?.let { step ->
                if (match.groupValues[1] != "x") rowGap = step * 4f
                if (match.groupValues[1] != "y") columnGap = step * 4f
            }
        }
        token.removePrefix("order-").takeIf { token.startsWith("order-") }
            ?.toIntOrNull()?.let { order = it.coerceIn(-1000, 1000) }
    }
    when (style["display"]?.lowercase(Locale.ROOT)) {
        "flex" -> display = NativePluginDisplay.Flex
        "inline-flex" -> display = NativePluginDisplay.InlineFlex
        "none" -> display = NativePluginDisplay.None
        "block", "inline", "inline-block" -> display = NativePluginDisplay.Block
    }
    direction = when (style["flex-direction"]?.lowercase(Locale.ROOT)) {
        "row" -> NativePluginFlexDirection.Row
        "row-reverse" -> NativePluginFlexDirection.RowReverse
        "column" -> NativePluginFlexDirection.Column
        "column-reverse" -> NativePluginFlexDirection.ColumnReverse
        else -> direction
    }
    wrap = when (style["flex-wrap"]?.lowercase(Locale.ROOT)) {
        "nowrap" -> NativePluginFlexWrap.NoWrap
        "wrap" -> NativePluginFlexWrap.Wrap
        "wrap-reverse" -> NativePluginFlexWrap.WrapReverse
        else -> wrap
    }
    if (display == NativePluginDisplay.Block) {
        when (style["text-align"]?.lowercase(Locale.ROOT)) {
            "center" -> align = NativePluginAlign.Center
            "right", "end" -> align = NativePluginAlign.End
            "left", "start" -> align = NativePluginAlign.Start
        }
    }
    justifyValue(style["justify-content"])?.let { justify = it }
    alignValue(style["align-items"])?.let { align = it }
    alignValue(style["align-self"])?.let { self = it }
    style.forEach { (key, raw) ->
        when (key) {
            "gap" -> raw.split(Regex("\\s+")).takeIf { it.size in 1..2 }?.let { parts ->
                val row = boundedLength(parts[0], context)
                val col = boundedLength(parts.getOrElse(1) { parts[0] }, context)
                if (row != null && col != null) { rowGap = row; columnGap = col }
            }
            "row-gap" -> boundedLength(raw, context)?.let { rowGap = it }
            "column-gap" -> boundedLength(raw, context)?.let { columnGap = it }
        }
    }
    style["flex-grow"]?.toFloatOrNull()?.takeIf { it.isFinite() && it >= 0f }?.let { grow = it.coerceAtMost(100f) }
    style["flex-shrink"]?.toFloatOrNull()?.takeIf { it.isFinite() && it >= 0f }?.let { shrink = it.coerceAtMost(100f) }
    style["order"]?.toIntOrNull()?.let { order = it.coerceIn(-1000, 1000) }
    fun size(key: String): Float? = boundedLength(style[key] ?: props.layoutString(key), context, 4096f)
    return NativePluginLayoutSpec(
        display, direction, wrap, justify, align, self, rowGap, columnGap,
        parseEdges("padding", classes, style, context), parseEdges("margin", classes, style, context),
        size("width"), size("min-width"), size("max-width"), size("height"), grow, shrink, order,
    )
}

private val namedCssColors = mapOf(
    "black" to 0xff000000L, "white" to 0xffffffffL, "red" to 0xffff0000L,
    "green" to 0xff008000L, "blue" to 0xff0000ffL, "orange" to 0xffffa500L,
    "yellow" to 0xffffff00L, "purple" to 0xff800080L, "pink" to 0xffffc0cbL,
    "gray" to 0xff808080L, "grey" to 0xff808080L, "transparent" to 0L,
)

/** 解析 CSS #rgb/#rgba/#rrggbb/#rrggbbaa、rgb/rgba 和基本颜色；透明度位按 CSS 顺序。 */
internal fun nativePluginCssArgb(raw: String?): Long? {
    val text = raw?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.length <= 96 } ?: return null
    namedCssColors[text]?.let { return it }
    if (text.startsWith('#')) {
        val hex = text.drop(1)
        if (!hex.all { it in '0'..'9' || it in 'a'..'f' }) return null
        val expanded = when (hex.length) {
            3, 4 -> hex.map { "$it$it" }.joinToString("")
            6, 8 -> hex
            else -> return null
        }
        val rgb = expanded.take(6).toLongOrNull(16) ?: return null
        val alpha = if (expanded.length == 8) expanded.takeLast(2).toLong(16) else 255L
        return (alpha shl 24) or rgb
    }
    val match = Regex("^(rgb|rgba)\\(([^()]*)\\)$").matchEntire(text) ?: return null
    val parts = match.groupValues[2].split(',').map(String::trim)
    if (parts.size != if (match.groupValues[1] == "rgba") 4 else 3) return null
    fun channel(value: String): Long? {
        val n = value.removeSuffix("%").toDoubleOrNull()?.takeIf { it.isFinite() } ?: return null
        return (if (value.endsWith('%')) n.coerceIn(0.0, 100.0) * 2.55 else n.coerceIn(0.0, 255.0))
            .let { kotlin.math.round(it).toLong() }
    }
    val red = channel(parts[0]) ?: return null
    val green = channel(parts[1]) ?: return null
    val blue = channel(parts[2]) ?: return null
    val alpha = if (parts.size == 4) {
        val n = parts[3].removeSuffix("%").toDoubleOrNull()?.takeIf { it.isFinite() } ?: return null
        kotlin.math.round((if (parts[3].endsWith('%')) n / 100 else n).coerceIn(0.0, 1.0) * 255).toLong()
    } else 255L
    return (alpha shl 24) or (red shl 16) or (green shl 8) or blue
}

private fun validTextColor(value: String?): String? {
    val normalized = value?.trim()?.lowercase(Locale.ROOT) ?: return null
    return normalized.takeIf {
        it in setOf("primary", "secondary", "success", "error", "danger", "warning", "info", "currentcolor", "on-surface") ||
            nativePluginCssArgb(it) != null
    }
}

/** 解析所有文字标签共用的字号/字重/行高/颜色；可传 inherited 保留富文本父样式。 */
internal fun parseNativePluginTextSpec(
    props: JsonObject,
    component: String = "span",
    context: NativePluginStyleContext = NativePluginStyleContext(),
    inherited: NativePluginTextSpec? = null,
): NativePluginTextSpec {
    val classes = nativePluginClassTokens(props)
    val style = nativePluginStyleDeclarations(props)
    val parentSize = inherited?.fontSizeSp ?: context.inheritedFontSizeSp
    val effectiveContext = context.copy(inheritedFontSizeSp = parentSize)
    var size = parentSize.takeIf { it.isFinite() && it > 0f }?.coerceIn(8f, 96f) ?: 14f
    var weight = inherited?.weight ?: 400
    var lineHeight = inherited?.lineHeightSp
    var opacity = 1f
    var color = inherited?.color
    var align = inherited?.textAlign ?: NativePluginTextAlign.Start
    when (component.lowercase(Locale.ROOT).replace("-", "")) {
        "h1" -> { size = 32f; weight = 700 }
        "h2" -> { size = 28f; weight = 700 }
        "h3" -> { size = 24f; weight = 700 }
        "h4" -> { size = 20f; weight = 700 }
        "h5" -> { size = 18f; weight = 700 }
        "h6", "vcardtitle" -> { size = 16f; weight = 700 }
        "vcardsubtitle" -> { size = 12f; color = "secondary" }
    }
    classes.forEach { token ->
        when (token) {
            "text-h1" -> { size = 96f; weight = 300 }
            "text-h2" -> { size = 60f; weight = 300 }
            "text-h3" -> { size = 48f; weight = 400 }
            "text-h4" -> { size = 34f; weight = 400 }
            "text-h5" -> { size = 24f; weight = 400 }
            "text-h6" -> { size = 20f; weight = 500 }
            "text-subtitle-1" -> { size = 16f; weight = 400 }
            "text-subtitle-2" -> { size = 14f; weight = 500 }
            "text-body-1" -> { size = 16f; weight = 400 }
            "text-body-2" -> { size = 14f; weight = 400 }
            "text-caption", "text-overline" -> { size = 12f; weight = 400 }
            "font-weight-thin" -> weight = 100
            "font-weight-light" -> weight = 300
            "font-weight-regular" -> weight = 400
            "font-weight-medium" -> weight = 500
            "font-weight-bold" -> weight = 700
            "font-weight-black" -> weight = 900
            "text-high-emphasis" -> opacity = 1f
            "text-medium-emphasis" -> opacity = 0.6f
            "text-disabled", "text-low-emphasis" -> opacity = 0.38f
            "text-left", "text-start" -> align = NativePluginTextAlign.Start
            "text-center" -> align = NativePluginTextAlign.Center
            "text-right", "text-end" -> align = NativePluginTextAlign.End
            "text-justify" -> align = NativePluginTextAlign.Justify
        }
        if (token.startsWith("text-")) validTextColor(token.removePrefix("text-"))?.let { color = it }
        if (token.startsWith("opacity-")) token.removePrefix("opacity-").toFloatOrNull()
            ?.takeIf { it.isFinite() && it in 0f..100f }?.let { opacity = it / 100f }
    }
    validTextColor(props.layoutString("color"))?.let { color = it }
    resolveNativePluginCssLength(style["font-size"], effectiveContext, parentSize)
        ?.takeIf { it > 0f }?.let { size = it.coerceIn(8f, 96f) }
    style["font-weight"]?.lowercase(Locale.ROOT)?.let { value ->
        when (value) {
            "normal" -> 400
            "bold" -> 700
            "bolder" -> (weight + 300).coerceAtMost(900)
            "lighter" -> (weight - 300).coerceAtLeast(100)
            else -> value.toIntOrNull()?.coerceIn(1, 1000)
        }?.let { weight = it }
    }
    style["line-height"]?.let { value ->
        if (value.equals("normal", ignoreCase = true)) lineHeight = null
        else {
            val ratio = value.toFloatOrNull()?.takeIf { it.isFinite() && it > 0f }
            val height = if (ratio != null) size * ratio else resolveNativePluginCssLength(value, effectiveContext, size)
            height?.takeIf { it.isFinite() && it > 0f }?.let { lineHeight = it.coerceIn(size * 0.8f, size * 4f) }
        }
    }
    style["opacity"]?.toFloatOrNull()?.takeIf(Float::isFinite)?.let { opacity = it.coerceIn(0f, 1f) }
    validTextColor(style["color"])?.let { color = if (it == "currentcolor") inherited?.color else it }
    when (style["text-align"]?.lowercase(Locale.ROOT)) {
        "left", "start" -> align = NativePluginTextAlign.Start
        "center" -> align = NativePluginTextAlign.Center
        "right", "end" -> align = NativePluginTextAlign.End
        "justify" -> align = NativePluginTextAlign.Justify
    }
    val maxLinesRaw = style["-webkit-line-clamp"] ?: style["line-clamp"]
        ?: props.layoutString("maxLines") ?: props.layoutString("max-lines")
    var maxLines = maxLinesRaw?.toIntOrNull()?.takeIf { it > 0 }?.coerceAtMost(1000)
    val noWrap = "text-no-wrap" in classes || "text-truncate" in classes ||
        style["white-space"]?.lowercase(Locale.ROOT) in setOf("nowrap", "pre")
    if (noWrap) maxLines = 1
    return NativePluginTextSpec(
        fontSizeSp = size, weight = weight, lineHeightSp = lineHeight, opacity = opacity, color = color,
        maxLines = maxLines, softWrap = !noWrap,
        overflowEllipsis = maxLines != null || "text-truncate" in classes || style["text-overflow"] == "ellipsis",
        textAlign = align, hidden = parseNativePluginLayout(props, context).hidden,
    )
}

/** 响应式栅格的断点宽度（dp），使用 Vuetify 默认 600/960/1280/1920/2560。 */
internal data class NativePluginGridBreakpoints(
    val sm: Float = 600f,
    val md: Float = 960f,
    val lg: Float = 1280f,
    val xl: Float = 1920f,
    val xxl: Float = 2560f,
)

/** 新栅格的独立列宽策略，不改变旧解析器及其兼容测试。 */
internal sealed interface NativePluginResponsiveWidth {
    /** 内容固有宽度，不强行均分。 */
    data object Auto : NativePluginResponsiveWidth
    /** 只均分固定跨度/auto 占用后的剩余宽度。 */
    data object Flex : NativePluginResponsiveWidth
    /** 始终占父容器的 cols/12，不按同行其它列重新归一。 */
    data class Span(val cols: Int) : NativePluginResponsiveWidth
}

/** 带原节点、偏移及稳定排序键的响应式列规格。 */
internal data class NativePluginResponsiveColumn(
    val node: JsonObject,
    val sourceIndex: Int,
    val width: NativePluginResponsiveWidth,
    val offset: Int = 0,
    val order: Int = 0,
)

/** 纯跨度规划后的行，remainingSpans 明确保留空白；auto 的实际换行由测量器决定。 */
internal data class NativePluginResponsiveGridLine(
    val columns: List<NativePluginResponsiveColumn>,
    val remainingSpans: Int,
)

private fun activeGridSuffixes(widthDp: Float, breaks: NativePluginGridBreakpoints): List<String> {
    val width = widthDp.takeIf { it.isFinite() && it >= 0f } ?: 0f
    return listOf("" to 0f, "sm" to breaks.sm, "md" to breaks.md, "lg" to breaks.lg, "xl" to breaks.xl, "xxl" to breaks.xxl)
        .filter { it.second.isFinite() && it.second <= width }.map { it.first }
}

/** 按当前容器 dp 宽度向下继承已激活断点；无 cols 的 VCol 为 Flex，不强制图表/表格整行。 */
internal fun parseNativePluginResponsiveColumn(
    node: JsonObject,
    widthDp: Float,
    sourceIndex: Int = 0,
    breakpoints: NativePluginGridBreakpoints = NativePluginGridBreakpoints(),
): NativePluginResponsiveColumn {
    val props = node["props"] as? JsonObject ?: JsonObject(emptyMap())
    val isCol = node.layoutString("component")?.lowercase(Locale.ROOT)?.replace("-", "") == "vcol"
    var width: NativePluginResponsiveWidth = if (isCol) NativePluginResponsiveWidth.Flex else NativePluginResponsiveWidth.Span(12)
    var offset = 0
    var order = parseNativePluginLayout(props).order
    activeGridSuffixes(widthDp, breakpoints).forEach { suffix ->
        val key = suffix.ifEmpty { "cols" }
        props.layoutString(key)?.trim()?.lowercase(Locale.ROOT)?.let { value ->
            width = when (value) {
                "auto", "0" -> NativePluginResponsiveWidth.Auto
                "true", "" -> NativePluginResponsiveWidth.Flex
                "false" -> width
                else -> value.toIntOrNull()?.takeIf { it > 0 }
                    ?.let { NativePluginResponsiveWidth.Span(it.coerceAtMost(12)) } ?: width
            }
        }
        fun responsiveValue(base: String): String? = if (suffix.isEmpty()) props.layoutString(base)
            else props.layoutString("$base-$suffix") ?: props.layoutString(base + suffix.replaceFirstChar { it.uppercaseChar() })
        responsiveValue("offset")?.toIntOrNull()?.let { offset = it.coerceIn(0, 11) }
        responsiveValue("order")?.toIntOrNull()?.let { order = it.coerceIn(-1000, 1000) }
    }
    return NativePluginResponsiveColumn(node, sourceIndex, width, offset, order)
}

/** 生成响应式列列表并稳定排序；忽略隐藏和非渲染节点，不扫描子树内容猜列宽。 */
internal fun planNativePluginResponsiveColumns(
    nodes: List<JsonObject>,
    widthDp: Float,
    breakpoints: NativePluginGridBreakpoints = NativePluginGridBreakpoints(),
): List<NativePluginResponsiveColumn> = nodes.mapIndexedNotNull { index, node ->
    val props = node["props"] as? JsonObject ?: JsonObject(emptyMap())
    val component = node.layoutString("component")?.lowercase(Locale.ROOT)
    if (component in setOf(null, "", "script", "style", "link", "meta", "vdialogclosebtn") || parseNativePluginLayout(props).hidden) null
    else parseNativePluginResponsiveColumn(node, widthDp, index, breakpoints)
}.sortedWith(compareBy<NativePluginResponsiveColumn> { it.order }.thenBy { it.sourceIndex })

/** 对明确的 12 栅格跨度做不归一分行；Auto/Flex 的最终像素宽度和额外折行交给 Compose。 */
internal fun planNativePluginResponsiveGrid(
    nodes: List<JsonObject>,
    widthDp: Float,
    breakpoints: NativePluginGridBreakpoints = NativePluginGridBreakpoints(),
): List<NativePluginResponsiveGridLine> {
    val rows = mutableListOf<NativePluginResponsiveGridLine>()
    val current = mutableListOf<NativePluginResponsiveColumn>()
    var used = 0
    fun flush() {
        if (current.isNotEmpty()) rows += NativePluginResponsiveGridLine(current.toList(), (12 - used).coerceAtLeast(0))
        current.clear(); used = 0
    }
    planNativePluginResponsiveColumns(nodes, widthDp, breakpoints).forEach { col ->
        val required = col.offset + ((col.width as? NativePluginResponsiveWidth.Span)?.cols ?: 0)
        if (current.isNotEmpty() && used + required > 12) flush()
        current += col
        used += required
        if (used >= 12) flush()
    }
    flush()
    return rows
}

/** 已测量子项的轴向尺寸；baseline 只在水平行中表示 FirstBaseline 的交叉轴坐标。 */
internal data class NativePluginFlowItem(
    val index: Int,
    val mainSize: Int,
    val crossSize: Int,
    val baseline: Int? = null,
    val align: NativePluginAlign = NativePluginAlign.Start,
)

/** 已分组的不可拆分直接子项；baseline 是行内需要保留的最大上升部。 */
internal data class NativePluginFlowLine(
    val items: List<NativePluginFlowItem>,
    val mainSize: Int,
    val crossSize: Int,
    val baseline: Int?,
)

/** 给生产测量器与 JVM 共用的整组换行/基线计算，不会展开金额等嵌套逻辑组。 */
internal fun planNativePluginFlowLines(
    items: List<NativePluginFlowItem>,
    maxMainAxis: Int? = null,
    mainGap: Int = 0,
    wrap: Boolean = false,
): List<NativePluginFlowLine> {
    val result = mutableListOf<NativePluginFlowLine>()
    val current = mutableListOf<NativePluginFlowItem>()
    var used = 0L
    val gap = mainGap.coerceAtLeast(0)
    fun flush() {
        if (current.isEmpty()) return
        val aligned = current.filter { it.align == NativePluginAlign.Baseline }
        val ascent = aligned.maxOfOrNull { it.baseline ?: it.crossSize }
        val descent = aligned.maxOfOrNull { (it.crossSize - (it.baseline ?: it.crossSize)).coerceAtLeast(0) } ?: 0
        result += NativePluginFlowLine(
            current.toList(), used.coerceIn(0, 1_000_000).toInt(),
            maxOf(current.maxOf { it.crossSize }, (ascent ?: 0) + descent), ascent,
        )
        current.clear(); used = 0L
    }
    items.forEach { item ->
        val required = item.mainSize.coerceAtLeast(0).toLong() + if (current.isEmpty()) 0 else gap
        if (wrap && maxMainAxis != null && current.isNotEmpty() && used + required > maxMainAxis.coerceAtLeast(0)) flush()
        if (current.isNotEmpty()) used += gap
        used += item.mainSize.coerceAtLeast(0)
        current += item
    }
    flush()
    return result
}

/** 主轴分布结果；extraGapPx 加在已有 gap 上，不改变每个固定宽度子项。 */
internal data class NativePluginAxisSpacing(val startPx: Float = 0f, val extraGapPx: Float = 0f)

/** 仅分配非负剩余空间，溢出时从起点排版，不产生负间距或重新归一宽度。 */
internal fun nativePluginAxisSpacing(
    justify: NativePluginJustify,
    available: Int,
    occupied: Int,
    count: Int,
): NativePluginAxisSpacing {
    val free = (available.toLong() - occupied).coerceAtLeast(0).toFloat()
    return when (justify) {
        NativePluginJustify.Start -> NativePluginAxisSpacing()
        NativePluginJustify.Center -> NativePluginAxisSpacing(free / 2)
        NativePluginJustify.End -> NativePluginAxisSpacing(free)
        NativePluginJustify.SpaceBetween -> NativePluginAxisSpacing(extraGapPx = if (count > 1) free / (count - 1) else 0f)
        NativePluginJustify.SpaceAround -> if (count > 0) NativePluginAxisSpacing(free / count / 2, free / count) else NativePluginAxisSpacing()
        NativePluginJustify.SpaceEvenly -> if (count > 0) NativePluginAxisSpacing(free / (count + 1), free / (count + 1)) else NativePluginAxisSpacing()
    }
}
