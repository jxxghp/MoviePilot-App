package com.moviepilot.rustbridge

import java.time.OffsetDateTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** 每次公开操作独立捕获会话；后续复合请求不重新绑定切换后的账号或服务器。 */
internal class PluginMenuApi(private val repository: MoviePilotRepository) {
    private val auth = repository.session.value as? SessionState.Authenticated

    private suspend fun verify() {
        currentCoroutineContext().ensureActive()
        check(auth != null) { "未登录" }
        check(repository.session.value === auth) { "请求所属会话已切换，请在当前实例重新打开插件菜单" }
    }

    private suspend fun <T> result(block: suspend () -> T): Result<T> = try {
        verify()
        val value = block()
        verify()
        Result.success(value)
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        currentCoroutineContext().ensureActive()
        Result.failure(error)
    }

    private fun id(value: String): String = value.trim().also {
        require(it.matches(Regex("^[A-Za-z][A-Za-z0-9_]{0,127}$"))) { "插件或实例 ID 格式不正确" }
    }

    private fun sourceId(value: String): String = id(value).also { clean ->
        val item = repository.cachedInstalledPlugins?.firstOrNull { it.id.equals(clean, ignoreCase = true) }
        require(item == null || item.sourcePluginId.isBlank() || item.sourcePluginId.equals(clean, ignoreCase = true)) {
            "此操作需要源插件 ID，请使用 ${item?.sourcePluginId} 而非分身 ID"
        }
        require(item?.isInstance != true) { "分身不能作为源插件，请从源插件打开此功能" }
    }

    private suspend fun request(
        segments: List<String>, method: String = "GET", query: List<Pair<String, String>> = emptyList(),
        body: String? = null, trailingSlash: Boolean = false,
    ): NativeHttpResponse {
        verify()
        val response = repository.authedRequest(segments, method, query, body, trailingSlash,
            expectedSession = auth).getOrThrow()
        verify()
        return response
    }

    private suspend fun data(
        segments: List<String>, query: List<Pair<String, String>> = emptyList(), envelope: Boolean = true,
    ): JsonElement {
        val response = request(segments, query = query)
        return PluginMenuProtocol.checked(response.status, response.body, envelope)
    }

    private suspend fun changed() {
        verify()
        check(repository.invalidatePluginMenuCaches(auth!!)) { "请求所属会话已切换" }
    }

    private suspend fun mutate(segments: List<String>, method: String, body: String? = null) {
        val response = request(segments, method, body = body)
        PluginMenuProtocol.checked(response.status, response.body, envelope = true)
        changed()
    }

    suspend fun capabilities(pluginId: String): Result<PluginRuntimeCapabilitiesDto> = result {
        PluginMenuProtocol.capabilities(data(listOf("plugin", "runtime", "capabilities"),
            query = listOf("plugin_id" to id(pluginId))))
    }

    suspend fun summary(pluginId: String): Result<PluginDataSummaryDto> = result {
        val clean = id(pluginId)
        PluginMenuProtocol.summary(data(listOf("plugin", "runtime", clean, "data", "summary")), clean)
    }

    suspend fun overview(pluginId: String): Result<PluginInstanceOverviewDto> = result {
        val clean = sourceId(pluginId)
        val levels = data(listOf("plugin", "loglevel", clean))
        val overlay = try {
            val response = request(listOf("plugin"), query = listOf("state" to "installed"), trailingSlash = true)
            PluginMenuProtocol.checked(response.status, response.body, envelope = false)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            verify()
            null
        }
        val initial = PluginMenuProtocol.overview(levels, overlay, clean)
        if (initial.instances.none { !it.enabledStateKnown }) initial else {
            val stopped = try {
                PluginMenuProtocol.restorable(data(listOf("plugin", "clone", clean, "restorable"), envelope = false))
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                verify()
                null
            }
            PluginMenuProtocol.overview(levels, overlay, clean, stopped)
        }
    }

    suspend fun defaultInstance(pluginId: String, instanceId: String, isDefault: Boolean): Result<Unit> = result {
        mutate(listOf("plugin", "instances", sourceId(pluginId), id(instanceId), "default_target"),
            if (isDefault) "PUT" else "DELETE")
    }

    suspend fun enabled(instanceId: String, enabled: Boolean): Result<Unit> = result {
        mutate(listOf("plugin", "instance", id(instanceId), "enabled"), "POST",
            buildJsonObject { put("enabled", enabled) }.toString())
    }

    suspend fun logLevel(pluginId: String, instanceId: String, level: String?, expiresAt: String?): Result<Unit> = result {
        val segments = listOf("plugin", "loglevel", sourceId(pluginId), id(instanceId))
        val body = if (level != null) {
            val normalized = level.trim().uppercase()
            require(normalized in setOf("DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL")) { "不支持的日志等级" }
            if (expiresAt != null) {
                require(runCatching { OffsetDateTime.parse(expiresAt) }.isSuccess) { "失效时间必须是带时区的 ISO-8601 时间" }
            }
            buildJsonObject {
                put("level", normalized)
                put("expires_at", expiresAt?.let(::JsonPrimitive) ?: JsonNull)
            }.toString()
        } else null
        mutate(segments, if (level == null) "DELETE" else "PUT", body)
    }

