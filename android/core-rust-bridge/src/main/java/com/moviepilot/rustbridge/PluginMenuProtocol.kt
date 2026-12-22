package com.moviepilot.rustbridge

import java.net.URI
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.longOrNull

/** 纯 Kotlin 的插件协议边界；所有动态 JSON 访问都使用安全转换，独立于 Android/Rust。 */
internal object PluginMenuProtocol {
    private val valueTypes = setOf("null", "boolean", "number", "string", "array", "object", "unknown")

    fun text(obj: JsonObject, key: String): String? = (obj[key] as? JsonPrimitive)
        ?.takeIf { it.isString }?.content?.trim()?.takeIf { it.isNotEmpty() && it != "null" && it != "None" }

    fun boolean(obj: JsonObject, key: String): Boolean? = (obj[key] as? JsonPrimitive)
        ?.takeUnless { it.isString }?.booleanOrNull

    private fun count(obj: JsonObject, key: String): Long? = (obj[key] as? JsonPrimitive)
        ?.takeUnless { it.isString }?.longOrNull?.takeIf { it >= 0 }

    private fun objects(obj: JsonObject, key: String): List<JsonObject> =
        (obj[key] as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()

    fun root(body: String): JsonElement? = try { Json.parseToJsonElement(body) } catch (_: Exception) { null }

    /** 裸响应只允许无 envelope 或明确 success=true；变更接口必须同时满足 HTTP2xx 与严格布尔成功。 */
    fun checked(status: Int, body: String, envelope: Boolean): JsonElement {
        val root = root(body)
        val obj = root as? JsonObject
        if (status !in 200..299 || (envelope && obj?.let { boolean(it, "success") } != true) ||
            (obj?.containsKey("success") == true && boolean(obj, "success") != true)
        ) throw failure(status, obj)
        if (root == null || root == JsonNull) throw PluginApiException("插件接口响应格式异常", status)
        return if (obj?.containsKey("success") == true) obj["data"] ?: JsonNull else root
    }

    fun failure(status: Int, obj: JsonObject?): PluginApiException {
        val issues = if (status == 422 && obj != null) {
            // 兼容旧FastAPI detail/loc/msg及当前全局包装的data/location/message两代422。
            (objects(obj, "detail") + objects(obj, "data")).mapNotNull { issue ->
                val message = text(issue, "message") ?: text(issue, "msg") ?: return@mapNotNull null
                val location = issue["location"] as? JsonArray ?: issue["loc"] as? JsonArray
                val field = location?.mapNotNull {
                    (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content?.takeUnless { s -> s == "body" }
                }?.lastOrNull().orEmpty()
                field to message
            }.distinct().groupBy({ it.first }, { it.second })
        } else emptyMap()
        val fallback = if (status == 404) "当前后端版本不支持此插件功能或插件不存在，请升级后端或刷新列表（HTTP 404）"
            else "插件请求失败（HTTP $status）"
        val message = obj?.let { text(it, "message") ?: text(it, "detail") }
            ?: issues.values.flatten().joinToString("；").takeIf { it.isNotBlank() } ?: fallback
        return PluginApiException(message, status, issues)
    }

    fun objectData(data: JsonElement): JsonObject = data as? JsonObject
        ?: throw PluginApiException("插件接口响应格式异常")

    fun capabilities(data: JsonElement): PluginRuntimeCapabilitiesDto {
        val obj = objectData(data)
        return PluginRuntimeCapabilitiesDto(
            commands = objects(obj, "commands").mapNotNull {
                PluginRuntimeCommandDto(text(it, "cmd") ?: return@mapNotNull null, text(it, "desc"), text(it, "plugin_id"))
            },
            actions = objects(obj, "actions").map { group ->
                PluginRuntimeActionGroupDto(text(group, "plugin_id"), text(group, "plugin_name"),
                    objects(group, "actions").mapNotNull {
                        PluginRuntimeActionDto(text(it, "id") ?: return@mapNotNull null, text(it, "name"))
                    })
            },
            services = objects(obj, "services").mapNotNull {
                PluginRuntimeServiceDto(text(it, "id") ?: return@mapNotNull null, text(it, "name"), text(it, "trigger"))
            },
        )
    }

    /** 白名单投影，原始存储值及后端意外附带的额外字段在这里被彻底丢弃。 */
    fun summary(data: JsonElement, pluginId: String): PluginDataSummaryDto {
        val obj = objectData(data)
        val keys = objects(obj, "keys").mapNotNull {
            val key = text(it, "key") ?: return@mapNotNull null
            val type = text(it, "value_type")?.takeIf { t -> t in valueTypes } ?: return@mapNotNull null
            PluginDataKeySummaryDto(key, type, count(it, "serialized_chars"), boolean(it, "sensitive") == true)
        }
        return PluginDataSummaryDto(text(obj, "plugin_id") ?: pluginId, text(obj, "plugin_name"),
            text(obj, "plugin_version"), boolean(obj, "state"), count(obj, "count") ?: keys.size.toLong(),
            count(obj, "total_chars") ?: 0L, keys, boolean(obj, "keys_truncated") == true)
    }

    fun overview(
        data: JsonElement, overlay: JsonElement?, pluginId: String,
        restorableInstances: List<PluginRestorableInstanceDto>? = null,
    ): PluginInstanceOverviewDto {
        val obj = objectData(data)
        val sourceId = text(obj, "plugin_id") ?: pluginId
        val installed = (overlay as? JsonArray)?.mapNotNull { it as? JsonObject }
            ?.mapNotNull { row -> text(row, "id")?.lowercase()?.let { it to row } }?.toMap().orEmpty()
        return PluginInstanceOverviewDto(sourceId, objects(obj, "instances").mapNotNull {
            val id = text(it, "instance_id") ?: return@mapNotNull null
            val display = installed[id.lowercase()]
            val restorable = restorableInstances?.firstOrNull { old -> old.instanceId.equals(id, ignoreCase = true) }
            // 恢复列表存在只能证明停用；未出现在该列表不能反推启用，尤其是旧后端或部分列表失败。
            val enabled = if (restorable != null) false else display?.let { row -> boolean(row, "is_enabled") }
            PluginInstanceDto(id, display?.let { row -> text(row, "plugin_name") } ?: restorable?.pluginName ?: id,
                id.equals(sourceId, ignoreCase = true), enabled == true && display?.let { row -> boolean(row, "is_default_target") } == true,
                enabled == true,
                text(it, "configured_level"), text(it, "expires_at"), text(it, "effective_level") ?: "INFO",
                enabledStateKnown = enabled != null)
        }, overlayFailed = overlay !is JsonArray)
    }

    fun restorable(data: JsonElement): List<PluginRestorableInstanceDto> {
        val list = data as? JsonArray ?: throw PluginApiException("可恢复分身列表响应格式异常")
        return list.mapNotNull { entry ->
            val obj = entry as? JsonObject ?: return@mapNotNull null
            PluginRestorableInstanceDto(text(obj, "instance_id") ?: return@mapNotNull null,
                text(obj, "suffix") ?: return@mapNotNull null, text(obj, "plugin_name"), text(obj, "plugin_desc"),
                boolean(obj, "has_config") == true)
        }
    }

    /** 仅 2xx 且 success=false 与可靠实例 ID 同时出现才是部分成功；非 2xx 永远失败。 */
    fun cloneOutcome(status: Int, body: String): PluginCloneOutcomeDto {
        val obj = root(body) as? JsonObject
        val id = (obj?.get("data") as? JsonObject)?.let { text(it, "instance_id") }
        val success = obj?.let { boolean(it, "success") }
        if (status !in 200..299 || success == null || id == null) {
            checked(status, body, envelope = true)
            throw PluginApiException("分身回执缺少实例 ID，请刷新插件列表确认结果", status)
        }
        return PluginCloneOutcomeDto(id, partialSuccess = !success,
            message = text(obj, "message") ?: if (success) "插件分身创建成功"
            else "分身 $id 已创建，但宿主注册未完成；请检查配置并重载，不要再次创建")
    }

    /** 文档与作者外链只允许无凭据、无空白的绝对 HTTP(S) 地址。 */
    fun safeUrl(value: String?): String? {
        val clean = value?.trim()?.takeIf { it.isNotEmpty() && it.length <= 2048 && it.none(Char::isWhitespace) }
            ?: return null
        return try {
            val uri = URI(clean)
            clean.takeIf { uri.scheme?.lowercase() in setOf("http", "https") && !uri.host.isNullOrBlank() && uri.rawUserInfo == null }
        } catch (_: Exception) { null }
    }

    fun about(data: JsonObject?, pluginId: String, readmeUrl: String?, unavailable: Boolean): PluginAboutDto {
        val obj = data ?: JsonObject(emptyMap())
        val history = (obj["history"] as? JsonObject)?.mapNotNull { (version, notes) ->
            (notes as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { version to it }
        }?.toMap().orEmpty()
        return PluginAboutDto(text(obj, "id") ?: pluginId, text(obj, "plugin_name"), text(obj, "plugin_desc"),
            text(obj, "plugin_version"), text(obj, "plugin_author"), safeUrl(text(obj, "author_url")),
            safeUrl(readmeUrl) ?: safeUrl(text(obj, "plugin_readme")), history, unavailable)
    }

    fun releases(data: JsonElement): PluginReleasesDto {
        val obj = objectData(data)
        return PluginReleasesDto(boolean(obj, "release_supported") == true, text(obj, "latest_version"),
            text(obj, "current_version"), objects(obj, "items").mapNotNull {
                val version = text(it, "version") ?: return@mapNotNull null
                PluginReleaseItemDto(version, text(it, "tag_name").orEmpty(), text(it, "name") ?: version,
                    text(it, "published_at"), text(it, "body").orEmpty(), text(it, "asset_name").orEmpty(),
                    boolean(it, "is_latest") == true, boolean(it, "is_current") == true)
            })
    }

    /** 来源端点支持裸对象和标准 envelope；格式损坏时不伪装成未绑定，revision 必须 >= 1。 */
    fun sourceOptions(data: JsonElement, pluginId: String): PluginSourceOptionsDto {
        val obj = objectData(data)
        require(text(obj, "plugin_id") == pluginId) { "插件来源响应 ID 不匹配，请重新读取" }
        val rawCandidates = obj["candidates"] as? JsonArray
            ?: throw PluginApiException("插件来源候选响应格式异常")
        val identity = when (val raw = obj["identity"]) {
            null, JsonNull -> null
            else -> objectData(raw).let {
                val revision = count(it, "revision")?.takeIf { value -> value >= 1L }
                PluginSourceIdentityDto(
                    text(it, "trusted_source_type") ?: "unknown",
                    text(it, "trusted_source_key"),
                    text(it, "payload_source_type") ?: "unknown",
                    text(it, "payload_source_key"),
                    revision,
                )
            }
        }
        val candidates = rawCandidates.map { entry ->
            val item = entry as? JsonObject ?: throw PluginApiException("插件来源候选条目格式异常")
            val sourceType = text(item, "source_type") ?: throw PluginApiException("插件来源候选缺少类型")
            PluginSourceCandidateDto(
                sourceType,
                text(item, "source_key"),
                text(item, "repo_url"),
                text(item, "package_generation").orEmpty(),
                text(item, "plugin_version"),
            )
        }
        return PluginSourceOptionsDto(
            pluginId,
            boolean(obj, "inventory_complete") == true,
            text(obj, "selection_status") ?: "incomplete",
            text(obj, "selection_reason").orEmpty(),
            identity,
            candidates,
        )
    }
}
