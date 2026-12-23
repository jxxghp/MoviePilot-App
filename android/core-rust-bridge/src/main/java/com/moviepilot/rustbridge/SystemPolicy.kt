package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull

/** 高级设置的字段描述。配置值只存在于当前会话的表单中。 */
class SystemField internal constructor(
    val group: String, val key: String, val title: String, val kind: String,
    private val minimum: Int, private val maximum: Int, keys: List<String>, labels: List<String>,
    parents: List<String>, expected: List<String>,
) {
    val options = keys.zip(labels).toMap()
    internal val dependencies = parents.zip(expected).toMap()

    /** 控件显示与提交时应用相同的依赖条件。 */
    fun visible(draft: Map<String, String>, search: Boolean): Boolean {
        if (!search && (key in setOf("AUTO_UPDATE_RESOURCE", "DATA_CLEANUP_DOWNLOAD_HISTORY_DAYS",
                "DATA_CLEANUP_SITE_USERDATA_DAYS", "DATA_CLEANUP_DOWNLOAD_FAILURE_DAYS", "MUSIC_SITE_ACCESS_ENABLE") ||
                (key.startsWith("module:") && isResourceHealthModule(key.removePrefix("module:"))))) return false
        return key in draft && dependencies.all { draft[it.key] == it.value }
    }

    /** 旧服务可能以字符串返回开关和整数，未知枚举值维持原样。 */
    internal fun decode(raw: JsonElement): String {
        if (kind == "list") return (raw as JsonArray).joinToString(",") {
            require(it is JsonPrimitive && it.isString)
            it.content
        }
        require(raw is JsonPrimitive)
        if (raw == JsonNull) {
            require(kind in setOf("secret", "optional", "decimal"))
            return if (key == "LLM_THINKING_LEVEL") "off" else ""
        }
        return when (kind) {
            "toggle" -> when {
                !raw.isString -> requireNotNull(raw.booleanOrNull).toString()
                raw.content in listOf("true", "1") -> "true"
                raw.content in listOf("false", "0") -> "false"
                key == "MOVIEPILOT_AUTO_UPDATE" && raw.content in listOf("release", "dev") -> "true"
                else -> throw IllegalArgumentException()
            }
            "integer" -> raw.content.toInt().toString()
            "decimal" -> requireNotNull(raw.doubleOrNull).also { require(!raw.isString && it.isFinite()) }.toString()
            else -> raw.content.also { require(raw.isString) }.let {
                if (key == "LLM_THINKING_LEVEL") normalizeThinkingLevel(it) else it
            }
        }
    }

    /** 将历史思考等级别名统一为当前配置值（对齐 Web `normalizeThinkingLevelValue`）。 */
    private fun normalizeThinkingLevel(raw: String): String =
        when (val normalized = raw.trim().lowercase()) {
            "", "none", "disabled", "disable" -> "off"
            "enabled", "enable", "default", "dynamic" -> "auto"
            else -> normalized
        }

    /** 按服务端真实类型发送，空路径、空列表和零有不同语义。 */
    internal fun encode(value: String): JsonElement {
        require(options.isEmpty() || value in options)
        if (key == "API_TOKEN") require(value.trim().length >= 16)
        if (key in listOf("TMDB_API_DOMAIN", "TMDB_IMAGE_DOMAIN", "TMDB_API_KEY", "ACOUSTID_API_KEY",
                "CUSTOMIZE_WALLPAPER_API_URL", "WALLPAPER_IMAGE_URL", "LOG_FILE_FORMAT")) require(value.isNotBlank())
        return when (kind) {
            "toggle" -> JsonPrimitive(value.toBooleanStrict())
            "integer" -> JsonPrimitive(value.toInt().also {
                require(value.all { c -> c in '0'..'9' } && it in minimum..maximum)
            })
            "decimal" -> if (value.isEmpty()) JsonNull else JsonPrimitive(value.toDouble().also { require(it in 0.0..2.0) })
            "list" -> {
                val parts = if (value.isEmpty()) emptyList() else value.split(',').map { it.trim() }
                require(parts.none { it.isEmpty() } && parts.distinct().size == parts.size)
                JsonArray(parts.map { JsonPrimitive(it) })
            }
            "optional" -> if (value.isEmpty()) JsonNull else JsonPrimitive(value)
            else -> JsonPrimitive(value)
        }
    }
}

/** 绑定当前账号的高级设置快照，保留服务端新模块和旧枚举，不保存完整环境。 */
class SystemPolicy internal constructor(internal val owner: Any, env: JsonObject, catalog: JsonArray) {
    val fields: List<SystemField>
    val initial: Map<String, String>
    private val modules = env["MODULE_ENABLE"]?.let { it as JsonObject } ?: JsonObject(emptyMap())

    init {
        val schema = SystemForm.fields.filter { it.key in env }.toMutableList()
        require(schema.isNotEmpty())
        val values = schema.associate { it.key to it.decode(env.getValue(it.key)) }.toMutableMap()
        for (key in listOf("VERSION", "TZ", "DB_TYPE")) {
            val item = env[key] as? JsonPrimitive
            if (item != null && item.isString) values[key] = item.content
        }
        require(!values["VERSION"].isNullOrBlank())
        if ("MODULE_ENABLE" in env) for (row in catalog) {
            require(row is JsonObject)
            val id = row.getValue("id") as JsonPrimitive
            val name = row.getValue("name") as JsonPrimitive
            val flag = row.getValue("enabled") as JsonPrimitive
            require(id.isString && id.content.isNotBlank() && name.isString && !flag.isString)
            val key = "module:" + id.content
            require(key !in values && (id.content !in modules || modules[id.content] == flag))
            values[key] = requireNotNull(flag.booleanOrNull).toString()
            schema.add(SystemField("内置模块", key, name.content, "toggle", 0, 1, emptyList(), emptyList(), emptyList(), emptyList()))
        }
        fields = schema
        initial = values
    }

    /** 保存前重新读取，合并独立变更，拒绝并发覆盖和未知身份的草稿。 */
    internal fun patch(draft: Map<String, String>, latest: SystemPolicy, search: Boolean): JsonObject {
        require(owner === latest.owner && initial.keys == draft.keys)
        val result = mutableMapOf<String, JsonElement>()
        val updated = latest.modules.toMutableMap()
        for (field in fields) {
            val key = field.key
            val value = draft.getValue(key)
            if (initial[key] == value || !field.visible(draft, search)) continue
            val encoded = field.encode(value)
            if (latest.initial[key] == field.decode(encoded)) continue
            check(latest.initial[key] == initial[key] && field.dependencies.keys.all {
                latest.initial[it] == initial[it] || latest.initial[it] == draft[it]
            })
            if (key.startsWith("module:")) updated[key.removePrefix("module:")] = encoded else result[key] = encoded
        }
        if (updated != latest.modules) result["MODULE_ENABLE"] = JsonObject(updated)
        return JsonObject(result)
    }
}
