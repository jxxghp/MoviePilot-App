import Foundation
import Testing

@testable import MoviePilotCore

/// 验证 LLM 提供商目录、授权会话、测试快照与 MCP 配置契约。
struct LlmProviderSettingsTests {
  /// 解码供应商目录与模型能力，覆盖字符串时间戳与默认值兼容。
  @Test func decodeProvidersAndModels() throws {
    let providerJSON = """
      [{
        "id": "chatgpt",
        "name": "ChatGPT",
        "runtime": "openai_chatgpt",
        "default_base_url": "",
        "base_url_presets": [],
        "base_url_editable": false,
        "requires_base_url": false,
        "supports_api_key": false,
        "supports_model_refresh": true,
        "oauth_methods": [{"id": "browser_oauth", "type": "oauth_browser", "label": "浏览器授权"}],
        "auth_status": {"connected": true, "label": "demo@example.com", "expires_at": "1735689600"}
      }]
      """.data(using: .utf8)!
    let providers = try JSONDecoder().decode([LlmProviderInfo].self, from: providerJSON)
    #expect(providers.count == 1)
    #expect(!providers[0].showsBaseUrlField)
    #expect(!providers[0].supportsApiKey)
    #expect(providers[0].authStatus.connected)
    #expect(providers[0].authStatus.expiresAt == 1_735_689_600)

    let modelJSON = """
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
      """.data(using: .utf8)!
    let catalog = try JSONDecoder().decode(LlmModelCatalogData.self, from: modelJSON)
    let model = try #require(catalog.models.first)
    #expect(model.contextTokensK == 256)
    #expect(model.builtinWebSearchCapability?.requiredApiProtocol == "responses")
    #expect(
      LlmSettingsSnapshot.showsApiProtocolField(
        provider: LlmProviderInfo(id: "openai", name: "OpenAI", runtime: "openai"),
        selectedModel: model))
    #expect(
      !LlmSettingsSnapshot.showsApiProtocolField(
        provider: LlmProviderInfo(id: "deepseek", name: "DeepSeek", runtime: "deepseek"),
        selectedModel: nil))
  }

  /// 浏览器 OAuth 轮询改用只读 `auth_status`，且仅接受 `https://` 授权地址。
  @Test func authSessionMergingAndUrlValidation() {
    let initial = LlmProviderAuthSession(
      sessionId: "s1",
      providerId: "chatgpt",
      flowType: "oauth_browser",
      status: "pending",
      authorizeUrl: "https://auth.openai.com/oauth/authorize?state=abc"
    )
    let update = LlmProviderAuthSession(sessionId: "s1", status: "authorized", message: "授权成功")
    let merged = initial.merging(update)
    #expect(merged.pollActionName == "auth_status")
    #expect(merged.status == "authorized")
    #expect(merged.targetAuthURL?.host == "auth.openai.com")
    #expect(LlmProviderAuthSession.validatedAuthURL("javascript:alert(1)") == nil)
    #expect(LlmProviderAuthSession.validatedAuthURL("http://insecure.test/auth") == nil)

    let deviceSession = LlmProviderAuthSession(
      sessionId: "s2", flowType: "device_code", status: "pending")
    #expect(deviceSession.pollActionName == "poll_auth")
  }

  /// 测试快照保留显式 0 温度，空值编码为 null，并按 Web 规则判断可测试条件。
  @Test func snapshotAndTestParams() {
    let draft: [String: String] = [
      "AI_AGENT_ENABLE": "true",
      "LLM_PROVIDER": "deepseek",
      "LLM_MODEL": "deepseek-chat",
      "LLM_API_KEY": "",
      "LLM_TEMPERATURE": "0",
      "LLM_USE_PROXY": "true",
    ]
    let snapshot = LlmSettingsSnapshot(draft: draft)
    #expect(!snapshot.canTest(providerConnected: false))
    #expect(snapshot.canTest(providerConnected: true))
    #expect(snapshot.testParams()["temperature"] == .number(0))
    #expect(snapshot.testParams()["api_protocol"] == .string("auto"))
    #expect(snapshot.testParams()["web_search_mode"] == .string("local"))

    let blankTemp = LlmSettingsSnapshot(draft: ["LLM_TEMPERATURE": "   "])
    #expect(blankTemp.testParams()["temperature"] == .null)
  }

  /// 兼容旧思考等级别名，并按音频输入/输出开关控制对应字段可见性。
  @Test func systemPolicyThinkingAliasAndAudioVisibility() throws {
    let env: [String: JSONValue] = [
      "VERSION": .string("3"),
      "AI_AGENT_ENABLE": .bool(true),
      "LLM_THINKING_LEVEL": .string("disabled"),
      "LLM_SUPPORT_AUDIO_INPUT": .bool(false),
      "AUDIO_INPUT_MODEL": .string("gpt-4o-mini-transcribe"),
      "LLM_SUPPORT_AUDIO_OUTPUT": .bool(true),
      "AUDIO_OUTPUT_MODEL": .string("gpt-4o-mini-tts"),
    ]
    let policy = try SystemPolicy(environment: env)
    #expect(policy.initial["LLM_THINKING_LEVEL"] == "off")
    let inputField = try #require(policy.fields.first { $0.key == "AUDIO_INPUT_MODEL" })
    let outputField = try #require(policy.fields.first { $0.key == "AUDIO_OUTPUT_MODEL" })
    #expect(!inputField.visible(in: policy.initial, search: true))
    #expect(outputField.visible(in: policy.initial, search: true))
  }

  /// MCP 环境变量和请求头支持多行 KEY=VALUE 往返解析。
  @Test func mcpDictLinesRoundTrip() {
    let parsed = AgentMcpServerConfig.linesToDict("  ALPHA = 1 \n\nBETA=two=three\nFLAG")
    #expect(parsed == ["ALPHA": "1", "BETA": "two=three", "FLAG": ""])
    let serialized = AgentMcpServerConfig.dictToLines(["B": "2", "A": "1"])
    #expect(serialized == "A=1\nB=2")
  }
}
