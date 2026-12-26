import Foundation

/// LLM 提供商统一管理接口响应信封（对齐后端 `POST /api/v1/llm/manage`）。
public struct LlmManageEnvelope<Payload: Decodable & Sendable>: Decodable, Sendable {
  public let success: Bool
  public let message: String?
  public let data: Payload?

  public init(success: Bool, message: String? = nil, data: Payload? = nil) {
    self.success = success
    self.message = message
    self.data = data
  }
}

/// LLM 提供商授权状态摘要。
public struct LlmAuthStatus: Codable, Sendable, Equatable {
  public let connected: Bool
  public let type: String?
  public let label: String?
  public let expiresAt: Double?
  public let updatedAt: Double?

  enum CodingKeys: String, CodingKey {
    case connected, type, label
    case expiresAt = "expires_at"
    case updatedAt = "updated_at"
  }

  public init(
    connected: Bool = false, type: String? = nil, label: String? = nil,
    expiresAt: Double? = nil, updatedAt: Double? = nil
  ) {
    self.connected = connected
    self.type = type
    self.label = label
    self.expiresAt = expiresAt
    self.updatedAt = updatedAt
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    connected = try container.decodeIfPresent(Bool.self, forKey: .connected) ?? false
    type = try container.decodeIfPresent(String.self, forKey: .type)
    label = try container.decodeIfPresent(String.self, forKey: .label)
    expiresAt = Self.decodeTimestamp(container, forKey: .expiresAt)
    updatedAt = Self.decodeTimestamp(container, forKey: .updatedAt)
  }

  /// 兼容后端返回的整数、浮点数或字符串形式 Unix 秒级时间戳。
  private static func decodeTimestamp(
    _ container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys
  ) -> Double? {
    if let number = try? container.decodeIfPresent(Double.self, forKey: key) {
      return number.isFinite ? number : nil
    }
    if let text = try? container.decodeIfPresent(String.self, forKey: key),
      let parsed = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
      parsed.isFinite
    {
      return parsed
    }
    return nil
  }
}

/// LLM 提供商交互授权方式定义。
public struct LlmProviderAuthMethod: Codable, Sendable, Equatable, Identifiable {
  public let id: String
  public let type: String
  public let label: String
  public let description: String?

  public init(id: String, type: String, label: String, description: String? = nil) {
    self.id = id
    self.type = type
    self.label = label
    self.description = description
  }
}

/// LLM 提供商预设基础地址。
public struct LlmProviderUrlPreset: Codable, Sendable, Equatable, Identifiable {
  public let id: String
  public let label: String
  public let value: String
  public let runtime: String?
  public let modelListStrategy: String?

  enum CodingKeys: String, CodingKey {
    case id, label, value, runtime
    case modelListStrategy = "model_list_strategy"
  }

  public init(
    id: String, label: String, value: String, runtime: String? = nil,
    modelListStrategy: String? = nil
  ) {
    self.id = id
    self.label = label
    self.value = value
    self.runtime = runtime
    self.modelListStrategy = modelListStrategy
  }
}

/// LLM 提供商目录项。
public struct LlmProviderInfo: Codable, Sendable, Equatable, Identifiable {
  public let id: String
  public let name: String
  public let runtime: String
  public let defaultBaseUrl: String
  public let baseUrlPresets: [LlmProviderUrlPreset]
  public let baseUrlEditable: Bool
  public let requiresBaseUrl: Bool
  public let supportsApiKey: Bool
  public let apiKeyLabel: String?
  public let apiKeyHint: String?
  public let supportsModelRefresh: Bool
  public let oauthMethods: [LlmProviderAuthMethod]
  public let description: String?
  public var authStatus: LlmAuthStatus

