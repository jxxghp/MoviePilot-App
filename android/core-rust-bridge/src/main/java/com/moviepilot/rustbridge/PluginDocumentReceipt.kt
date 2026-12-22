package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 失败刷新不得用 HTML、无效 JSON 或业务错误清空当前页面，兼容旧版无信封的对象/数组。 */
internal fun validPluginDocumentOrNull(status: Int, body: String): String? {
    if (status !in 200..299) return null
    val root = runCatching { Json.parseToJsonElement(body) }.getOrNull()
    if (root !is JsonObject && root !is JsonArray) return null
    if (!isStandardPluginDocumentValue(root)) return null
    if (root is JsonObject && root.containsKey("success")) {
        val success = root["success"] as? JsonPrimitive ?: return null
        if (success.isString || success.booleanOrNull != true) return null
        val directDocument = listOf("conf", "page", "model", "elements", "attrs", "component", "render_mode").any(root::containsKey)
        if (!directDocument) {
            val data = root["data"]
            if (data !is JsonObject && data !is JsonArray) return null
        }
    }
    return body
}

private val pluginDocumentNumber = Regex("-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?")

/** 树解析器会保留无引号字面量，逐层拒绝 undefined/NaN 等非 JSON 值，不经浮点转换。 */
private fun isStandardPluginDocumentValue(value: JsonElement): Boolean = when (value) {
    is JsonObject -> value.values.all(::isStandardPluginDocumentValue)
    is JsonArray -> value.all(::isStandardPluginDocumentValue)
    is JsonPrimitive -> value.isString || value == JsonNull || value.booleanOrNull != null || pluginDocumentNumber.matches(value.content)
}
