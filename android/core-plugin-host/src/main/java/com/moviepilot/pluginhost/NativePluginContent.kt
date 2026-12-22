package com.moviepilot.pluginhost

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 原生富文本的一段内容；仅保留安全文本和受限样式，不包含可执行网页标记。 */
internal data class NativePluginTextRun(val text: String, val props: JsonObject, val component: String)

private val inlineTags = setOf("span", "p", "a", "h1", "h2", "h3", "h4", "h5", "h6", "b", "strong", "i", "em", "u", "small", "br", "code", "s")
private val hiddenTags = setOf("script", "style", "link", "meta", "iframe", "object", "embed")
private val htmlToken = Regex("<!--[\\s\\S]*?-->|<[^>]*>|[^<]+")
private val htmlAttribute = Regex("([a-zA-Z-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')")
private val entity = Regex("&(#x[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);")

/** 解码有限命名/数字实体，未知实体保留原文；不执行 URL、脚本或样式加载。 */
internal fun decodeNativePluginEntities(text: String): String = entity.replace(text) { match ->
    val value = match.groupValues[1]
    val code = when {
        value.startsWith("#x", true) -> value.drop(2).toIntOrNull(16)
        value.startsWith('#') -> value.drop(1).toIntOrNull()
        else -> null
    }
    when {
        code != null && Character.isValidCodePoint(code) && code !in 0xD800..0xDFFF && code != 0 -> String(Character.toChars(code))
        value == "amp" -> "&"
        value == "lt" -> "<"
        value == "gt" -> ">"
        value == "quot" -> "\""
        value == "apos" || value == "#39" -> "'"
        value == "nbsp" -> "\u00a0"
        value == "yen" -> "¥"
        value == "copy" -> "©"
        value == "mdash" -> "—"
        value == "ndash" -> "–"
        else -> match.value
    }
}

/** 合并父子文字属性，子级受限内联样式在后；任何事件和导航属性都不继承执行。 */
internal fun mergeNativePluginTextProps(parent: JsonObject, child: JsonObject): JsonObject {
    val result = parent.toMutableMap().apply { putAll(child) }
    for (key in listOf("class", "style")) {
        val first = (parent[key] as? JsonPrimitive)?.content.orEmpty()
        val second = (child[key] as? JsonPrimitive)?.content.orEmpty()
        if (first.isNotBlank() || second.isNotBlank()) result[key] = JsonPrimitive(listOf(first, second).filter(String::isNotBlank).joinToString(if (key == "style") ";" else " "))
    }
    return JsonObject(result)
}

/** 将受限 HTML 转为文本片段；丢弃执行型子树，显式标明超限/非文本图片，不把 HTML 交给 WebView。 */
internal fun parseNativePluginHtml(html: String, base: JsonObject = JsonObject(emptyMap())): List<NativePluginTextRun> {
    if (html.length > 131072) return listOf(NativePluginTextRun("HTML内容超过显示上限，请在网页版查看", base, "span"))
    val clean = html.replace(Regex("<(script|style|iframe|object)\\b[^>]*>[\\s\\S]*?</\\1\\s*>", RegexOption.IGNORE_CASE), "")
    val stack = mutableListOf("span" to base)
    val runs = mutableListOf<NativePluginTextRun>()
    for (token in htmlToken.findAll(clean)) {
        val raw = token.value
        if (raw.startsWith("<!--")) continue
        if (!raw.startsWith('<')) {
            runs += NativePluginTextRun(decodeNativePluginEntities(raw), stack.last().second, stack.last().first)
        } else {
            val closing = raw.startsWith("</")
            val tag = raw.removePrefix("<").removePrefix("/").trim().takeWhile { it.isLetterOrDigit() }.lowercase()
            if (closing) {
                val index = stack.indexOfLast { it.first == tag }
                if (index > 0) while (stack.size > index) stack.removeAt(stack.lastIndex)
                if (tag in setOf("p", "div", "li")) runs += NativePluginTextRun("\n", stack.last().second, "span")
            } else if (tag !in hiddenTags) {
                if (tag == "br") runs += NativePluginTextRun("\n", stack.last().second, "span")
                else if (tag == "img") runs += NativePluginTextRun("[HTML图片，请在网页版查看]", stack.last().second, "span")
                else if (!raw.endsWith("/>")) {
                    val values = htmlAttribute.findAll(raw).map { it.groupValues[1].lowercase() to (it.groupValues[2].ifEmpty { it.groupValues[3] }) }.toMap()
                    val extra = when (tag) { "b", "strong" -> "font-weight:700"; "i", "em" -> "font-style:italic"; "u" -> "text-decoration:underline"; "small" -> "font-size:.8em"; else -> "" }
                    val props = JsonObject(buildMap {
                        values["class"]?.let { put("class", JsonPrimitive(it)) }
                        val style = listOf(values["style"].orEmpty(), extra).filter(String::isNotBlank).joinToString(";")
                        if (style.isNotEmpty()) put("style", JsonPrimitive(style))
                    })
                    if (stack.size < NATIVE_PLUGIN_MAX_DEPTH) stack += tag to mergeNativePluginTextProps(stack.last().second, props)
                }
            }
        }
        if (runs.size >= 2048) return runs + NativePluginTextRun("\n内容过长，请在网页版查看剩余文字", base, "span")
    }
    return runs.filter { it.text.isNotEmpty() }
}

/** 当前树能否安全合成为一段带样式文本；图片/控件/命名插槽须保留原始节点。 */
internal fun isNativePluginInlineTree(node: JsonObject): Boolean {
    val tag = (node["component"] as? JsonPrimitive)?.content?.lowercase().orEmpty()
    if (tag !in inlineTags) return false
    if (node["slots"] is JsonObject) return false
    return node.vuetifyChildren().all { it !is JsonObject || isNativePluginInlineTree(it) }
}

/** 按网页顺序保留父文字与子文字，并携带每个 span 自己的样式。 */
internal fun nativePluginTextRuns(node: JsonObject, inherited: JsonObject = JsonObject(emptyMap())): List<NativePluginTextRun> {
    val tag = (node["component"] as? JsonPrimitive)?.content?.lowercase() ?: "span"
    val props = mergeNativePluginTextProps(inherited, node["props"] as? JsonObject ?: JsonObject(emptyMap()))
    val html = (node["html"] as? JsonPrimitive)?.content
    if (!html.isNullOrEmpty()) return parseNativePluginHtml(html, props)
    val result = mutableListOf<NativePluginTextRun>()
    val own = (node["text"] as? JsonPrimitive)?.content ?: (props["text"] as? JsonPrimitive)?.content
    if (tag == "br") result += NativePluginTextRun("\n", props, "span")
    if (own != null && own != "null") result += NativePluginTextRun(own, props, tag)
    for (child in node.vuetifyChildren()) {
        if (child is JsonObject) result += nativePluginTextRuns(child, props)
        else (child as? JsonPrimitive)?.content?.takeUnless { it == "null" }?.let { result += NativePluginTextRun(it, props, "span") }
    }
    // title 是 tooltip，只有完全没有实际可见文字的旧叶节点才保留兼容回退。
    if (result.isEmpty() && node.vuetifyChildren().isEmpty()) (props["title"] as? JsonPrimitive)?.content?.let { result += NativePluginTextRun(it, props, tag) }
    return result
}

/** 取得清洗后的纯文字，用于表格/无障碍/未知组件的完整降级显示。 */
internal fun nativePluginNodePlainText(node: JsonObject): String = nativePluginTextRuns(node).joinToString("") { it.text }