  enum CodingKeys: String, CodingKey {
    case id, name, runtime, description
    case defaultBaseUrl = "default_base_url"
    case baseUrlPresets = "base_url_presets"
    case baseUrlEditable = "base_url_editable"
    case requiresBaseUrl = "requires_base_url"
    case supportsApiKey = "supports_api_key"
    case apiKeyLabel = "api_key_label"
    case apiKeyHint = "api_key_hint"
    case supportsModelRefresh = "supports_model_refresh"
    case oauthMethods = "oauth_methods"
    case authStatus = "auth_status"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
    runtime = try container.decodeIfPresent(String.self, forKey: .runtime) ?? ""
    defaultBaseUrl = try container.decodeIfPresent(String.self, forKey: .defaultBaseUrl) ?? ""
    baseUrlPresets =
      try container.decodeIfPresent([LlmProviderUrlPreset].self, forKey: .baseUrlPresets) ?? []
    baseUrlEditable = try container.decodeIfPresent(Bool.self, forKey: .baseUrlEditable) ?? true
    requiresBaseUrl = try container.decodeIfPresent(Bool.self, forKey: .requiresBaseUrl) ?? false
    supportsApiKey = try container.decodeIfPresent(Bool.self, forKey: .supportsApiKey) ?? true
    apiKeyLabel = try container.decodeIfPresent(String.self, forKey: .apiKeyLabel)
    apiKeyHint = try container.decodeIfPresent(String.self, forKey: .apiKeyHint)
    supportsModelRefresh =
      try container.decodeIfPresent(Bool.self, forKey: .supportsModelRefresh) ?? true
    oauthMethods =
      try container.decodeIfPresent([LlmProviderAuthMethod].self, forKey: .oauthMethods) ?? []
    description = try container.decodeIfPresent(String.self, forKey: .description)
    authStatus =
      try container.decodeIfPresent(LlmAuthStatus.self, forKey: .authStatus) ?? LlmAuthStatus()
  }

  public init(
    id: String, name: String, runtime: String = "", defaultBaseUrl: String = "",
    baseUrlPresets: [LlmProviderUrlPreset] = [], baseUrlEditable: Bool = true,
    requiresBaseUrl: Bool = false, supportsApiKey: Bool = true, apiKeyLabel: String? = nil,
    apiKeyHint: String? = nil, supportsModelRefresh: Bool = true,
    oauthMethods: [LlmProviderAuthMethod] = [], description: String? = nil,
    authStatus: LlmAuthStatus = LlmAuthStatus()
  ) {
    self.id = id
    self.name = name
    self.runtime = runtime
    self.defaultBaseUrl = defaultBaseUrl
    self.baseUrlPresets = baseUrlPresets
    self.baseUrlEditable = baseUrlEditable
    self.requiresBaseUrl = requiresBaseUrl
    self.supportsApiKey = supportsApiKey
    self.apiKeyLabel = apiKeyLabel
    self.apiKeyHint = apiKeyHint
    self.supportsModelRefresh = supportsModelRefresh
    self.oauthMethods = oauthMethods
    self.description = description
    self.authStatus = authStatus
  }

  /// 对齐 Web `showBaseUrlField`：存在交互授权方式时隐藏基础地址与 User-Agent。
  public var showsBaseUrlField: Bool { oauthMethods.isEmpty }
}

/// 模型支持的服务端工具能力声明。
public struct LlmServerToolCapability: Codable, Sendable, Equatable {
  public let id: String
  public let requiredApiProtocol: String?
  public let clientAdapter: String?

  enum CodingKeys: String, CodingKey {
    case id
    case requiredApiProtocol = "required_api_protocol"
    case clientAdapter = "client_adapter"
  }

  public init(id: String, requiredApiProtocol: String? = nil, clientAdapter: String? = nil) {
    self.id = id
    self.requiredApiProtocol = requiredApiProtocol
    self.clientAdapter = clientAdapter
  }
}

/// 标准化 LLM 模型目录项。
public struct LlmModelInfo: Codable, Sendable, Equatable, Identifiable {
  public let id: String
  public let name: String
  public let family: String?
  public let contextTokens: Int?
  public let inputTokens: Int?
  public let outputTokens: Int?
  public let contextTokensK: Int?
  public let supportsReasoning: Bool
  public let supportsTools: Bool
  public let supportsImageInput: Bool
  public let supportsAudioInput: Bool
  public let transport: String?
  public let source: String?
  public let releaseDate: String?
  public let status: String?
  public let serverTools: [LlmServerToolCapability]

