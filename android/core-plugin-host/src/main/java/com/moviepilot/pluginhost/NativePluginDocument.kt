package com.moviepilot.pluginhost

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull

/** 已校验的插件数据文档；解析错误与真正空内容分开，保留根卡片元属性。 */
data class NativePluginDocument(
    val renderMode: String = "vuetify",
    val elements: JsonArray = JsonArray(emptyList()),
    val attrs: JsonObject = JsonObject(emptyMap()),
    val cols: JsonObject = JsonObject(emptyMap()),
    val rawConfig: JsonObject = JsonObject(emptyMap()),
    val error: String? = null,
) {
    /** 插件要求的标题；调用方可用元信息名称作回退。 */
    val title: String? get() = attrs.documentString("title")
    /** 插件说明文字，不以通用“插件仪表盘”替代。 */
    val subtitle: String? get() = attrs.documentString("subtitle")
    /** false 表示插件不需要宿主标题/边框区。 */
    val border: Boolean get() = (attrs["border"] as? JsonPrimitive)?.booleanOrNull != false
    /** 有限且正数的自动刷新秒数；负数/零视为关闭。 */
    val refreshSeconds: Double? get() = (attrs["refresh"] as? JsonPrimitive)?.doubleOrNull?.takeIf { it.isFinite() && it > 0 }
}

private fun JsonObject.documentString(name: String): String? =
    (this[name] as? JsonPrimitive)?.content?.takeUnless { it == "null" || it.isBlank() }

/** 解包标准仪表盘/数据页，不把元素为 null 的 Vue 文档当成普通节点。 */
fun parseNativePluginDocument(raw: String): NativePluginDocument = try {
    val root = Json.parseToJsonElement(raw)
    val rootObj = root as? JsonObject
    val data = rootObj?.get("data") ?: root
    val obj = data as? JsonObject
    if (data is JsonNull || data !is JsonArray && obj == null) {
        NativePluginDocument(error = "插件返回的数据格式无效")
    } else {
        val mode = rootObj?.documentString("render_mode") ?: obj?.documentString("render_mode") ?: "vuetify"
        val attrs = obj?.get("attrs") as? JsonObject ?: JsonObject(emptyMap())
        val nodes = when {
            data is JsonArray -> data
            obj?.get("page") is JsonArray -> obj["page"] as JsonArray
            obj?.get("elements") is JsonArray -> obj["elements"] as JsonArray
            attrs["elements"] is JsonArray -> attrs["elements"] as JsonArray
            obj?.documentString("component") != null -> JsonArray(listOf(obj))
            else -> JsonArray(emptyList())
        }
        NativePluginDocument(mode, nodes, attrs, obj?.get("cols") as? JsonObject ?: JsonObject(emptyMap()), obj ?: JsonObject(emptyMap()))
    }
} catch (_: Exception) {
    NativePluginDocument(error = "插件数据无法解析，请重试或检查插件版本")
}

/** 数据树的递归资源边界；超限明确提示，不执行任意脚本或外部样式。 */
internal const val NATIVE_PLUGIN_MAX_DEPTH = 48
internal const val NATIVE_PLUGIN_MAX_NODES = 5000

/** 有界检测节点总量与深度，用显式错误代替无限递归或静默丢数据。 */
internal fun validateNativePluginTree(nodes: JsonArray): String? {
    var count = 0
    fun walk(value: JsonElement, depth: Int): Boolean {
        if (++count > NATIVE_PLUGIN_MAX_NODES || depth > NATIVE_PLUGIN_MAX_DEPTH) return false
        val obj = value as? JsonObject ?: return true
        return obj.vuetifyChildren().all { walk(it, depth + 1) }
    }
    return if (nodes.all { walk(it, 0) }) null else "插件内容超过安全显示上限（5000节点/48层），请精简卡片或在网页版查看完整内容"
}
