package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull

/** 分类引用使用大小写敏感的稳定 ID，名称和完整路径仅用于展示与旧目录迁移。 */
data class DirectoryCategory(val id: String, val type: String, val name: String, val path: String, val enabled: Boolean) {
    val label: String get() = if (path.isBlank() || path == name) name else "$name · $path"

    /** 仅接受已确认的版本二策略，防止残缺列表导致旧路径被错误地判定为唯一。 */
    companion object {
        /** 严格读取每一项并拒绝重复的稳定身份。 */
        internal fun parse(policy: JsonObject): List<DirectoryCategory> {
            val version = policy.getValue("schema_version") as JsonPrimitive
            require(!version.isString && version.intOrNull == 2)
            val seen = mutableSetOf<String>()
            return (policy.getValue("categories") as JsonArray).map { element ->
                val row = element as JsonObject
                /** 字段必须是非空文本，禁止把布尔或空值转换为有效标识。 */
                fun text(key: String) = (row.getValue(key) as JsonPrimitive).also { require(it.isString && it.content.isNotBlank()) }.content
                val id = text("id")
                require(seen.add(id))
                val path = (row.getValue("path") as JsonArray).also { require(it.isNotEmpty()) }.joinToString("/") {
                    require(it is JsonPrimitive && it.isString && it.content.isNotBlank())
                    it.content
                }
                val enabled = row.getValue("enabled") as JsonPrimitive
                require(!enabled.isString)
                DirectoryCategory(id, text("media_type"), text("name"), path, requireNotNull(enabled.booleanOrNull))
            }
        }

        /** 已存在 ID 时不按路径猜测替代项，旧路径仅允许同类型精确唯一匹配。 */
        fun resolve(rows: List<DirectoryCategory>, type: String, id: String, path: String): DirectoryCategory? =
            rows.singleOrNull { it.enabled && it.type == type && if (id.isNotBlank()) it.id == id else path.isNotBlank() && it.path == path }
    }
}