  enum CodingKeys: String, CodingKey {
    case id, name, family, transport, source, status
    case contextTokens = "context_tokens"
    case inputTokens = "input_tokens"
    case outputTokens = "output_tokens"
    case contextTokensK = "context_tokens_k"
    case supportsReasoning = "supports_reasoning"
    case supportsTools = "supports_tools"
    case supportsImageInput = "supports_image_input"
    case supportsAudioInput = "supports_audio_input"
    case releaseDate = "release_date"
    case serverTools = "server_tools"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
    family = try container.decodeIfPresent(String.self, forKey: .family)
    contextTokens = try container.decodeIfPresent(Int.self, forKey: .contextTokens)
    inputTokens = try container.decodeIfPresent(Int.self, forKey: .inputTokens)
    outputTokens = try container.decodeIfPresent(Int.self, forKey: .outputTokens)
    contextTokensK = try container.decodeIfPresent(Int.self, forKey: .contextTokensK)
    supportsReasoning = try container.decodeIfPresent(Bool.self, forKey: .supportsReasoning) ?? false
    supportsTools = try container.decodeIfPresent(Bool.self, forKey: .supportsTools) ?? false
    supportsImageInput =
      try container.decodeIfPresent(Bool.self, forKey: .supportsImageInput) ?? false
    supportsAudioInput =
      try container.decodeIfPresent(Bool.self, forKey: .supportsAudioInput) ?? false
    transport = try container.decodeIfPresent(String.self, forKey: .transport)
    source = try container.decodeIfPresent(String.self, forKey: .source)
    releaseDate = try container.decodeIfPresent(String.self, forKey: .releaseDate)
    status = try container.decodeIfPresent(String.self, forKey: .status)
    serverTools =
      try container.decodeIfPresent([LlmServerToolCapability].self, forKey: .serverTools) ?? []
  }

  public init(
    id: String, name: String, family: String? = nil, contextTokens: Int? = nil,
    inputTokens: Int? = nil, outputTokens: Int? = nil, contextTokensK: Int? = nil,
    supportsReasoning: Bool = false, supportsTools: Bool = false,
    supportsImageInput: Bool = false, supportsAudioInput: Bool = false,
    transport: String? = nil, source: String? = nil, releaseDate: String? = nil,
    status: String? = nil, serverTools: [LlmServerToolCapability] = []
  ) {
    self.id = id
    self.name = name
    self.family = family
    self.contextTokens = contextTokens
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
    self.contextTokensK = contextTokensK
    self.supportsReasoning = supportsReasoning
    self.supportsTools = supportsTools
    self.supportsImageInput = supportsImageInput
    self.supportsAudioInput = supportsAudioInput
    self.transport = transport
    self.source = source
    self.releaseDate = releaseDate
    self.status = status
    self.serverTools = serverTools
  }

  /// 当前模型声明的内置 `web_search` 服务端工具能力。
  public var builtinWebSearchCapability: LlmServerToolCapability? {
    serverTools.first { $0.id == "web_search" }
  }
}

/// `list_models` 返回的数据载荷。
public struct LlmModelCatalogData: Codable, Sendable, Equatable {
  public let provider: String?
  public let models: [LlmModelInfo]
  public let authStatus: LlmAuthStatus?

  enum CodingKeys: String, CodingKey {
    case provider, models
    case authStatus = "auth_status"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    provider = try container.decodeIfPresent(String.self, forKey: .provider)
    models = try container.decodeIfPresent([LlmModelInfo].self, forKey: .models) ?? []
    authStatus = try container.decodeIfPresent(LlmAuthStatus.self, forKey: .authStatus)
  }
}

/// LLM 提供商交互授权会话状态。
public struct LlmProviderAuthSession: Codable, Sendable, Equatable {
  public let sessionId: String
  public let providerId: String?
  public let flowType: String?
  public let status: String?
  public let message: String?
  public let authorizeUrl: String?
  public let verificationUrl: String?
  public let userCode: String?
  public let instructions: String?
  public let intervalSeconds: Int?
  public let expiresAt: Double?

