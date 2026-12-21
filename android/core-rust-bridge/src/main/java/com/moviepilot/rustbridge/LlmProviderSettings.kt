package com.moviepilot.rustbridge

import java.net.URI
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put

/** LLM 提供商授权状态摘要（对齐后端 `LLMAuthStatus`）。 */
data class LlmAuthStatus(
    val connected: Boolean = false,
    val type: String? = null,
    val label: String? = null,
    val expiresAt: Double? = null,
    val updatedAt: Double? = null,
) {
    companion object {
        /** 解析授权状态 JSON，兼容数字与字符串形式 Unix 秒级时间戳。 */
        fun fromJson(obj: JsonObject?): LlmAuthStatus {
            if (obj == null) return LlmAuthStatus()
            return LlmAuthStatus(
                connected = obj.optBool("connected") ?: false,
                type = obj.optString("type"),
                label = obj.optString("label"),
                expiresAt = obj.optTimestamp("expires_at"),
                updatedAt = obj.optTimestamp("updated_at"),
            )
        }
    }
}

/** LLM 提供商交互授权方式定义。 */
data class LlmProviderAuthMethod(
    val id: String,
    val type: String,
    val label: String,
    val description: String? = null,
) {
    companion object {
        fun fromJson(obj: JsonObject): LlmProviderAuthMethod? {
            val id = obj.optString("id")?.takeIf { it.isNotBlank() } ?: return null
            return LlmProviderAuthMethod(
                id = id,
                type = obj.optString("type").orEmpty(),
                label = obj.optString("label").orEmpty().ifBlank { id },
                description = obj.optString("description"),
            )
        }
    }
}

/** LLM 提供商预设基础地址。 */
data class LlmProviderUrlPreset(
    val id: String,
    val label: String,
    val value: String,
    val runtime: String? = null,
    val modelListStrategy: String? = null,
) {
    companion object {
        fun fromJson(obj: JsonObject): LlmProviderUrlPreset? {
            val id = obj.optString("id").orEmpty()
            val value = obj.optString("value") ?: return null
            return LlmProviderUrlPreset(
                id = id,
                label = obj.optString("label").orEmpty().ifBlank { value },
                value = value,
                runtime = obj.optString("runtime"),
                modelListStrategy = obj.optString("model_list_strategy"),
            )
        }
    }
}

/** LLM 提供商目录项（对齐后端 `LLMProviderInfo`）。 */
data class LlmProviderInfo(
    val id: String,
    val name: String,
    val runtime: String = "",
    val defaultBaseUrl: String = "",
    val baseUrlPresets: List<LlmProviderUrlPreset> = emptyList(),
    val baseUrlEditable: Boolean = true,
    val requiresBaseUrl: Boolean = false,
    val supportsApiKey: Boolean = true,
    val apiKeyLabel: String? = null,
    val apiKeyHint: String? = null,
    val supportsModelRefresh: Boolean = true,
    val oauthMethods: List<LlmProviderAuthMethod> = emptyList(),
    val description: String? = null,
    val authStatus: LlmAuthStatus = LlmAuthStatus(),
) {
    /** 对齐 Web `showBaseUrlField`：存在交互授权方式时隐藏基础地址与 User-Agent。 */
    val showsBaseUrlField: Boolean get() = oauthMethods.isEmpty()

    companion object {
        fun fromJson(obj: JsonObject): LlmProviderInfo? {
            val id = obj.optString("id")?.takeIf { it.isNotBlank() } ?: return null
            return LlmProviderInfo(
                id = id,
                name = obj.optString("name").orEmpty().ifBlank { id },
                runtime = obj.optString("runtime").orEmpty(),
                defaultBaseUrl = obj.optString("default_base_url").orEmpty(),
                baseUrlPresets = (obj["base_url_presets"] as? JsonArray).orEmpty()
                    .mapNotNull { (it as? JsonObject)?.let(LlmProviderUrlPreset::fromJson) },
                baseUrlEditable = obj.optBool("base_url_editable") ?: true,
                requiresBaseUrl = obj.optBool("requires_base_url") ?: false,
                supportsApiKey = obj.optBool("supports_api_key") ?: true,
                apiKeyLabel = obj.optString("api_key_label"),
                apiKeyHint = obj.optString("api_key_hint"),
                supportsModelRefresh = obj.optBool("supports_model_refresh") ?: true,
                oauthMethods = (obj["oauth_methods"] as? JsonArray).orEmpty()
                    .mapNotNull { (it as? JsonObject)?.let(LlmProviderAuthMethod::fromJson) },
                description = obj.optString("description"),
                authStatus = LlmAuthStatus.fromJson(obj["auth_status"] as? JsonObject),
            )
        }
    }
}

