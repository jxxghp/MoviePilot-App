package com.moviepilot.rustbridge

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** 媒体服务器编辑草稿与原始行分离，实例同步周期留空继承，零关闭。 */
data class MediaServerDraft(
    val service: ServiceConfigDto = ServiceConfigDto(type = "emby"),
    val interval: String = "",
    val libraries: List<String> = listOf("all"),
    val timeout: String = "30",
    val accessCode: String = "",
    val mode: String = "internal",
    val scan: String = "supplement_missing",
    val verifySsl: Boolean = true,
) {
    val account: Boolean get() = service.type in accounts
    val key: Boolean get() = service.type in keys
    val valid: Boolean get() = service.name.isNotBlank() && service.host.isNotBlank() && service.type in types &&
        (interval.isBlank() || (interval.trim().toIntOrNull() ?: -1) >= 0) &&
        (service.type != "plex" || (timeout.trim().toIntOrNull() ?: 0) > 0)

    /** 类型切换不把旧服务的凭据和媒体库带到另一种服务。 */
    fun switchType(type: String): MediaServerDraft = if (service.type == type) this else MediaServerDraft(
        service = service.copy(type = type, apikey = "", username = "", password = ""), interval = interval)

    /** 全部与具体媒体库互斥，最后一个具体库取消后回到全部。 */
    fun toggleLibrary(id: String): MediaServerDraft = copy(libraries = when {
        id == "all" -> listOf("all")
        id in libraries -> (libraries - id).ifEmpty { listOf("all") }
        else -> (libraries - "all") + id
    })

    /** 只更新当前类型使用的字段，未知扩展和同类型隐藏配置保持原值。 */
    private fun encode(original: MediaServerDraft): JsonObject {
        require(valid && libraries.isNotEmpty() && libraries.none { it.isBlank() } && ("all" !in libraries || libraries.size == 1))
        val raw = original.source().toMutableMap()
        val config = (raw["config"] as? JsonObject).orEmpty().toMutableMap()
        val type = service.type
        val changed = type != original.service.type
        if (changed) known.forEach(config::remove)
        raw["name"] = JsonPrimitive(service.name.trim())
        raw["enabled"] = JsonPrimitive(service.enabled)
        raw["type"] = JsonPrimitive(type)
        config["host"] = JsonPrimitive(service.host.trim())
        config["play_host"] = JsonPrimitive(service.playHost.trim())
        if (key) config["apikey"] = JsonPrimitive(service.apikey.trim())
        if (type == "emby" || account) config["username"] = JsonPrimitive(service.username.trim())
        if (account) config["password"] = JsonPrimitive(service.password)
        if (type == "trimemedia") config["access_code"] = JsonPrimitive(accessCode)
        if (type == "plex") {
            config["token"] = JsonPrimitive(service.apikey.trim())
            config["timeout"] = JsonPrimitive(timeout.trim().toInt())
        }
        if (type == "ugreen") {
            if (changed || mode != original.mode || "mode" !in config) config["mode"] = JsonPrimitive(mode)
            if (mode != "media_service" && (changed || scan != original.scan || "scan_mode" !in config)) {
                if (scan != original.scan) config.remove("scan_type")
                config["scan_mode"] = JsonPrimitive(scan)
            }
            config["verify_ssl"] = JsonPrimitive(verifySsl)
        }
        if (interval.isBlank()) raw.remove("sync_interval") else raw["sync_interval"] = JsonPrimitive(interval.trim().toInt())
        if (changed || original.service.rawJson.isBlank() || libraries != original.libraries) {
            raw["sync_libraries"] = JsonArray(libraries.map { JsonPrimitive(it) })
        }
        raw["config"] = JsonObject(config)
        return JsonObject(raw)
    }

    /** 编辑和删除都根据完整原始快照定位。 */
    private fun source(): JsonObject = if (service.rawJson.isBlank()) JsonObject(emptyMap()) else
        kotlinx.serialization.json.Json.parseToJsonElement(service.rawJson) as JsonObject

    companion object {
        val types = linkedMapOf("emby" to "Emby", "jellyfin" to "Jellyfin", "plex" to "Plex", "trimemedia" to "飞牛影视",
            "ugreen" to "绿联影视", "zspace" to "极空间", "navidrome" to "Navidrome", "mediavault" to "Vyo")
        val modes = mapOf("internal" to "NAS 内部接口", "media_service" to "媒体库服务", "auto" to "自动识别")
        val scans = mapOf("new_and_modified" to "新增与修改", "supplement_missing" to "补充缺失", "full_override" to "全部覆盖")
        private val accounts = setOf("trimemedia", "ugreen", "zspace", "navidrome")
        private val keys = setOf("emby", "jellyfin", "mediavault")
        private val known = setOf("apikey", "username", "password", "token", "access_code", "timeout", "mode", "scan_mode", "scan_type", "verify_ssl")

        /** 区分缺省和畸形字段，不能用空值覆盖错误数据。 */
        private fun JsonObject.text(key: String, fallback: String = ""): String {
            val item = get(key)?.takeUnless { it == JsonNull } ?: return fallback
            require(item is JsonPrimitive && item.isString)
            return item.content
        }

        /** 兼容 Web 数字输入框保存的空串及字符串整数。 */
        private fun JsonObject.numberText(key: String, fallback: String): String {
            val value = get(key)?.takeUnless { it == JsonNull } ?: return fallback
            return (value as JsonPrimitive).content.trim().ifBlank { fallback }
        }

        /** 只接受原生布尔值，缺省时使用对应服务默认值。 */
        private fun JsonObject.flag(key: String, fallback: Boolean): Boolean {
            val item = get(key) ?: return fallback
            require(item is JsonPrimitive && !item.isString)
            return requireNotNull(item.booleanOrNull)
        }

        /** 绿联的显式数字覆盖高于旧扫描别名，按后端优先级显示和更新。 */
        private fun JsonObject.scanMode(): String {
            val priority = numberText("scan_type", "").takeIf { it in setOf("1", "2", "3") }
            return when (priority ?: numberText("scan_mode", "").lowercase()) {
                "1", "new_and_modified", "new_modified", "add", "added", "new", "scan_new_modified" -> "new_and_modified"
                "3", "full_override", "override", "cover", "replace", "scan_override" -> "full_override"
                else -> "supplement_missing"
            }
        }

        /** 验证整组实例，不能静默丢弃未知类型或非当前音乐策略下的实例。 */
        internal fun parse(value: JsonElement): List<MediaServerDraft> {
            if (value == JsonNull) return emptyList()
            val names = mutableSetOf<String>()
            return (value as JsonArray).map { row ->
                val raw = row as JsonObject
                val name = raw.text("name")
                val type = raw.text("type").lowercase()
                require(name.isNotBlank() && names.add(name.trim()) && type.isNotBlank())
                val cfg = (raw["config"] ?: JsonObject(emptyMap())) as JsonObject
                val selected = raw["sync_libraries"]?.takeUnless { it == JsonNull }?.let { values ->
                    (values as JsonArray).map { id ->
                        require(id is JsonPrimitive && id.isString && id.content.isNotBlank())
                        id.content
                    }
                }.orEmpty()
                val host = cfg.text("host")
                val mode = when (cfg.text("mode").lowercase()) {
                    "media_service", "media-server", "media_server", "emby" -> "media_service"
                    "internal", "ugreen" -> "internal"
                    else -> if (host.isEmpty() && "mode" !in cfg) "internal" else "auto"
                }
                MediaServerDraft(ServiceConfigDto(name = name, type = type, enabled = raw.flag("enabled", false),
                    host = host, playHost = cfg.text("play_host"), username = cfg.text("username"), password = cfg.text("password"),
                    apikey = cfg.text(if (type == "plex") "token" else "apikey"), rawJson = raw.toString()),
                    interval = raw.numberText("sync_interval", ""),
                    libraries = if (selected.isEmpty() || "all" in selected) listOf("all") else selected.distinct(),
                    timeout = if (type == "plex") cfg.numberText("timeout", "30") else "30", accessCode = cfg.text("access_code"),
                    mode = mode, scan = if (type == "ugreen") cfg.scanMode() else "supplement_missing",
                    verifySsl = type != "ugreen" || cfg.flag("verify_ssl", true))
            }
        }

        /** 写前重读并比较目标行，保留其它实例的并发修改，拒绝重名及已过期的删除。 */
        internal fun replace(rows: List<MediaServerDraft>, original: MediaServerDraft, draft: MediaServerDraft?): JsonArray {
            val next = rows.map { it.source() }.toMutableList()
            val index = next.indexOf(original.source())
            require(index >= 0 || original.service.rawJson.isBlank() && draft != null)
            if (draft == null) next.removeAt(index) else {
                require(rows.indices.none { it != index && rows[it].service.name.trim() == draft.service.name.trim() })
                val record = draft.encode(original)
                if (index < 0) next.add(record) else next[index] = record
            }
            return JsonArray(next)
        }
    }
}
