package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证 Android LLM 提供商目录、授权会话、测试快照与 MCP 配置解析契约。 */
class LlmProviderSettingsTest {
    private val json = Json { ignoreUnknownKeys = true }

    @Test
    fun decodeProvidersAndModels() {
        val providerObj = json.parseToJsonElement(
            """
            {
              "id": "chatgpt",
              "name": "ChatGPT",
              "runtime": "openai_chatgpt",
              "supports_api_key": false,
              "oauth_methods": [{"id": "browser_oauth", "type": "oauth_browser", "label": "浏览器授权"}],
              "auth_status": {"connected": true, "label": "demo@example.com", "expires_at": "1735689600"}
            }
            """.trimIndent()
        ) as JsonObject
        val provider = LlmProviderInfo.fromJson(providerObj)!!
        assertFalse(provider.showsBaseUrlField)
        assertFalse(provider.supportsApiKey)
        assertTrue(provider.authStatus.connected)
        assertEquals(1_735_689_600.0, provider.authStatus.expiresAt!!, 0.0)

        val catalogObj = json.parseToJsonElement(
            """
            {
              "provider": "openai",
              "models": [{
                "id": "gpt-5",
                "name": "GPT-5",
                "context_tokens_k": 256,
                "source": "models.dev",
                "server_tools": [{"id": "web_search", "required_api_protocol": "responses"}]
              }],
              "auth_status": {"connected": false}
            }
            """.trimIndent()
        ) as JsonObject
        val model = LlmModelCatalogData.fromJson(catalogObj).models.single()
        assertEquals(256, model.contextTokensK)
        assertEquals("responses", model.builtinWebSearchCapability?.requiredApiProtocol)
        assertTrue(LlmSettingsSnapshot.showsApiProtocolField(LlmProviderInfo("openai", "OpenAI", runtime = "openai"), model))
        assertFalse(LlmSettingsSnapshot.showsApiProtocolField(LlmProviderInfo("deepseek", "DeepSeek", runtime = "deepseek"), null))
    }

    @Test
    fun authSessionMergingAndUrlValidation() {
        val initial = LlmProviderAuthSession(
            sessionId = "s1",
            providerId = "chatgpt",
            flowType = "oauth_browser",
            status = "pending",
            authorizeUrl = "https://auth.openai.com/oauth/authorize?state=abc",
        )
        val merged = initial.merging(LlmProviderAuthSession(sessionId = "s1", status = "authorized", message = "授权成功"))
        assertEquals("auth_status", merged.pollActionName)
        assertEquals("authorized", merged.status)
        assertEquals("https://auth.openai.com/oauth/authorize?state=abc", merged.targetAuthUrl)
        assertNull(LlmProviderAuthSession.validatedAuthUrl("javascript:alert(1)"))
        assertNull(LlmProviderAuthSession.validatedAuthUrl("http://insecure.test/auth"))

        val deviceSession = LlmProviderAuthSession(sessionId = "s2", flowType = "device_code", status = "pending")
        assertEquals("poll_auth", deviceSession.pollActionName)
    }

    @Test
    fun snapshotPreservesZeroTemperatureAndChecksCredentials() {
        val draft = mapOf(
            "AI_AGENT_ENABLE" to "true",
            "LLM_PROVIDER" to "deepseek",
            "LLM_MODEL" to "deepseek-chat",
            "LLM_API_KEY" to "",
            "LLM_TEMPERATURE" to "0",
            "LLM_USE_PROXY" to "true",
        )
        val snapshot = LlmSettingsSnapshot.fromDraft(draft)
        assertFalse(snapshot.canTest(providerConnected = false))
        assertTrue(snapshot.canTest(providerConnected = true))
        assertEquals(0.0, snapshot.toTestParams()["temperature"]!!.jsonPrimitive.doubleOrNull!!, 0.0)
        assertNull(LlmSettingsSnapshot.normalizeTemperature("  "))
    }

    @Test
    fun systemPolicyNormalizesThinkingLevelAndGatesAudioFields() {
        val env = buildJsonObject {
            put("VERSION", "3")
            put("AI_AGENT_ENABLE", true)
            put("LLM_THINKING_LEVEL", "disabled")
            put("LLM_SUPPORT_AUDIO_INPUT", false)
            put("AUDIO_INPUT_MODEL", "gpt-4o-mini-transcribe")
            put("LLM_SUPPORT_AUDIO_OUTPUT", true)
            put("AUDIO_OUTPUT_MODEL", "gpt-4o-mini-tts")
        }
        val policy = SystemPolicy(Any(), env, kotlinx.serialization.json.JsonArray(emptyList()))
        assertEquals("off", policy.initial["LLM_THINKING_LEVEL"])
        val inputField = policy.fields.first { it.key == "AUDIO_INPUT_MODEL" }
        val outputField = policy.fields.first { it.key == "AUDIO_OUTPUT_MODEL" }
        assertFalse(inputField.visible(policy.initial, search = true))
        assertTrue(outputField.visible(policy.initial, search = true))
    }

    @Test
    fun mcpDictLinesRoundTrip() {
        val parsed = AgentMcpServerConfig.linesToDict("  ALPHA = 1 \n\nBETA=two=three\nFLAG")
        assertEquals(mapOf("ALPHA" to "1", "BETA" to "two=three", "FLAG" to ""), parsed)
        assertEquals("A=1\nB=2", AgentMcpServerConfig.dictToLines(mapOf("B" to "2", "A" to "1")))
    }
}