/** 模型支持的服务端工具能力声明。 */
data class LlmServerToolCapability(
    val id: String,
    val requiredApiProtocol: String? = null,
    val clientAdapter: String? = null,
) {
    companion object {
        fun fromJson(obj: JsonObject): LlmServerToolCapability? {
            val id = obj.optString("id")?.takeIf { it.isNotBlank() } ?: return null
            return LlmServerToolCapability(
                id = id,
                requiredApiProtocol = obj.optString("required_api_protocol"),
                clientAdapter = obj.optString("client_adapter"),
            )
        }
    }
}

/** 标准化 LLM 模型目录项。 */
data class LlmModelInfo(
    val id: String,
    val name: String,
    val family: String? = null,
    val contextTokens: Int? = null,
    val contextTokensK: Int? = null,
    val supportsReasoning: Boolean = false,
    val supportsTools: Boolean = false,
    val supportsImageInput: Boolean = false,
    val supportsAudioInput: Boolean = false,
    val source: String? = null,
    val serverTools: List<LlmServerToolCapability> = emptyList(),
) {
    /** 当前模型声明的内置 `web_search` 服务端工具能力。 */
    val builtinWebSearchCapability: LlmServerToolCapability?
        get() = serverTools.firstOrNull { it.id == "web_search" }

    companion object {
        fun fromJson(obj: JsonObject): LlmModelInfo? {
            val id = obj.optString("id")?.takeIf { it.isNotBlank() } ?: return null
            return LlmModelInfo(
                id = id,
                name = obj.optString("name").orEmpty().ifBlank { id },
                family = obj.optString("family"),
                contextTokens = obj.optInt("context_tokens"),
                contextTokensK = obj.optInt("context_tokens_k"),
                supportsReasoning = obj.optBool("supports_reasoning") ?: false,
                supportsTools = obj.optBool("supports_tools") ?: false,
                supportsImageInput = obj.optBool("supports_image_input") ?: false,
                supportsAudioInput = obj.optBool("supports_audio_input") ?: false,
                source = obj.optString("source"),
                serverTools = (obj["server_tools"] as? JsonArray).orEmpty()
                    .mapNotNull { (it as? JsonObject)?.let(LlmServerToolCapability::fromJson) },
            )
        }
    }
}

/** `list_models` 返回的数据载荷。 */
data class LlmModelCatalogData(
    val provider: String? = null,
    val models: List<LlmModelInfo> = emptyList(),
    val authStatus: LlmAuthStatus? = null,
) {
    companion object {
        fun fromJson(obj: JsonObject): LlmModelCatalogData = LlmModelCatalogData(
            provider = obj.optString("provider"),
            models = (obj["models"] as? JsonArray).orEmpty()
                .mapNotNull { (it as? JsonObject)?.let(LlmModelInfo::fromJson) },
            authStatus = (obj["auth_status"] as? JsonObject)?.let(LlmAuthStatus::fromJson),
        )
    }
}

