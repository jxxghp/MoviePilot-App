package com.moviepilot.pluginhost

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.util.Locale
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 只归一化数据页已支持的图片、轮播和 HTML 文本别名，不执行 HTML 或脚本。 */
internal fun normalizeVuetifyDataComponent(component: String): String = when (component.lowercase(Locale.ROOT)) {
    "img", "vimg", "v-img" -> "VImg"
    "vcarousel", "v-carousel" -> "VCarousel"
    "vcarouselitem", "v-carousel-item" -> "VCarouselItem"
    "vtable", "v-table" -> "VTable"
    "span", "p", "a", "h1", "h2", "h3", "h4", "h5", "h6" -> component.lowercase(Locale.ROOT)
    else -> component
}

/** 统一过滤 JSON null，避免将其当成图片地址或可见文案。 */
private fun JsonObject.nodeString(key: String): String? =
    (this[key] as? JsonPrimitive)?.content?.takeUnless { it == "null" }

/** 读取标准 content 或兼容 children，不改变原有的 content 优先级。 */
internal fun JsonObject.vuetifyChildren(): JsonArray {
    val content = this["content"] as? JsonArray ?: this["children"] as? JsonArray ?: JsonArray(emptyList())
    val slots = this["slots"] as? JsonObject ?: return content
    val slotChildren = slots.values.flatMap { slot ->
        when (slot) {
            is JsonArray -> slot.toList()
            is JsonObject -> listOf(slot)
            else -> emptyList()
        }
    }
    return if (slotChildren.isEmpty()) content else JsonArray(slotChildren + content)
}

private val ignoredDataComponents = setOf("style", "script", "link", "meta", "vdialogclosebtn")
private val visualDataComponents = setOf(
    "vimg", "vavatar", "v-avatar", "vicon", "v-icon", "vcarousel", "vcarouselitem", "vtable",
    "vapexchart", "vchart", "vprogresslinear", "vbtn", "v-btn", "valert",
)

/** 判断文本包装内部是否含图片等非文本内容，避免 collectAllText 吞掉整个可视子树。 */
internal fun containsVuetifyVisualContent(nodes: JsonArray): Boolean = nodes.any { element ->
    val obj = element as? JsonObject
    if (obj == null) {
        false
    } else {
        val component = normalizeVuetifyDataComponent(obj.nodeString("component").orEmpty()).lowercase(Locale.ROOT)
        component !in ignoredDataComponents &&
            (component in visualDataComponents || containsVuetifyVisualContent(obj.vuetifyChildren()))
    }
}

/** 文本包装的渲染计划；结构化分支仅输出自身文字，不重复聚合子节点文字。 */
internal data class NativePluginTextNodePlan(val text: String?, val children: JsonArray)

/** 纯文字沿用原来的单段样式；富内容保留原始节点与顺序，交给同一个原生渲染器。 */
internal fun planVuetifyTextNode(node: JsonObject): NativePluginTextNodePlan {
    val props = node["props"] as? JsonObject
    val children = node.vuetifyChildren()
    val explicitText = node.nodeString("text") ?: props?.nodeString("text")
    // 仅在子树含图片/控件等可视内容时保留结构；纯文字沿用旧的单段聚合，避免多行拆分和样式退化。
    return if (containsVuetifyVisualContent(children)) {
        NativePluginTextNodePlan(explicitText, children)
    } else {
        NativePluginTextNodePlan(explicitText ?: props?.nodeString("title") ?: collectAllText(children), JsonArray(emptyList()))
    }
}

/** 图片按钮保留可视子节点与原 API 动作；title 仅作纯文本按钮的旧回退，不替代图片。 */
internal data class NativePluginButtonNodePlan(
    val text: String?,
    val children: JsonArray,
    val api: String?,
    val method: String,
    val paramsJson: String?,
)

/** 不自动导航 href 或执行 API；这里只规划显示内容和原有点击参数。 */
internal fun planVuetifyButtonNode(node: JsonObject): NativePluginButtonNodePlan {
    val props = node["props"] as? JsonObject
    val events = node["events"] as? JsonObject
    val click = events?.get("click") as? JsonObject
    val children = node.vuetifyChildren()
    val hasVisualContent = containsVuetifyVisualContent(children)
    val explicitText = node.nodeString("text") ?: props?.nodeString("text")
    return NativePluginButtonNodePlan(
        text = if (hasVisualContent) explicitText else explicitText ?: props?.nodeString("title")
            ?: collectAllText(children).ifBlank { "执行" },
        children = if (hasVisualContent) children else JsonArray(emptyList()),
        api = click?.nodeString("api") ?: props?.nodeString("api"),
        method = click?.nodeString("method") ?: props?.nodeString("method") ?: "GET",
        paramsJson = click?.get("params")?.toString(),
    )
}

/** 支持图片标识行的显式水平居中，不影响相对定位的叠加进度条分支。 */
internal fun isVuetifyCenteredContent(props: JsonObject): Boolean {
    val classes = props.nodeString("class").orEmpty().split(Regex("\\s+"))
    val declarations = props.nodeString("style").orEmpty().split(';').mapNotNull { entry ->
        val parts = entry.split(':', limit = 2)
        if (parts.size == 2) parts[0].trim().lowercase(Locale.ROOT) to parts[1].trim().lowercase(Locale.ROOT) else null
    }.toMap()
    return "justify-center" in classes || "text-center" in classes ||
        declarations["text-align"] == "center" ||
        (declarations["display"] in setOf("flex", "inline-flex") && declarations["justify-content"] == "center")
}

