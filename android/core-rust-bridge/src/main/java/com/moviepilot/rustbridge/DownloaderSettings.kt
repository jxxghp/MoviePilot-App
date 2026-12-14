package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 保留存储实例前缀和盘符，只有显式切换存储才会改写前缀。 */
data class DownloaderMapping(val source: String = "", val destination: String = "") {
    val prefix: String get() = storagePrefix.find(source)?.value.orEmpty().takeUnless { drive.matches(it) }.orEmpty()
    val storage: String get() = prefix.removeSuffix(":").ifEmpty { "local" }
    val path: String get() = source.removePrefix(prefix)
    val valid: Boolean get() = (path.startsWith('/') || storage == "local" && absoluteDrive.containsMatchIn(path)) &&
        (destination.startsWith('/') || absoluteDrive.containsMatchIn(destination))

    /** 指定新的存储实例，本地绝对路径不需要前缀。 */
    fun select(reference: String): DownloaderMapping = copy(source = if (reference == "local") path else reference + ":" + path)

    companion object {
        private val storagePrefix = Regex("^[A-Za-z0-9][A-Za-z0-9_.-]*:")
        private val drive = Regex("[A-Za-z]:")
        private val absoluteDrive = Regex("^[A-Za-z]:[/\\\\]")
    }
}

/** 下载器配置保留整行快照，订阅和下载选择器仍使用服务摘要。 */
class DownloaderSettings internal constructor(
    val service: ServiceConfigDto,
    val switches: Map<String, Boolean>,
    val mappings: List<DownloaderMapping>,
    internal val source: JsonObject,
) {
    companion object {
        val qbOptions = linkedMapOf("category" to "自动分类管理", "sequentail" to "顺序下载",
            "force_resume" to "强制启动", "first_last_piece" to "优先首尾分块", "incomplete_files_ext" to "未完成文件添加 .!qB")
        val trOptions = mapOf("rename_partial_files" to "未完成文件添加 .part")
        private val allOptions = qbOptions.keys + trOptions.keys

        /** 历史配置缺少文件后缀选项时，采用后端启用的默认值。 */
        fun options(type: String): Map<String, String> = when (type) {
            "qbittorrent" -> qbOptions
            "transmission" -> trOptions
            else -> emptyMap()
        }

        /** 新增草稿与旧配置使用同样的选项默认值。 */
        fun create(first: Boolean) = DownloaderSettings(ServiceConfigDto(type = "qbittorrent", isDefault = first),
            allOptions.associateWith { it == "incomplete_files_ext" || it == "rename_partial_files" }, emptyList(), JsonObject(emptyMap()))

        /** 确认整份配置的类型、身份和路径结构，禁止跳过损坏的行后整表保存。 */
        internal fun parse(value: JsonElement): List<DownloaderSettings> {
            if (value == JsonNull) return emptyList()
            val names = mutableSetOf<String>()
            return (value as JsonArray).map { row ->
                val raw = row as JsonObject
                val cfg = (raw["config"] ?: JsonObject(emptyMap())) as JsonObject
                val name = raw.text("name")
                require(name.isNotBlank() && names.add(name.trim()))
                val type = raw.text("type")
                require(type.isNotBlank())
                val service = ServiceConfigDto(name = name, type = type, enabled = raw.flag("enabled", false),
                    isDefault = raw.flag("default", false), host = cfg.text("host"), username = cfg.text("username"),
                    password = cfg.text("password"), apikey = cfg.text("apikey"))
                val flags = allOptions.associateWith { cfg.flag(it, it == "incomplete_files_ext" || it == "rename_partial_files") }
                val rows = raw["path_mapping"]?.takeUnless { it == JsonNull } ?: JsonArray(emptyList())
                val mappings = (rows as JsonArray).map { pair ->
                    require(pair is JsonArray && pair.size == 2)
                    DownloaderMapping(pair[0].stringValue(), pair[1].stringValue())
                }
                DownloaderSettings(service, flags, mappings, raw)
            }
        }

        /** 文本字段拒绝非字符串，避免把损坏的值改写成空串。 */
        private fun JsonElement.stringValue(): String = (this as JsonPrimitive).also { require(it.isString) }.content

        /** 只有缺省文本允许以空值展示。 */
        private fun JsonObject.text(key: String): String = get(key)?.stringValue().orEmpty()

        /** 布尔项仅允许缺省或显式布尔值。 */
        private fun JsonObject.flag(key: String, fallback: Boolean): Boolean {
            val field = get(key) ?: return fallback
            require(field is JsonPrimitive && !field.isString)
            return requireNotNull(field.booleanOrNull)
        }

        /** 编辑和删除按完整原始行定位，保留并发变更的其他行，默认项只能是启用中的一个。 */
        internal fun replace(rows: List<DownloaderSettings>, original: DownloaderSettings, draft: ServiceConfigDto?,
            switches: Map<String, Boolean>, mappings: List<DownloaderMapping>): JsonArray {
            val index = rows.indexOfFirst { it.source == original.source }
            require(index >= 0 || original.source.isEmpty() && draft != null)
            val next = rows.map { it.source }.toMutableList()
            if (draft == null) next.removeAt(index) else {
                val name = draft.name.trim()
                require(name.isNotEmpty() && draft.host.isNotBlank() && draft.type.isNotBlank())
                require(rows.indices.none { it != index && rows[it].service.name.trim() == name })
                require(mappings.all { it.valid })
                val fields = original.source.toMutableMap()
                val config = (fields["config"] as? JsonObject).orEmpty().toMutableMap()
                fields["name"] = JsonPrimitive(name)
                fields["type"] = JsonPrimitive(draft.type)
                fields["enabled"] = JsonPrimitive(draft.enabled)
                fields["default"] = JsonPrimitive(draft.enabled && draft.isDefault)
                config["host"] = JsonPrimitive(draft.host.trim())
                config["username"] = JsonPrimitive(draft.username.trim())
                config["password"] = JsonPrimitive(draft.password)
                if (original.service.type != draft.type) {
                    (options(original.service.type).keys - options(draft.type).keys).forEach(config::remove)
                    if (original.service.type == "qbittorrent") config.remove("apikey")
                }
                if (draft.type == "qbittorrent") config["apikey"] = JsonPrimitive(draft.apikey.trim())
                for (key in options(draft.type).keys) config[key] = JsonPrimitive(switches.getValue(key))
                fields["config"] = JsonObject(config)
                fields["path_mapping"] = JsonArray(mappings.map { JsonArray(listOf(JsonPrimitive(it.source), JsonPrimitive(it.destination))) })
                if (index >= 0) next[index] = JsonObject(fields) else next.add(JsonObject(fields))
            }
            val selected = if (draft?.enabled == true && draft.isDefault) index.takeIf { it >= 0 } ?: next.lastIndex
                else next.indexOfFirst { it.flag("enabled", false) && it.flag("default", false) }.takeIf { it >= 0 }
                    ?: next.indexOfFirst { it.flag("enabled", false) }
            return JsonArray(next.mapIndexed { i, obj ->
                if (obj.flag("default", false) == (i == selected)) obj else JsonObject(obj + ("default" to JsonPrimitive(i == selected)))
            })
        }
    }
}