    suspend fun restorable(pluginId: String): Result<List<PluginRestorableInstanceDto>> = result {
        // 后端此端点是裸数组，不是 Response<List>；无分页参数取得完整可恢复列表。
        PluginMenuProtocol.restorable(data(listOf("plugin", "clone", sourceId(pluginId), "restorable"), envelope = false))
    }

    suspend fun clone(pluginId: String, payload: PluginCloneRequestDto): Result<PluginCloneOutcomeDto> = result {
        val clean = sourceId(pluginId)
        val suffix = payload.suffix?.trim()?.takeIf { it.isNotEmpty() }
        require(suffix == null || (suffix.length <= 20 && suffix.matches(Regex("^[A-Za-z0-9]+$")))) {
            "分身后缀只能包含至多 20 位 ASCII 字母或数字"
        }
        val body = buildJsonObject {
            put("suffix", suffix?.let(::JsonPrimitive) ?: JsonNull)
            put("name", payload.name.trim())
            put("description", payload.description.trim())
            put("icon", payload.icon?.trim()?.let(::JsonPrimitive) ?: JsonNull)
            put("restore_previous", payload.restorePrevious)
        }.toString()
        val response = request(listOf("plugin", "clone", clean), "POST", body = body)
        val outcome = PluginMenuProtocol.cloneOutcome(response.status, response.body)
        changed()
        outcome
    }

    suspend fun about(pluginId: String, repoUrl: String, installed: Boolean, sourcePluginId: String): Result<PluginAboutDto> = result {
        val clean = id(pluginId)
        val documentationId = id(sourcePluginId)
        val detail = if (installed) PluginMenuProtocol.objectData(data(listOf("plugin", "history", clean),
            query = listOf("force" to "true"), envelope = false)) else null
        var documentationError: String? = null
        val documentation = try {
            PluginMenuProtocol.objectData(data(listOf("plugin", "readme", documentationId),
                query = listOf("repo_url" to repoUrl), envelope = false))
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            verify()
            // 文档是可选增强，单列错误仍保留已经取得的历史详情；取消、切服和会话失效不得降级。
            documentationError = error.message ?: "插件使用说明入口读取失败"
            null
        }
        PluginMenuProtocol.about(detail, clean, documentation?.let { PluginMenuProtocol.text(it, "url") },
            unavailable = documentation == null).copy(documentationError = documentationError)
    }

    suspend fun releases(pluginId: String, repoUrl: String, force: Boolean): Result<PluginReleasesDto> = result {
        PluginMenuProtocol.releases(data(listOf("plugin", "releases", id(pluginId)),
            query = listOf("repo_url" to repoUrl, "force" to force.toString()), envelope = false))
    }

    suspend fun reload(pluginId: String): Result<String> = result {
        val response = request(listOf("plugin", "reload", id(pluginId)), "POST", body = "{}")
        PluginMenuProtocol.checked(response.status, response.body, envelope = true)
        changed()
        (PluginMenuProtocol.root(response.body) as? JsonObject)?.let { PluginMenuProtocol.text(it, "message") }
            ?: "插件已重新加载"
    }

    suspend fun sourceOptions(pluginId: String, force: Boolean): Result<PluginSourceOptionsDto> = result {
        val clean = sourceId(pluginId)
        PluginMenuProtocol.sourceOptions(data(listOf("plugin", "source", clean, "options"),
            query = if (force) listOf("force" to "true") else emptyList(), envelope = false), clean)
    }

    /** 首次绑定走显式安装，换源携带确认时的 CAS revision；均不降级到旧安装接口。 */
    suspend fun sourceInstall(
        pluginId: String, repoUrl: String, expectedRevision: Long?,
    ): Result<PluginSourceInstallOutcomeDto> = result {
        check(auth?.identity?.isSuperuser == true) { "仅管理员可绑定或更换插件仓库" }
        val clean = sourceId(pluginId)
        val repo = PluginMenuProtocol.safeUrl(repoUrl)
        require(repo != null) { "请选择有效的在线仓库，本地来源不能用于在线绑定" }
        require(expectedRevision == null || expectedRevision >= 1L) { "来源版本无效，请重新读取" }
        val body = buildJsonObject {
            put("repo_url", repo)
            if (expectedRevision != null) put("expected_revision", expectedRevision) else put("force", true)
        }.toString()
        val segments = listOf("plugin", "source", clean) + if (expectedRevision == null) listOf("install") else emptyList()
        val response = request(segments, "POST", body = body)
        val data = PluginMenuProtocol.checked(response.status, response.body, envelope = true)
        changed()
        PluginSourceInstallOutcomeDto(
            (data as? JsonObject)?.let { PluginMenuProtocol.boolean(it, "restart_required") } == true,
            (PluginMenuProtocol.root(response.body) as? JsonObject)?.let { PluginMenuProtocol.text(it, "message") })
    }
}
