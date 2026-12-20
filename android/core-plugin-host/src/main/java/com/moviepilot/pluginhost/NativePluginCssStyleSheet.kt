package com.moviepilot.pluginhost

import java.util.Locale
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 供安全 CSS 选择器匹配的祖先/兄弟节点快照。 */
internal data class CssAncestor(
    val tag: String,
    val classes: Set<String>,
    val attributes: Set<String> = emptySet(),
)

/** 供安全 CSS 选择器匹配的当前节点上下文。 */
internal data class CssNodeContext(
    val tag: String,
    val classes: Set<String>,
    val inlineStyle: String? = null,
    val attributes: Set<String> = emptySet(),
    val ancestors: List<CssAncestor> = emptyList(),
    val previousSibling: CssAncestor? = null,
) {
    fun asAncestor(): CssAncestor = CssAncestor(tag, classes, attributes)
}

/** 受限 CSS 语义颜色，由 Compose 层按当前深浅色主题色板解析。 */
internal sealed interface CssColorValue {
    data class Srgb(val r: Float, val g: Float, val b: Float, val a: Float = 1f) : CssColorValue
    data class ThemePrimary(val alpha: Float = 1f) : CssColorValue
    data class ThemeSuccess(val alpha: Float = 1f) : CssColorValue
    data class ThemeWarning(val alpha: Float = 1f) : CssColorValue
    data class ThemeError(val alpha: Float = 1f) : CssColorValue
    data class ThemeInfo(val alpha: Float = 1f) : CssColorValue
    data class ThemeSurface(val alpha: Float = 1f) : CssColorValue
    data class ThemeOnSurface(val alpha: Float = 1f) : CssColorValue
    data object Clear : CssColorValue
    data class Mix(val first: CssColorValue, val firstWeight: Float, val second: CssColorValue) : CssColorValue
}

/** 受限 CSS 四边尺寸（dp）。 */
internal data class CssEdges(
    val top: Float = 0f,
    val end: Float = 0f,
    val bottom: Float = 0f,
    val start: Float = 0f,
)

/** 受限 CSS 边框。 */
internal data class CssBorder(val widthDp: Float, val color: CssColorValue?)

/** 受限 CSS 间距。 */
internal data class CssGap(val rowDp: Float, val columnDp: Float)

/** 受限 CSS `::before` 装饰竖条。 */
internal data class CssPseudoBar(
    val widthDp: Float,
    val heightDp: Float,
    val cornerRadiusDp: Float,
    val background: CssColorValue?,
)