/** LLM 提供商交互授权会话状态。 */
data class LlmProviderAuthSession(
    val sessionId: String,
    val providerId: String? = null,
    val flowType: String? = null,
    val status: String? = null,
    val message: String? = null,
    val authorizeUrl: String? = null,
    val verificationUrl: String? = null,
    val userCode: String? = null,
    val instructions: String? = null,
    val intervalSeconds: Int? = null,
    val expiresAt: Double? = null,
) {
    /** 合并后续轮询返回的局部字段，保留发起阶段的流程类型与验证地址。 */
    fun merging(update: LlmProviderAuthSession): LlmProviderAuthSession = LlmProviderAuthSession(
        sessionId = update.sessionId.ifBlank { sessionId },
        providerId = update.providerId ?: providerId,
        flowType = update.flowType ?: flowType,
        status = update.status ?: status,
        message = update.message ?: message,
        authorizeUrl = update.authorizeUrl ?: authorizeUrl,
        verificationUrl = update.verificationUrl ?: verificationUrl,
        userCode = update.userCode ?: userCode,
        instructions = update.instructions ?: instructions,
        intervalSeconds = update.intervalSeconds ?: intervalSeconds,
        expiresAt = update.expiresAt ?: expiresAt,
    )

    /** 浏览器 OAuth 回调流程使用只读 `auth_status` 查询，避免后端 `poll_auth` 误标失败。 */
    val pollActionName: String
        get() = if (flowType == "oauth_browser") "auth_status" else "poll_auth"

    /** 返回经过协议校验的 `https://` 授权页面地址。 */
    val targetAuthUrl: String?
        get() = validatedAuthUrl(authorizeUrl) ?: validatedAuthUrl(verificationUrl)

    companion object {
        fun fromJson(obj: JsonObject): LlmProviderAuthSession = LlmProviderAuthSession(
            sessionId = obj.optString("session_id").orEmpty(),
            providerId = obj.optString("provider_id"),
            flowType = obj.optString("flow_type"),
            status = obj.optString("status"),
            message = obj.optString("message"),
            authorizeUrl = obj.optString("authorize_url"),
            verificationUrl = obj.optString("verification_url"),
            userCode = obj.optString("user_code"),
            instructions = obj.optString("instructions"),
            intervalSeconds = obj.optInt("interval_seconds"),
            expiresAt = obj.optTimestamp("expires_at"),
        )

        /** 仅允许 `https://` 外部授权地址，防止异常跳转协议。 */
        fun validatedAuthUrl(raw: String?): String? {
            val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            return try {
                val uri = URI(trimmed)
                if (uri.scheme.equals("https", ignoreCase = true) && !uri.host.isNullOrBlank()) trimmed else null
            } catch (_: Exception) {
                null
            }
        }
    }
}

/** LLM 连通性测试结果。 */
data class LlmTestResult(
    val provider: String? = null,
    val model: String? = null,
    val durationMs: Int? = null,
    val replyPreview: String? = null,
) {
    companion object {
        fun fromJson(obj: JsonObject?): LlmTestResult = LlmTestResult(
            provider = obj?.optString("provider"),
            model = obj?.optString("model"),
            durationMs = obj?.optInt("duration_ms"),
            replyPreview = obj?.optString("reply_preview"),
        )
    }
}