  enum CodingKeys: String, CodingKey {
    case status, message, instructions
    case sessionId = "session_id"
    case providerId = "provider_id"
    case flowType = "flow_type"
    case authorizeUrl = "authorize_url"
    case verificationUrl = "verification_url"
    case userCode = "user_code"
    case intervalSeconds = "interval_seconds"
    case expiresAt = "expires_at"
  }

  public init(
    sessionId: String, providerId: String? = nil, flowType: String? = nil,
    status: String? = nil, message: String? = nil, authorizeUrl: String? = nil,
    verificationUrl: String? = nil, userCode: String? = nil, instructions: String? = nil,
    intervalSeconds: Int? = nil, expiresAt: Double? = nil
  ) {
    self.sessionId = sessionId
    self.providerId = providerId
    self.flowType = flowType
    self.status = status
    self.message = message
    self.authorizeUrl = authorizeUrl
    self.verificationUrl = verificationUrl
    self.userCode = userCode
    self.instructions = instructions
    self.intervalSeconds = intervalSeconds
    self.expiresAt = expiresAt
  }

  /// 合并后续轮询返回的局部字段，避免丢失发起阶段提供的 `flow_type` 与验证地址。
  public func merging(_ update: LlmProviderAuthSession) -> LlmProviderAuthSession {
    LlmProviderAuthSession(
      sessionId: update.sessionId.isEmpty ? sessionId : update.sessionId,
      providerId: update.providerId ?? providerId,
      flowType: update.flowType ?? flowType,
      status: update.status ?? status,
      message: update.message ?? message,
      authorizeUrl: update.authorizeUrl ?? authorizeUrl,
      verificationUrl: update.verificationUrl ?? verificationUrl,
      userCode: update.userCode ?? userCode,
      instructions: update.instructions ?? instructions,
      intervalSeconds: update.intervalSeconds ?? intervalSeconds,
      expiresAt: update.expiresAt ?? expiresAt
    )
  }

  /// 需要打开的外部授权页面（优先 `authorize_url`，其次 `verification_url`）。
  public var targetAuthURL: URL? {
    Self.validatedAuthURL(authorizeUrl) ?? Self.validatedAuthURL(verificationUrl)
  }

  /// 浏览器 OAuth 回调流程使用只读 `auth_status` 查询，避免后端 `poll_auth` 误标失败。
  public var pollActionName: String {
    flowType == "oauth_browser" ? "auth_status" : "poll_auth"
  }

  /// 仅允许 `https://` 外部授权地址，防止异常跳转协议。
  public static func validatedAuthURL(_ raw: String?) -> URL? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty,
      let url = URL(string: trimmed),
      let scheme = url.scheme?.lowercased(),
      scheme == "https",
      url.host?.isEmpty == false
    else { return nil }
    return url
  }
}

/// LLM 连通性测试结果。
public struct LlmTestResult: Codable, Sendable, Equatable {
  public let provider: String?
  public let model: String?
  public let durationMs: Int?
  public let replyPreview: String?

  enum CodingKeys: String, CodingKey {
    case provider, model
    case durationMs = "duration_ms"
    case replyPreview = "reply_preview"
  }
}

/// 冻结一次连通性测试的配置快照，用于构造请求及丢弃过期响应。
public struct LlmSettingsSnapshot: Sendable, Equatable {
  public let enabled: Bool
  public let provider: String
  public let model: String
  public let thinkingLevel: String
  public let apiProtocol: String
  public let webSearchMode: String
  public let apiKey: String
  public let baseUrl: String
  public let useProxy: Bool
  public let baseUrlPreset: String
  public let userAgent: String
  public let temperature: Double?