/** 仅用于纯文字回退；忽略样式、脚本与图标，不将图片地址作为可见文字。 */
internal fun collectAllText(nodes: JsonArray): String {
    val parts = mutableListOf<String>()
    nodes.forEach { element ->
        val primitive = element as? JsonPrimitive
        if (primitive?.isString == true && primitive.content.isNotBlank() && primitive.content != "null") {
            parts += primitive.content
            return@forEach
        }
        val obj = element as? JsonObject ?: return@forEach
        val component = obj.nodeString("component").orEmpty().lowercase(Locale.ROOT)
        if (component in ignoredDataComponents || component in setOf("vicon", "v-icon")) return@forEach
        obj.nodeString("text")?.takeIf(String::isNotBlank)?.let { parts += it }
        collectAllText(obj.vuetifyChildren()).takeIf(String::isNotBlank)?.let { parts += it }
    }
    return parts.joinToString(" ").trim()
}

data class NativePluginTableRows(val rows: List<List<JsonObject>>, val truncated: Boolean)

/** 保留表格单元格节点；达到 UI 行列上限时明确告知仍有未显示内容。 */
internal fun extractVuetifyTableRows(nodes: JsonArray): NativePluginTableRows {
    val rows = mutableListOf<List<JsonObject>>()
    var truncated = false
    fun visit(children: JsonArray) {
        children.forEach { element ->
            if (rows.size >= 15) {
                truncated = true
                return
            }
            val obj = element as? JsonObject ?: return@forEach
            if (obj.nodeString("component").equals("tr", ignoreCase = true)) {
                val allCells = obj.vuetifyChildren().mapNotNull { it as? JsonObject }
                if (allCells.size > 6) truncated = true
                val cells = allCells.take(6)
                if (cells.isNotEmpty()) rows += cells
            } else if (obj.nodeString("component").orEmpty().lowercase(Locale.ROOT) !in ignoredDataComponents) {
                visit(obj.vuetifyChildren())
            }
        }
    }
    visit(nodes)
    return NativePluginTableRows(rows, truncated)
}

/** 按整列统一图片/文字宽度，确保表头与后续数据行不会因单元格类型不同而错列。 */
internal fun planVuetifyTableColumnWidths(rows: List<List<JsonObject>>): List<Float> =
    List(rows.maxOfOrNull { it.size } ?: 0) { index ->
        if (rows.any { row -> row.getOrNull(index)?.let { containsVuetifyVisualContent(it.vuetifyChildren()) } == true }) 120f else 88f
    }

/** 为轮播图继承有效高度，保留 item/图片自身显式尺寸（包括 CSS），仅改变轮播局部节点树。 */
internal fun planVuetifyCarouselItems(props: JsonObject, nodes: JsonArray): List<JsonElement> {
    val parentHeight = parseVuetifyImage(props).heightDp
    /** 高度仅沿轮播局部树继承，遇到显式图片尺寸时停止覆盖。 */
    fun inherit(element: JsonElement, inheritedHeight: Float?): JsonElement {
        val obj = element as? JsonObject ?: return element
        val component = normalizeVuetifyDataComponent(obj.nodeString("component").orEmpty())
        if (component.lowercase(Locale.ROOT) in ignoredDataComponents || component == "VCarousel") return element
        val childProps = obj["props"] as? JsonObject ?: JsonObject(emptyMap())
        val spec = parseVuetifyImage(childProps)
        val mayInherit = component in setOf("VCarouselItem", "VImg") &&
            inheritedHeight != null && spec.heightDp == null && spec.aspectRatio == null
        val effectiveProps = if (mayInherit) JsonObject(childProps + ("height" to JsonPrimitive(inheritedHeight))) else childProps
        var result = if (mayInherit) JsonObject(obj + ("props" to effectiveProps)) else obj
        val nextHeight = when {
            spec.heightDp != null -> spec.heightDp
            spec.aspectRatio != null -> null
            else -> inheritedHeight
        }
        // item 自带 src 时，children 是说明/覆盖层，不把其内部图标也拉伸成整幅轮播图。
        if (component == "VImg" || (component == "VCarouselItem" && !childProps.nodeString("src").isNullOrBlank())) return result
        val childrenKey = when {
            obj["content"] is JsonArray -> "content"
            obj["children"] is JsonArray -> "children"
            else -> null
        }
        if (childrenKey != null) {
            result = JsonObject(result + (childrenKey to JsonArray(obj.vuetifyChildren().map { inherit(it, nextHeight) })))
        }
        return result
    }
    return nodes.map { inherit(it, parentHeight) }
}

private val tmdbPosterPath = Regex("^/[A-Za-z0-9_-]+\\.(?:jpg|jpeg|png|webp|gif)$", RegexOption.IGNORE_CASE)

/**
 * 所有插件原生图片共用安全入口：保留 HTTP(S)、同源 API、Base64 与既有 TMDB 裸海报语义。
 * 不猜测任意静态相对路径，不允许本地文件/脚本/协议相对 URL，也不改全局 resolveImageUrl。
 */
internal fun resolveVuetifyImageSource(raw: String?, resolveImageUrl: (String?) -> String?): String? {
    val source = raw?.trim()?.takeIf(String::isNotEmpty) ?: return null
    if (source.any { it.isISOControl() } || source.startsWith("//")) return null
    if (!isAllowedVuetifyImageSource(source) && !tmdbPosterPath.matches(source)) return null
    val resolved = runCatching { resolveImageUrl(source) }.getOrNull()?.trim()?.takeIf(String::isNotEmpty) ?: return null
    if (resolved.any { it.isISOControl() }) return null
    if (resolved.startsWith("data:image/", ignoreCase = true)) return resolved
    if (!Regex("^https?://[^/\\\\?#]+", RegexOption.IGNORE_CASE).containsMatchIn(resolved)) return null
    val url = resolved.toHttpUrlOrNull() ?: return null
    if (url.username.isNotEmpty() || url.password.isNotEmpty()) return null
    return url.toString()
}