/** 冻结一次连通性测试的配置快照，用于构造请求及丢弃过期响应。 */
data class LlmSettingsSnapshot(
    val enabled: Boolean,
    val provider: String,
    val model: String,
    val thinkingLevel: String,
    val apiProtocol: String,
    val webSearchMode: String,
    val apiKey: String,
    val baseUrl: String,
    val useProxy: Boolean,
    val baseUrlPreset: String,
    val userAgent: String,
    val temperature: Double?,
) {
    /** 生成与后端 `llm/manage` `action: "test"` 对齐的 `params` JSON。 */
    fun toTestParams(): JsonObject = buildJsonObject {
        put("enabled", enabled)
        put("model", model)
        put("thinking_level", thinkingLevel)
        put("api_protocol", apiProtocol)
        put("web_search_mode", webSearchMode)
        put("api_key", apiKey)
        put("base_url", baseUrl)
        put("use_proxy", useProxy)
        put("base_url_preset", baseUrlPreset)
        put("user_agent", userAgent)
        if (temperature != null) put("temperature", temperature) else put("temperature", JsonNull)
    }

    /** 对齐 Web `canTestLlm` 判定。 */
    fun canTest(providerConnected: Boolean): Boolean =
        enabled && provider.isNotBlank() && model.isNotBlank() && (apiKey.isNotBlank() || providerConnected)

    companion object {
        /** 从设置草稿构造快照；显式填写的 `0` 温度必须保留。 */
        fun fromDraft(draft: Map<String, String>): LlmSettingsSnapshot = LlmSettingsSnapshot(
            enabled = draft["AI_AGENT_ENABLE"] == "true",
            provider = draft["LLM_PROVIDER"].orEmpty().trim(),
            model = draft["LLM_MODEL"].orEmpty().trim(),
            thinkingLevel = draft["LLM_THINKING_LEVEL"].orEmpty().trim().ifEmpty { "off" },
            apiProtocol = draft["LLM_API_PROTOCOL"].orEmpty().trim().ifEmpty { "auto" },
            webSearchMode = draft["LLM_WEB_SEARCH_MODE"].orEmpty().trim().ifEmpty { "local" },
            apiKey = draft["LLM_API_KEY"].orEmpty().trim(),
            baseUrl = draft["LLM_BASE_URL"].orEmpty().trim(),
            useProxy = draft["LLM_USE_PROXY"] == "true",
            baseUrlPreset = draft["LLM_BASE_URL_PRESET"].orEmpty().trim(),
            userAgent = draft["LLM_USER_AGENT"].orEmpty().trim(),
            temperature = normalizeTemperature(draft["LLM_TEMPERATURE"]),
        )

        /** 留空表示使用模型默认温度（null），合法有限数值原样保留（包括 0）。 */
        fun normalizeTemperature(raw: String?): Double? {
            val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            val parsed = trimmed.toDoubleOrNull() ?: return null
            return if (parsed.isFinite()) parsed else null
        }

        /** 对齐 Web `canRefreshModels` 判定。 */
        fun canRefreshModels(provider: LlmProviderInfo?, draft: Map<String, String>): Boolean {
            if (provider == null || !provider.supportsModelRefresh) return false
            val apiKey = draft["LLM_API_KEY"].orEmpty().trim()
            val baseUrl = draft["LLM_BASE_URL"].orEmpty().trim()
            if (!provider.authStatus.connected && apiKey.isEmpty()) return false
            if (provider.requiresBaseUrl && baseUrl.isEmpty()) return false
            return true
        }

        /** 对齐 Web `showApiProtocolField` 判定。 */
        fun showsApiProtocolField(provider: LlmProviderInfo?, selectedModel: LlmModelInfo?): Boolean {
            if (provider == null) return true
            return provider.runtime == "openai_compatible" ||
                selectedModel?.builtinWebSearchCapability?.requiredApiProtocol == "responses"
        }

        /** 根据 `baseUrl` 在提供商预设中匹配预设标识。 */
        fun matchingPresetId(provider: LlmProviderInfo?, baseUrl: String): String {
            val trimmed = baseUrl.trim()
            return provider?.baseUrlPresets?.firstOrNull { it.value.trim() == trimmed }?.id.orEmpty()
        }
    }
}