/** 节点在给定容器宽度下的计算样式。 */
internal data class CssComputedStyle(
    private val declarations: Map<String, String> = emptyMap(),
    val beforePseudo: CssPseudoBar? = null,
) {
    val isEmpty: Boolean get() = declarations.isEmpty() && beforePseudo == null
    val display: String? get() = declarations["display"]?.lowercase(Locale.ROOT)
    val position: String? get() = declarations["position"]?.lowercase(Locale.ROOT)
    val flexDirection: String? get() = declarations["flex-direction"]?.lowercase(Locale.ROOT)
    val flexWrap: String? get() = declarations["flex-wrap"]?.lowercase(Locale.ROOT)
    val opacity: Float? get() = declarations["opacity"]?.toFloatOrNull()?.takeIf(Float::isFinite)?.coerceIn(0f, 1f)
    val borderBottom: CssBorder? get() = declarations["border-bottom"]?.let(::parseBorder)
    val justifyContent: String? get() = declarations["justify-content"]?.lowercase(Locale.ROOT)
    val textAlign: String? get() = declarations["text-align"]?.lowercase(Locale.ROOT)
    val isNoWrap: Boolean get() = declarations["white-space"]?.lowercase(Locale.ROOT) == "nowrap"
    val lineClamp: Int?
        get() = (declarations["-webkit-line-clamp"] ?: declarations["line-clamp"])
            ?.trim()?.toIntOrNull()?.takeIf { it > 0 }
    val gridColumnCount: Int?
        get() {
            val raw = declarations["grid-template-columns"]?.lowercase(Locale.ROOT) ?: return null
            val match = Regex("""repeat\(\s*(\d+)\s*,""").find(raw) ?: return null
            return match.groupValues[1].toIntOrNull()?.takeIf { it in 1..12 }
        }
    val gap: CssGap?
        get() {
            val raw = declarations["gap"] ?: return null
            val values = raw.split(Regex("\\s+")).mapNotNull(::parseLength)
            return when {
                values.size == 1 -> CssGap(values[0], values[0])
                values.size >= 2 -> CssGap(values[0], values[1])
                else -> null
            }
        }
    val fontSizeSp: Float? get() = parseLength(declarations["font-size"])
    val fontWeight: Int?
        get() = when (val raw = declarations["font-weight"]?.lowercase(Locale.ROOT)) {
            "bold" -> 700
            "normal" -> 400
            else -> raw?.toIntOrNull()
        }
    val lineHeightSp: Float?
        get() {
            val raw = declarations["line-height"] ?: return null
            parseLength(raw, requireUnit = true)?.let { return it }
            val ratio = raw.toFloatOrNull() ?: return null
            return if (ratio > 0f && ratio < 5f) (fontSizeSp ?: 14f) * ratio else null
        }
    val letterSpacingSp: Float? get() = parseSignedLength(declarations["letter-spacing"])
    val minWidthDp: Float? get() = parseLength(declarations["min-width"])
    val minHeightDp: Float? get() = parseLength(declarations["min-height"])
    val cornerRadiusDp: Float? get() = parseLength(declarations["border-radius"])
    val topDp: Float? get() = parseLength(declarations["top"])
    val startDp: Float? get() = parseLength(declarations["left"])
    val aspectRatio: Float?
        get() {
            val raw = declarations["aspect-ratio"] ?: return null
            val parts = raw.split("/").mapNotNull { it.trim().toFloatOrNull() }
            if (parts.size == 2 && parts[0] > 0f && parts[1] > 0f) return parts[0] / parts[1]
            return raw.toFloatOrNull()?.takeIf { it.isFinite() && it > 0f }
        }
    val color: CssColorValue? get() = parseColor(declarations["color"])
    val backgroundColor: CssColorValue? get() = parseColor(declarations["background-color"] ?: declarations["background"])
    val border: CssBorder?
        get() {
            val raw = declarations["border"] ?: return null
            val parsed = parseBorder(raw)
            val overrideColor = parseColor(declarations["border-color"])
            return if (overrideColor != null) CssBorder(parsed?.widthDp ?: 1f, overrideColor) else parsed
        }
    val borderTop: CssBorder? get() = declarations["border-top"]?.let(::parseBorder)
    val padding: CssEdges
        get() {
            var e = parseEdges(declarations["padding"])
            parseLength(declarations["padding-top"])?.let { e = e.copy(top = it) }
            parseLength(declarations["padding-right"] ?: declarations["padding-inline-end"])?.let { e = e.copy(end = it) }
            parseLength(declarations["padding-bottom"])?.let { e = e.copy(bottom = it) }
            parseLength(declarations["padding-left"] ?: declarations["padding-inline-start"])?.let { e = e.copy(start = it) }
            return e
        }
    val margin: CssEdges
        get() {
            var e = parseEdges(declarations["margin"])
            parseLength(declarations["margin-top"])?.let { e = e.copy(top = it) }
            parseLength(declarations["margin-right"] ?: declarations["margin-inline-end"])?.let { e = e.copy(end = it) }
            parseLength(declarations["margin-bottom"])?.let { e = e.copy(bottom = it) }
            parseLength(declarations["margin-left"] ?: declarations["margin-inline-start"])?.let { e = e.copy(start = it) }
            return e
        }

    companion object {
        val EMPTY = CssComputedStyle()

        fun parseEdges(raw: String?): CssEdges {
            if (raw.isNullOrBlank()) return CssEdges()
            val t = raw.split(Regex("\\s+")).mapNotNull(::parseLength)
            return when {
                t.size == 1 -> CssEdges(t[0], t[0], t[0], t[0])
                t.size == 2 -> CssEdges(t[0], t[1], t[0], t[1])
                t.size == 3 -> CssEdges(t[0], t[1], t[2], t[1])
                t.size >= 4 -> CssEdges(t[0], t[1], t[2], t[3])
                else -> CssEdges()
            }
        }

        fun parseBorder(raw: String): CssBorder? {
            val trimmed = raw.trim()
            if (trimmed.equals("none", ignoreCase = true) || trimmed == "0") return null
            var width = 1f
            var color: CssColorValue? = null
            for (part in splitTopLevelWhitespace(trimmed)) {
                val lower = part.lowercase(Locale.ROOT)
                if (lower in setOf("solid", "dashed", "dotted", "double")) continue
                val px = parseLength(part)
                if (px != null) width = px
                else parseColor(part)?.let { color = it }
            }
            return if (width > 0f) CssBorder(width, color) else null
        }

        fun parseLength(raw: String?, requireUnit: Boolean = false): Float? =
            parseSignedLength(raw, requireUnit)?.takeIf { it >= 0f }

        fun parseSignedLength(raw: String?, requireUnit: Boolean = false): Float? {
            val s = raw?.trim()?.lowercase(Locale.ROOT) ?: return null
            if (s.isEmpty() || s == "auto" || s == "none" || "%" in s || "calc" in s) return null
            if (s.endsWith("px")) return s.removeSuffix("px").toFloatOrNull()?.takeIf(Float::isFinite)
            if (s.endsWith("rem")) return s.removeSuffix("rem").toFloatOrNull()?.takeIf(Float::isFinite)?.times(16f)
            if (s.endsWith("em")) return s.removeSuffix("em").toFloatOrNull()?.takeIf(Float::isFinite)?.times(14f)
            return if (!requireUnit) s.toFloatOrNull()?.takeIf(Float::isFinite) else null
        }

        fun parseColor(raw: String?): CssColorValue? {
            val s = raw?.trim() ?: return null
            val lower = s.lowercase(Locale.ROOT)
            if (lower.isEmpty() || lower == "none" || lower == "inherit") return null
            if (lower == "transparent") return CssColorValue.Clear

            if (lower.startsWith("#")) {
                val hex = lower.removePrefix("#")
                return when (hex.length) {
                    3 -> runCatching {
                        val r = "${hex[0]}${hex[0]}".toInt(16)
                        val g = "${hex[1]}${hex[1]}".toInt(16)
                        val b = "${hex[2]}${hex[2]}".toInt(16)
                        CssColorValue.Srgb(r / 255f, g / 255f, b / 255f, 1f)
                    }.getOrNull()
                    6 -> hex.toLongOrNull(16)?.let { v ->
                        CssColorValue.Srgb(
                            ((v shr 16) and 0xFF) / 255f,
                            ((v shr 8) and 0xFF) / 255f,
                            (v and 0xFF) / 255f,
                            1f,
                        )
                    }
                    8 -> hex.toLongOrNull(16)?.let { v ->
                        CssColorValue.Srgb(
                            ((v shr 24) and 0xFF) / 255f,
                            ((v shr 16) and 0xFF) / 255f,
                            ((v shr 8) and 0xFF) / 255f,
                            (v and 0xFF) / 255f,
                        )
                    }
                    else -> null
                }
            }

            if (lower.startsWith("color-mix(") && lower.endsWith(")")) {
                val inner = s.substring(10, s.length - 1)
                val parts = splitTopLevelComma(inner)
                if (parts.size != 3) return null
                val firstSpec = splitTopLevelWhitespace(parts[1].trim())
                val firstColor = firstSpec.firstOrNull()?.let(::parseColor) ?: return null
                val secondColor = parseColor(parts[2]) ?: return null
                val weight = firstSpec.getOrNull(1)?.removeSuffix("%")?.toFloatOrNull()
                    ?.div(100f)?.coerceIn(0f, 1f) ?: 0.5f
                return CssColorValue.Mix(firstColor, weight, secondColor)
            }

            if (lower.startsWith("rgba(") && lower.endsWith(")")) {
                val parts = splitTopLevelComma(s.substring(5, s.length - 1)).map(String::trim)
                if (parts.size == 2) {
                    val alphaStr = parts[1].lowercase(Locale.ROOT)
                    val alpha = alphaStr.toFloatOrNull()?.coerceIn(0f, 1f)
                        ?: when {
                            "--v-medium-emphasis-opacity" in alphaStr -> 0.68f
                            "--v-high-emphasis-opacity" in alphaStr -> 0.90f
                            "--v-disabled-opacity" in alphaStr -> 0.42f
                            else -> return null
                        }
                    return parseThemeVar(parts[0], alpha)
                }
                if (parts.size == 4) {
                    val r = parts[0].toFloatOrNull() ?: return null
                    val g = parts[1].toFloatOrNull() ?: return null
                    val b = parts[2].toFloatOrNull() ?: return null
                    val a = parts[3].toFloatOrNull() ?: return null
                    return CssColorValue.Srgb((r / 255f).coerceIn(0f, 1f), (g / 255f).coerceIn(0f, 1f), (b / 255f).coerceIn(0f, 1f), a.coerceIn(0f, 1f))
                }
                return null
            }

            if (lower.startsWith("rgb(") && lower.endsWith(")")) {
                val inner = s.substring(4, s.length - 1).trim()
                parseThemeVar(inner, 1f)?.let { return it }
                val parts = splitTopLevelComma(inner).map(String::trim)
                if (parts.size == 3) {
                    val r = parts[0].toFloatOrNull() ?: return null
                    val g = parts[1].toFloatOrNull() ?: return null
                    val b = parts[2].toFloatOrNull() ?: return null
                    return CssColorValue.Srgb((r / 255f).coerceIn(0f, 1f), (g / 255f).coerceIn(0f, 1f), (b / 255f).coerceIn(0f, 1f), 1f)
                }
                return null
            }
            return null
        }

        private fun parseThemeVar(raw: String, alpha: Float): CssColorValue? {
            val lower = raw.trim().lowercase(Locale.ROOT)
            return when {
                "--v-theme-primary" in lower -> CssColorValue.ThemePrimary(alpha)
                "--v-theme-success" in lower -> CssColorValue.ThemeSuccess(alpha)
                "--v-theme-warning" in lower -> CssColorValue.ThemeWarning(alpha)
                "--v-theme-error" in lower -> CssColorValue.ThemeError(alpha)
                "--v-theme-info" in lower -> CssColorValue.ThemeInfo(alpha)
                "--v-theme-on-surface" in lower -> CssColorValue.ThemeOnSurface(alpha)
                "--v-theme-surface" in lower -> CssColorValue.ThemeSurface(alpha)
                "--app-card-accent-rgb" in lower -> CssColorValue.ThemePrimary(alpha)
                else -> null
            }
        }

        private fun splitTopLevelComma(input: String): List<String> {
            val out = mutableListOf<String>()
            var depth = 0
            val cur = StringBuilder()
            for (ch in input) {
                if (ch == '(') depth++
                else if (ch == ')') depth = (depth - 1).coerceAtLeast(0)
                if (ch == ',' && depth == 0) {
                    out.add(cur.toString())
                    cur.clear()
                } else cur.append(ch)
            }
            if (cur.isNotEmpty()) out.add(cur.toString())
            return out
        }

        private fun splitTopLevelWhitespace(input: String): List<String> {
            val out = mutableListOf<String>()
            var depth = 0
            val cur = StringBuilder()
            for (ch in input) {
                if (ch == '(') depth++
                else if (ch == ')') depth = (depth - 1).coerceAtLeast(0)
                if (ch.isWhitespace() && depth == 0) {
                    if (cur.isNotEmpty()) {
                        out.add(cur.toString())
                        cur.clear()
                    }
                } else cur.append(ch)
            }
            if (cur.isNotEmpty()) out.add(cur.toString())
            return out
        }
    }
}