  /// 从设置草稿构造快照；显式填写的 `0` 温度必须保留。
  public init(draft: [String: String]) {
    enabled = draft["AI_AGENT_ENABLE"] == "true"
    provider = (draft["LLM_PROVIDER"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    model = (draft["LLM_MODEL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let rawThinking = (draft["LLM_THINKING_LEVEL"] ?? "").trimmingCharacters(
      in: .whitespacesAndNewlines)
    thinkingLevel = rawThinking.isEmpty ? "off" : rawThinking
    let rawProtocol = (draft["LLM_API_PROTOCOL"] ?? "").trimmingCharacters(
      in: .whitespacesAndNewlines)
    apiProtocol = rawProtocol.isEmpty ? "auto" : rawProtocol
    let rawSearch = (draft["LLM_WEB_SEARCH_MODE"] ?? "").trimmingCharacters(
      in: .whitespacesAndNewlines)
    webSearchMode = rawSearch.isEmpty ? "local" : rawSearch
    apiKey = (draft["LLM_API_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    baseUrl = (draft["LLM_BASE_URL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    useProxy = draft["LLM_USE_PROXY"] == "true"
    baseUrlPreset = (draft["LLM_BASE_URL_PRESET"] ?? "").trimmingCharacters(
      in: .whitespacesAndNewlines)
    userAgent = (draft["LLM_USER_AGENT"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    temperature = Self.normalizeTemperature(draft["LLM_TEMPERATURE"])
  }

  /// 留空表示使用模型默认温度（nil），合法有限数值原样保留（包括 0）。
  public static func normalizeTemperature(_ raw: String?) -> Double? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty,
      let parsed = Double(trimmed),
      parsed.isFinite
    else { return nil }
    return parsed
  }

  /// 生成与后端 `llm/manage` `action: "test"` 对齐的 `params` 字典。
  public func testParams() -> [String: JSONValue] {
    [
      "enabled": .bool(enabled),
      "model": .string(model),
      "thinking_level": .string(thinkingLevel),
      "api_protocol": .string(apiProtocol),
      "web_search_mode": .string(webSearchMode),
      "api_key": .string(apiKey),
      "base_url": .string(baseUrl),
      "use_proxy": .bool(useProxy),
      "base_url_preset": .string(baseUrlPreset),
      "user_agent": .string(userAgent),
      "temperature": temperature.map(JSONValue.number) ?? .null,
    ]
  }

  /// 对齐 Web `canTestLlm` 判定：启用助手、选定供应商和模型，且已填密钥或已完成授权。
  public func canTest(providerConnected: Bool) -> Bool {
    enabled && !provider.isEmpty && !model.isEmpty && (!apiKey.isEmpty || providerConnected)
  }

  /// 对齐 Web `canRefreshModels` 判定。
  public static func canRefreshModels(
    provider: LlmProviderInfo?, draft: [String: String]
  ) -> Bool {
    guard let provider, provider.supportsModelRefresh else { return false }
    let apiKey = (draft["LLM_API_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let baseUrl = (draft["LLM_BASE_URL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let hasCredential = provider.authStatus.connected || !apiKey.isEmpty
    guard hasCredential else { return false }
    if provider.requiresBaseUrl && baseUrl.isEmpty { return false }
    return true
  }

  /// 对齐 Web `showApiProtocolField` 判定。
  public static func showsApiProtocolField(
    provider: LlmProviderInfo?, selectedModel: LlmModelInfo?
  ) -> Bool {
    guard let provider else { return true }
    return provider.runtime == "openai_compatible"
      || selectedModel?.builtinWebSearchCapability?.requiredApiProtocol == "responses"
  }

  /// 根据 `baseUrl` 在提供商预设中匹配预设标识。
  public static func matchingPresetId(
    in provider: LlmProviderInfo?, baseUrl: String
  ) -> String {
    let trimmed = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    if let matched = provider?.baseUrlPresets.first(where: {
      $0.value.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
    }) {
      return matched.id
    }
    return ""
  }
}

/// 外部 MCP 服务器配置（对齐 `GET/POST /api/v1/message/agent/mcp/servers`）。
public struct AgentMcpServerConfig: Codable, Sendable, Equatable, Identifiable {
  public var id: String
  public var name: String
  public var enabled: Bool
  public var transport: String
  public var description: String?
  public var command: String?
  public var args: [String]
  public var env: [String: String]
  public var url: String?
  public var headers: [String: String]
  public var timeout: Int
  public var toolPrefix: String?
  public var requireAdmin: Bool

  enum CodingKeys: String, CodingKey {
    case id, name, enabled, transport, description, command, args, env, url, headers, timeout
    case toolPrefix = "tool_prefix"
    case requireAdmin = "require_admin"
  }

  public init(
    id: String = Self.makeId(), name: String = "新的 MCP 服务器", enabled: Bool = true,
    transport: String = "stdio", description: String? = nil, command: String? = nil,
    args: [String] = [], env: [String: String] = [:], url: String? = nil,
    headers: [String: String] = [:], timeout: Int = 30, toolPrefix: String? = nil,
    requireAdmin: Bool = true
  ) {
    self.id = id
    self.name = name
    self.enabled = enabled
    self.transport = transport
    self.description = description
    self.command = command
    self.args = args
    self.env = env
    self.url = url
    self.headers = headers
    self.timeout = max(1, timeout)
    self.toolPrefix = toolPrefix
    self.requireAdmin = requireAdmin
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decodeIfPresent(String.self, forKey: .id) ?? Self.makeId()
    name = try container.decodeIfPresent(String.self, forKey: .name) ?? "未命名服务器"
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    transport = try container.decodeIfPresent(String.self, forKey: .transport) ?? "stdio"
    description = try container.decodeIfPresent(String.self, forKey: .description)
    command = try container.decodeIfPresent(String.self, forKey: .command)
    args = try container.decodeIfPresent([String].self, forKey: .args) ?? []
    env = try container.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
    url = try container.decodeIfPresent(String.self, forKey: .url)
    headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
    timeout = max(1, try container.decodeIfPresent(Int.self, forKey: .timeout) ?? 30)
    toolPrefix = try container.decodeIfPresent(String.self, forKey: .toolPrefix)
    requireAdmin = try container.decodeIfPresent(Bool.self, forKey: .requireAdmin) ?? true
  }

  public static func makeId() -> String {
    "mcp-\(String(Int(Date().timeIntervalSince1970), radix: 36))-\(UUID().uuidString.prefix(6).lowercased())"
  }

  /// 将键值字典序列化为多行 `KEY=VALUE` 文本。
  public static func dictToLines(_ dict: [String: String]) -> String {
    dict.keys.sorted().map { "\($0)=\(dict[$0] ?? "")" }.joined(separator: "\n")
  }

  /// 将多行 `KEY=VALUE` 文本解析为字典，忽略空行与空键。
  public static func linesToDict(_ text: String) -> [String: String] {
    var result: [String: String] = [:]
    for rawLine in text.split(whereSeparator: \.isNewline) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty else { continue }
      if let sep = line.firstIndex(of: "=") {
        let key = line[..<sep].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { continue }
        result[key] = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
      } else {
        result[line] = ""
      }
    }
    return result
  }
}

/// MCP 服务器列表接口返回载荷。
public struct AgentMcpServerListData: Codable, Sendable, Equatable {
  public let servers: [AgentMcpServerConfig]
  public init(servers: [AgentMcpServerConfig] = []) { self.servers = servers }
}

/// MCP 测试返回的工具摘要。
public struct AgentMcpToolInfo: Codable, Sendable, Equatable, Identifiable {
  public var id: String { agentToolName }
  public let name: String
  public let agentToolName: String
  public let description: String?

  enum CodingKeys: String, CodingKey {
    case name, description
    case agentToolName = "agent_tool_name"
  }

  public init(name: String, agentToolName: String, description: String? = nil) {
    self.name = name
    self.agentToolName = agentToolName
    self.description = description
  }
}

/// MCP 测试结果载荷。
public struct AgentMcpTestResult: Codable, Sendable, Equatable {
  public let message: String?
  public let tools: [AgentMcpToolInfo]

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    message = try container.decodeIfPresent(String.self, forKey: .message)
    tools = try container.decodeIfPresent([AgentMcpToolInfo].self, forKey: .tools) ?? []
  }

  public init(message: String? = nil, tools: [AgentMcpToolInfo] = []) {
    self.message = message
    self.tools = tools
  }
}