/** 外部 MCP 服务器配置（对齐 `GET/POST /api/v1/message/agent/mcp/servers`）。 */
data class AgentMcpServerConfig(
    val id: String = makeId(),
    val name: String = "新的 MCP 服务器",
    val enabled: Boolean = true,
    val transport: String = "stdio",
    val description: String? = null,
    val command: String? = null,
    val args: List<String> = emptyList(),
    val env: Map<String, String> = emptyMap(),
    val url: String? = null,
    val headers: Map<String, String> = emptyMap(),
    val timeout: Int = 30,
    val toolPrefix: String? = null,
    val requireAdmin: Boolean = true,
) {
    /** 序列化为服务端请求 JSON。 */
    fun toJson(): JsonObject = buildJsonObject {
        put("id", id)
        put("name", name.trim().ifEmpty { "未命名服务器" })
        put("enabled", enabled)
        put("transport", transport.ifBlank { "stdio" })
        putOptionalString("description", description)
        putOptionalString("command", command)
        put("args", buildJsonArray { args.forEach { add(JsonPrimitive(it)) } })
        put("env", buildJsonObject { env.forEach { (k, v) -> put(k, v) } })
        putOptionalString("url", url)
        put("headers", buildJsonObject { headers.forEach { (k, v) -> put(k, v) } })
        put("timeout", maxOf(1, timeout))
        putOptionalString("tool_prefix", toolPrefix)
        put("require_admin", requireAdmin)
    }

    companion object {
        fun makeId(): String = "mcp-${System.currentTimeMillis().toString(36)}-${(100000..999999).random()}"

        fun fromJson(obj: JsonObject): AgentMcpServerConfig = AgentMcpServerConfig(
            id = obj.optString("id")?.takeIf { it.isNotBlank() } ?: makeId(),
            name = obj.optString("name").orEmpty().ifBlank { "未命名服务器" },
            enabled = obj.optBool("enabled") ?: true,
            transport = obj.optString("transport").orEmpty().ifBlank { "stdio" },
            description = obj.optString("description"),
            command = obj.optString("command"),
            args = (obj["args"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.content },
            env = obj.optStringMap("env"),
            url = obj.optString("url"),
            headers = obj.optStringMap("headers"),
            timeout = maxOf(1, obj.optInt("timeout") ?: 30),
            toolPrefix = obj.optString("tool_prefix"),
            requireAdmin = obj.optBool("require_admin") ?: true,
        )

        /** 将键值字典序列化为多行 `KEY=VALUE` 文本。 */
        fun dictToLines(dict: Map<String, String>): String =
            dict.keys.sorted().joinToString("\n") { "$it=${dict[it].orEmpty()}" }

        /** 将多行 `KEY=VALUE` 文本解析为字典，忽略空行与空键。 */
        fun linesToDict(text: String): Map<String, String> {
            val result = linkedMapOf<String, String>()
            for (rawLine in text.lineSequence()) {
                val line = rawLine.trim()
                if (line.isEmpty()) continue
                val sep = line.indexOf('=')
                if (sep >= 0) {
                    val key = line.substring(0, sep).trim()
                    if (key.isEmpty()) continue
                    result[key] = line.substring(sep + 1).trim()
                } else {
                    result[line] = ""
                }
            }
            return result
        }
    }
}

/** MCP 测试返回的工具摘要。 */
data class AgentMcpToolInfo(
    val name: String,
    val agentToolName: String,
    val description: String? = null,
) {
    companion object {
        fun fromJson(obj: JsonObject): AgentMcpToolInfo = AgentMcpToolInfo(
            name = obj.optString("name").orEmpty(),
            agentToolName = obj.optString("agent_tool_name").orEmpty(),
            description = obj.optString("description"),
        )
    }
}

/** MCP 测试结果载荷。 */
data class AgentMcpTestResult(
    val message: String? = null,
    val tools: List<AgentMcpToolInfo> = emptyList(),
) {
    companion object {
        fun fromJson(obj: JsonObject?): AgentMcpTestResult = AgentMcpTestResult(
            message = obj?.optString("message"),
            tools = (obj?.get("tools") as? JsonArray).orEmpty()
                .mapNotNull { (it as? JsonObject)?.let(AgentMcpToolInfo::fromJson) },
        )
    }
}

private fun JsonObject.optString(key: String): String? {
    val element = this[key] ?: return null
    if (element == JsonNull) return null
    return (element as? JsonPrimitive)?.content
}

private fun JsonObject.optBool(key: String): Boolean? {
    val primitive = this[key] as? JsonPrimitive ?: return null
    return primitive.booleanOrNull
}

private fun JsonObject.optInt(key: String): Int? {
    val primitive = this[key] as? JsonPrimitive ?: return null
    return primitive.intOrNull ?: primitive.content.toIntOrNull()
}

private fun JsonObject.optTimestamp(key: String): Double? {
    val element = this[key] as? JsonPrimitive ?: return null
    val num = element.doubleOrNull ?: element.content.trim().toDoubleOrNull() ?: return null
    return if (num.isFinite()) num else null
}

private fun JsonObject.optStringMap(key: String): Map<String, String> {
    val obj = this[key] as? JsonObject ?: return emptyMap()
    return obj.mapValues { (_, value) -> (value as? JsonPrimitive)?.content.orEmpty() }
}

private fun kotlinx.serialization.json.JsonObjectBuilder.putOptionalString(key: String, value: String?) {
    val trimmed = value?.trim().orEmpty()
    if (trimmed.isEmpty()) put(key, JsonNull) else put(key, trimmed)
}