/** 安全的有界 `<style>` 样式表解析器：支持选择器级联、伪元素 `::before` 与 `@container`/`@media` 宽度断点。 */
internal class NativePluginCssStyleSheet private constructor(
    private val rules: List<Rule>,
) {
    val isEmpty: Boolean get() = rules.isEmpty()

    private enum class Combinator { Descendant, Child, AdjacentSibling }

    private data class CompoundSelector(
        val tag: String?,
        val classes: List<String>,
        val requiredAttrs: List<String>,
        val pseudoBefore: Boolean,
    ) {
        val specificity: Int get() = (classes.size + requiredAttrs.size + if (pseudoBefore) 1 else 0) * 10 + if (tag != null) 1 else 0
        fun matches(tag: String, classes: Set<String>, attrs: Set<String>): Boolean {
            if (this.tag != null && this.tag != "*" && this.tag != tag) return false
            if (!classes.containsAll(this.classes)) return false
            if (!attrs.containsAll(requiredAttrs)) return false
            return true
        }
    }

    private data class ParsedSelector(
        val segments: List<CompoundSelector>,
        val combinators: List<Combinator>,
        val isBeforePseudo: Boolean,
        val specificity: Int,
    ) {
        fun matches(node: CssNodeContext): Boolean {
            val last = segments.lastOrNull() ?: return false
            if (!last.matches(node.tag, node.classes, node.attributes)) return false
            var segIdx = segments.size - 2
            var ancIdx = node.ancestors.size - 1
            var prev = node.previousSibling
            while (segIdx >= 0) {
                val expected = segments[segIdx]
                when (combinators[segIdx]) {
                    Combinator.AdjacentSibling -> {
                        val sib = prev ?: return false
                        if (!expected.matches(sib.tag, sib.classes, sib.attributes)) return false
                        prev = null
                        segIdx--
                    }
                    Combinator.Child -> {
                        if (ancIdx < 0) return false
                        val anc = node.ancestors[ancIdx]
                        if (!expected.matches(anc.tag, anc.classes, anc.attributes)) return false
                        ancIdx--
                        prev = null
                        segIdx--
                    }
                    Combinator.Descendant -> {
                        var hit = false
                        while (ancIdx >= 0) {
                            val anc = node.ancestors[ancIdx--]
                            if (expected.matches(anc.tag, anc.classes, anc.attributes)) {
                                hit = true
                                break
                            }
                        }
                        if (!hit) return false
                        prev = null
                        segIdx--
                    }
                }
            }
            return true
        }
    }

    private data class WidthCondition(val minWidth: Float?, val maxWidth: Float?) {
        fun satisfied(width: Float): Boolean =
            (minWidth == null || width >= minWidth) && (maxWidth == null || width <= maxWidth)
    }

    private data class Declaration(val property: String, val value: String, val important: Boolean)

    private data class Rule(
        val selector: ParsedSelector,
        val declarations: List<Declaration>,
        val condition: WidthCondition?,
        val order: Int,
    )

    /** 计算指定节点在给定容器宽度下的合并样式。 */
    fun resolve(node: CssNodeContext, containerWidthDp: Float): CssComputedStyle {
        val matched = mutableListOf<Triple<Int, Int, Declaration>>()
        val beforeMatched = mutableListOf<Triple<Int, Int, Declaration>>()
        for (rule in rules) {
            if (rule.condition != null && !rule.condition.satisfied(containerWidthDp)) continue
            if (!rule.selector.matches(node)) continue
            for (d in rule.declarations) {
                val triple = Triple(rule.selector.specificity, rule.order, d)
                if (rule.selector.isBeforePseudo) beforeMatched.add(triple) else matched.add(triple)
            }
        }
        val map = linkedMapOf<String, String>()
        val importantKeys = hashSetOf<String>()
        matched.sortedWith(compareBy({ it.third.important }, { it.first }, { it.second })).forEach { (_, _, d) ->
            map[d.property] = d.value
            if (d.important) importantKeys.add(d.property)
        }
        node.inlineStyle?.takeIf(String::isNotBlank)?.let { inline ->
            parseDeclarations(inline).forEach { d ->
                if (d.important || d.property !in importantKeys) map[d.property] = d.value
            }
        }
        var pseudoBar: CssPseudoBar? = null
        if (beforeMatched.isNotEmpty()) {
            val bv = linkedMapOf<String, String>()
            beforeMatched.sortedWith(compareBy({ it.first }, { it.second })).forEach { (_, _, d) -> bv[d.property] = d.value }
            val w = CssComputedStyle.parseLength(bv["width"])
            val h = CssComputedStyle.parseLength(bv["height"])
            if (w != null && h != null && w > 0f && h > 0f) {
                pseudoBar = CssPseudoBar(
                    widthDp = w,
                    heightDp = h,
                    cornerRadiusDp = CssComputedStyle.parseLength(bv["border-radius"]) ?: 0f,
                    background = CssComputedStyle.parseColor(bv["background-color"] ?: bv["background"]),
                )
            }
        }
        return CssComputedStyle(map, pseudoBar)
    }

    companion object {
        val EMPTY = NativePluginCssStyleSheet(emptyList())
        private const val MAX_CSS_LENGTH = 65_536
        private const val MAX_RULES = 512
        private const val MAX_DECLS_PER_RULE = 64

        /** 从节点树递归收集并解析所有内嵌 `<style>` 块。 */
        fun fromNodes(nodes: JsonArray): NativePluginCssStyleSheet {
            val blocks = mutableListOf<String>()
            fun walk(el: JsonElement) {
                when (el) {
                    is JsonArray -> el.forEach(::walk)
                    is JsonObject -> {
                        val comp = (el["component"] as? JsonPrimitive)?.content?.lowercase(Locale.ROOT).orEmpty()
                        if (comp == "style") {
                            val text = (el["text"] as? JsonPrimitive)?.content
                                ?: (el["html"] as? JsonPrimitive)?.content
                                ?: ""
                            if (text.isNotBlank()) blocks.add(text)
                        } else if (comp != "script") {
                            el.vuetifyChildren().forEach(::walk)
                        }
                    }
                    else -> Unit
                }
            }
            nodes.forEach(::walk)
            return if (blocks.isEmpty()) EMPTY else parse(blocks)
        }

        /** 解析 CSS 文本块列表。 */
        fun parse(blocks: List<String>): NativePluginCssStyleSheet {
            val rules = mutableListOf<Rule>()
            var order = 0
            for (block in blocks) {
                if (block.isBlank()) continue
                val cleaned = stripComments(block.take(MAX_CSS_LENGTH))
                order = parseBlockList(cleaned, null, rules, order)
                if (rules.size >= MAX_RULES) break
            }
            return NativePluginCssStyleSheet(rules)
        }

        private fun parseBlockList(css: String, condition: WidthCondition?, rules: MutableList<Rule>, startOrder: Int): Int {
            var order = startOrder
            var idx = 0
            while (idx < css.length && rules.size < MAX_RULES) {
                while (idx < css.length && css[idx].isWhitespace()) idx++
                if (idx >= css.length) break
                if (css[idx] == '@') {
                    val semi = css.indexOf(';', idx)
                    val brace = css.indexOf('{', idx)
                    if (semi in 0 until (if (brace >= 0) brace else Int.MAX_VALUE)) {
                        idx = semi + 1
                        continue
                    }
                }
                val open = css.indexOf('{', idx)
                if (open < 0) break
                val prelude = css.substring(idx, open).trim()
                val close = findMatchingBrace(css, open)
                if (close < 0) break
                val body = css.substring(open + 1, close)
                idx = close + 1
                if (prelude.isEmpty()) continue
                val lower = prelude.lowercase(Locale.ROOT)
                when {
                    lower.startsWith("@container") || lower.startsWith("@media") ->
                        order = parseBlockList(body, parseWidthCondition(lower), rules, order)
                    lower.startsWith("@") -> Unit
                    else -> {
                        val decls = parseDeclarations(body)
                        if (decls.isNotEmpty()) {
                            for (rawSel in prelude.split(",")) {
                                val parsed = parseSelector(rawSel) ?: continue
                                rules.add(Rule(parsed, decls, condition, order++))
                                if (rules.size >= MAX_RULES) break
                            }
                        }
                    }
                }
            }
            return order
        }

        private fun findMatchingBrace(text: String, openIndex: Int): Int {
            var depth = 0
            for (i in openIndex until text.length) {
                if (text[i] == '{') depth++
                else if (text[i] == '}') {
                    depth--
                    if (depth == 0) return i
                }
            }
            return -1
        }

        private fun parseWidthCondition(prelude: String): WidthCondition? {
            val minW = Regex("""min-width\s*:\s*([0-9.]+)px""").find(prelude)?.groupValues?.get(1)?.toFloatOrNull()
            val maxW = Regex("""max-width\s*:\s*([0-9.]+)px""").find(prelude)?.groupValues?.get(1)?.toFloatOrNull()
            val coarse = "pointer: coarse" in prelude || "pointer:coarse" in prelude
            return if (minW == null && maxW == null && !coarse) null else WidthCondition(minW, maxW)
        }

        private fun parseDeclarations(raw: String): List<Declaration> {
            val out = mutableListOf<Declaration>()
            for (piece in raw.split(";")) {
                if (out.size >= MAX_DECLS_PER_RULE) break
                val colon = piece.indexOf(':')
                if (colon <= 0) continue
                val prop = piece.substring(0, colon).trim().lowercase(Locale.ROOT)
                var value = piece.substring(colon + 1).trim()
                if (prop.isEmpty() || value.isEmpty()) continue
                val lower = value.lowercase(Locale.ROOT)
                if ("url(" in lower || "expression(" in lower || "javascript:" in lower) continue
                val important = lower.endsWith("!important")
                if (important) value = value.dropLast(10).trim()
                out.add(Declaration(prop, value, important))
            }
            return out
        }

        private fun parseSelector(raw: String): ParsedSelector? {
            val trimmed = raw.trim().lowercase(Locale.ROOT)
            if (trimmed.isEmpty() || "::-webkit" in trimmed) return null
            val tokens = mutableListOf<String>()
            val cur = StringBuilder()
            var inBracket = false
            for (ch in trimmed) {
                if (ch == '[') inBracket = true
                else if (ch == ']') inBracket = false
                if (!inBracket && (ch == '>' || ch == '+')) {
                    cur.toString().trim().takeIf(String::isNotEmpty)?.let(tokens::add)
                    tokens.add(ch.toString())
                    cur.clear()
                } else if (!inBracket && ch.isWhitespace()) {
                    cur.toString().trim().takeIf(String::isNotEmpty)?.let(tokens::add)
                    cur.clear()
                } else cur.append(ch)
            }
            cur.toString().trim().takeIf(String::isNotEmpty)?.let(tokens::add)
            if (tokens.isEmpty()) return null
            val segs = mutableListOf<CompoundSelector>()
            val combs = mutableListOf<Combinator>()
            var pending: Combinator? = null
            for (tok in tokens) {
                when (tok) {
                    ">" -> pending = Combinator.Child
                    "+" -> pending = Combinator.AdjacentSibling
                    else -> {
                        val comp = parseCompound(tok) ?: return null
                        if (segs.isNotEmpty()) combs.add(pending ?: Combinator.Descendant)
                        segs.add(comp)
                        pending = null
                    }
                }
            }
            val last = segs.lastOrNull() ?: return null
            return ParsedSelector(segs, combs, last.pseudoBefore, segs.sumOf { it.specificity })
        }

        private fun parseCompound(raw: String): CompoundSelector? {
            var work = raw
            val isBefore = when {
                work.endsWith("::before") -> { work = work.dropLast(8); true }
                work.endsWith(":before") -> { work = work.dropLast(7); true }
                else -> false
            }
            if ("::" in work || ":" in work) return null
            val attrs = mutableListOf<String>()
            while (true) {
                val o = work.indexOf('[')
                val c = work.indexOf(']', o + 1)
                if (o < 0 || c < 0) break
                work.substring(o + 1, c).trim().takeIf(String::isNotEmpty)?.let(attrs::add)
                work = work.removeRange(o, c + 1)
            }
            val parts = work.split('.')
            val tag = parts.firstOrNull()?.takeIf(String::isNotEmpty)
            val classes = parts.drop(1).filter(String::isNotEmpty)
            if (tag == null && classes.isEmpty() && attrs.isEmpty() && !isBefore) return null
            return CompoundSelector(tag, classes, attrs, isBefore)
        }

        private fun stripComments(input: String): String {
            val out = StringBuilder(input.length)
            var i = 0
            while (i < input.length) {
                if (i + 1 < input.length && input[i] == '/' && input[i + 1] == '*') {
                    val end = input.indexOf("*/", i + 2)
                    if (end < 0) break
                    i = end + 2
                } else {
                    out.append(input[i++])
                }
            }
            return out.toString()
        }
    }
}
