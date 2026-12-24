import Foundation

/// 会话中的工具状态；结构化标志仅用于原生渲染，不写入服务端展示合同。
public struct AgentConversationTool: Codable, Equatable, Sendable, Identifiable {
  public let id: String
  public let toolName: String?
  public var message: String
  public var structured: Bool
  public var status: String

  /// 构造本地工具条目，保留独立的工具调用身份。
  public init(id: String, toolName: String?, message: String, structured: Bool, status: String) {
    self.id = id
    self.toolName = toolName
    self.message = message
    self.structured = structured
    self.status = status
  }

  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey {
    case id, message, status, structured, text
    case toolName = "tool_name"
    case toolID = "tool_id"
    case toolCallID = "tool_call_id"
  }

  /// 读取服务端工具，不过滤空正文，避免改变有序片段引用的下标。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id =
      try c.decodeIfPresent(String.self, forKey: .id)
      ?? c.decodeIfPresent(String.self, forKey: .toolID)
      ?? c.decode(String.self, forKey: .toolCallID)
    toolName = try c.decodeIfPresent(String.self, forKey: .toolName)
    message =
      try c.decodeIfPresent(String.self, forKey: .message)
      ?? c.decodeIfPresent(String.self, forKey: .text) ?? ""
    status = try c.decodeIfPresent(String.self, forKey: .status) ?? "done"
    structured = try c.decodeIfPresent(Bool.self, forKey: .structured) ?? (toolName != nil)
  }

  /// 仅保存后端工具模型接收的字段。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(toolName, forKey: .toolName)
    try c.encode(message, forKey: .message)
    try c.encode(status, forKey: .status)
  }

  public var displayText: String {
    let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? (toolName ?? "调用工具") : trimmed
  }
}

/// 消息的有序片段，保留工具段的可选正文和显式空数组语义。
public struct AgentConversationSegment: Codable, Equatable, Sendable {
  /// 渲染器使用的片段种类。
  public enum Kind: Equatable, Sendable {
    case text(String)
    case tool(Int)
  }
  public let kind: Kind
  private let toolContent: String?

  /// 创建文本增量片段。
  public static func text(_ text: String) -> Self { Self(kind: .text(text), toolContent: nil) }
  /// 创建工具调用片段。
  public static func tool(_ index: Int) -> Self { Self(kind: .tool(index), toolContent: nil) }

  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey { case type, content, toolIndex }

  /// 保存片段内容而不对合法空文本进行裁剪。
  private init(kind: Kind, toolContent: String?) {
    self.kind = kind
    self.toolContent = toolContent
  }

  /// 读取完整的后端片段，非法片段导致历史读取失败而不是被静默丢弃。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .type) {
    case "text":
      kind = .text(try c.decode(String.self, forKey: .content))
      toolContent = nil
    case "tool":
      let index = try c.decode(Int.self, forKey: .toolIndex)
      guard index >= 0 else {
        throw DecodingError.dataCorruptedError(
          forKey: .toolIndex, in: c, debugDescription: "工具下标不能为负")
      }
      kind = .tool(index)
      toolContent = try c.decodeIfPresent(String.self, forKey: .content)
    default:
      throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "未知片段种类")
    }
  }

  /// 可空字段省略与服务端 exclude_none 的保存语义一致。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch kind {
    case .text(let text):
      try c.encode("text", forKey: .type)
      try c.encode(text, forKey: .content)
    case .tool(let index):
      try c.encode("tool", forKey: .type)
      try c.encode(index, forKey: .toolIndex)
      try c.encodeIfPresent(toolContent, forKey: .content)
    }
  }
}

/// 展示附件的完整合同，上传引用、摘要和本地路径均参与历史保存。
public struct AgentConversationAttachment: Codable, Equatable, Sendable, Identifiable {
  public var id: String { url }
  public let kind: String
  public let url: String
  public let downloadURL: String?
  public let name: String?
  public let mimeType: String?
  public let size: Int?
  public let sha256: String?
  public let ref: String?
  public let localPath: String?
  public let status: String?

  /// 保存上传或事件返回的所有附件元数据。
  public init(
    kind: String, url: String, downloadURL: String?, name: String?, mimeType: String?, size: Int?,
    sha256: String?, ref: String? = nil, localPath: String? = nil, status: String? = nil
  ) {
    self.kind = kind
    self.url = url
    self.downloadURL = downloadURL
    self.name = name
    self.mimeType = mimeType
    self.size = size
    self.sha256 = sha256
    self.ref = ref
    self.localPath = localPath
    self.status = status
  }

  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey {
    case kind, url, name, size, sha256, ref, status
    case downloadURL = "download_url"
    case mimeType = "mime_type"
    case localPath = "local_path"
  }
  public var isImage: Bool {
    kind.lowercased() == "image" || mimeType?.lowercased().hasPrefix("image/") == true
  }
  public var isAudio: Bool {
    kind.lowercased() == "audio" || mimeType?.lowercased().hasPrefix("audio/") == true
  }
  public var displayName: String {
    name.flatMap { $0.isEmpty ? nil : $0 } ?? (isImage ? "图片" : (isAudio ? "语音消息" : "文件附件"))
  }
  public var formattedSize: String? {
    guard let size, size > 0 else { return nil }
    return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
  }
}

/// 选择按钮的完整展示及回调数据。
public struct AgentConversationChoiceButton: Codable, Equatable, Sendable {
  public let label: String
  public let callbackData: String
  public let description: String?
  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey {
    case label, description
    case callbackData = "callback_data"
  }
}

/// 保留选择卡的已选状态、值和说明，避免历史恢复后再次展示为待选。
public struct AgentConversationChoice: Codable, Equatable, Sendable, Identifiable {
  public let id: String
  public let title: String?
  public let prompt: String
  public let buttons: [AgentConversationChoiceButton]
  public let buttonRows: [[AgentConversationChoiceButton]]
  public var status: String?
  public var selectedLabel: String?
  public var selectedValue: String?
  public var selectedDescription: String?
  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey {
    case id, title, prompt, buttons, status
    case buttonRows = "button_rows"
    case selectedLabel = "selected_label"
    case selectedValue = "selected_value"
    case selectedDescription = "selected_description"
  }

  /// 接纳服务端确认后的完整卡片反馈，省略的可选显示字段由调用者保留原值。
  public init(
    id: String, title: String?, prompt: String, buttons: [AgentConversationChoiceButton],
    buttonRows: [[AgentConversationChoiceButton]], status: String?, selectedLabel: String?,
    selectedValue: String?, selectedDescription: String?
  ) {
    self.id = id
    self.title = title
    self.prompt = prompt
    self.buttons = buttons
    self.buttonRows = buttonRows
    self.status = status
    self.selectedLabel = selectedLabel
    self.selectedValue = selectedValue
    self.selectedDescription = selectedDescription
  }

  /// 缺省展示字段使用后端相同默认值，非空选择数据完整保留。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decodeIfPresent(String.self, forKey: .title)
    prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
    buttons = try c.decodeIfPresent([AgentConversationChoiceButton].self, forKey: .buttons) ?? []
    buttonRows =
      try c.decodeIfPresent([[AgentConversationChoiceButton]].self, forKey: .buttonRows) ?? []
    status = try c.decodeIfPresent(String.self, forKey: .status)
    selectedLabel = try c.decodeIfPresent(String.self, forKey: .selectedLabel)
    selectedValue = try c.decodeIfPresent(String.self, forKey: .selectedValue)
    selectedDescription = try c.decodeIfPresent(String.self, forKey: .selectedDescription)
  }
}

/// 原生界面和服务端读写共用的唯一消息模型；UI 身份与服务端身份分别保存。
public struct AgentConversationMessage: Codable, Equatable, Sendable, Identifiable {
  public private(set) var id: String
  public var wireID: String
  public let role: String
  public let createdAt: Double
  public var content: String
  public var status: String
  public var tools: [AgentConversationTool]
  public var segments: [AgentConversationSegment]
  public var attachments: [AgentConversationAttachment]
  public var choices: [AgentConversationChoice]
  public var choiceSelection: JSONValue?
  public var steeringMessageID: String?
  public var thinking: Bool?
  public var thinkingStartedAt: Double?
  public var thinkingElapsedMs: Double?
  public var isProtected: Bool
  /// 仅用于内存恢复，服务端消息和持久化快照不携带客户端轮次。
  var localTurnID: String?
  public var isUser: Bool { role == "user" }
  public var hasVisibleContent: Bool {
    !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !tools.isEmpty
      || !attachments.isEmpty || !choices.isEmpty || isProtected
  }

  /// 构造本地消息；时间在创建时确定，保存历史不会重新生成。
  public init(
    id: String, isUser: Bool, content: String, tools: [AgentConversationTool],
    segments: [AgentConversationSegment], attachments: [AgentConversationAttachment],
    choices: [AgentConversationChoice], isProtected: Bool,
    createdAt: Double = Date().timeIntervalSince1970 * 1000, status: String = "done",
    choiceSelection: JSONValue? = nil
  ) {
    self.id = id
    wireID = id
    role = isUser ? "user" : "assistant"
    self.createdAt = createdAt
    self.content = content
    self.status = status
    self.tools = tools
    self.segments = segments
    self.attachments = attachments
    self.choices = choices
    self.isProtected = isProtected
    self.choiceSelection = choiceSelection
  }

  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey {
    case id, role, content, createdAt, status, tools, segments, attachments, choices, thinking
    case choiceSelection = "choice_selection"
    case steeringMessageID = "steering_message_id"
    case thinkingStartedAt = "thinking_started_at"
    case thinkingElapsedMs = "thinking_elapsed_ms"
  }

  /// 读取历史正文，显式空 segments 保持为空；字段类型错误直接报告读取失败。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    wireID = try c.decode(String.self, forKey: .id)
    id = wireID
    role = try c.decode(String.self, forKey: .role)
    createdAt = try c.decode(Double.self, forKey: .createdAt)
    content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
    status = try c.decodeIfPresent(String.self, forKey: .status) ?? "done"
    tools = try c.decodeIfPresent([AgentConversationTool].self, forKey: .tools) ?? []
    segments =
      try c.decodeIfPresent([AgentConversationSegment].self, forKey: .segments)
      ?? Self.legacySegments(content: content, tools: tools)
    attachments =
      try c.decodeIfPresent([AgentConversationAttachment].self, forKey: .attachments) ?? []
    choices = try c.decodeIfPresent([AgentConversationChoice].self, forKey: .choices) ?? []
    choiceSelection = try c.decodeIfPresent(JSONValue.self, forKey: .choiceSelection)
    steeringMessageID = try c.decodeIfPresent(String.self, forKey: .steeringMessageID)
    thinking = try c.decodeIfPresent(Bool.self, forKey: .thinking)
    thinkingStartedAt = try c.decodeIfPresent(Double.self, forKey: .thinkingStartedAt)
    thinkingElapsedMs = try c.decodeIfPresent(Double.self, forKey: .thinkingElapsedMs)
    isProtected = false
  }

  /// 保存服务端身份和原始业务数据，本地隐私标志不进入服务端消息。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(wireID, forKey: .id)
    try c.encode(role, forKey: .role)
    try c.encode(content, forKey: .content)
    try c.encode(createdAt, forKey: .createdAt)
    try c.encode(status, forKey: .status)
    try c.encode(tools, forKey: .tools)
    try c.encode(segments, forKey: .segments)
    try c.encode(attachments, forKey: .attachments)
    try c.encode(choices, forKey: .choices)
    try c.encodeIfPresent(choiceSelection, forKey: .choiceSelection)
    try c.encodeIfPresent(steeringMessageID, forKey: .steeringMessageID)
    try c.encodeIfPresent(thinking, forKey: .thinking)
    try c.encodeIfPresent(thinkingStartedAt, forKey: .thinkingStartedAt)
    try c.encodeIfPresent(thinkingElapsedMs, forKey: .thinkingElapsedMs)
  }

  /// 同会话历史恢复沿用已经展示的行身份，不把 wire 身份重新当作 UI 身份。
  mutating func retainUIIdentity(_ id: String) {
    self.id = id
  }

  /// 旧版消息没有 segments 时，按后端工具在前、正文在后的约定兼容恢复。
  public static func legacySegments(content: String, tools: [AgentConversationTool])
    -> [AgentConversationSegment]
  {
    tools.indices.map(AgentConversationSegment.tool) + (content.isEmpty ? [] : [.text(content)])
  }
}

/// 会话历史读取响应；合法空消息与无法解码的响应明确区分。
public struct AgentConversationHistory: Codable, Equatable, Sendable {
  public let sessionID: String
  public let clientSessionID: String?
  public let messages: [AgentConversationMessage]
  public let isProcessing: Bool
  public let access: AgentConversationSessionAccess

  /// 只接受精确会话或服务端显式证明的客户端别名，不凭正文和 UI 身份猜测会话归属。
  public func resolves(requestedSessionID: String) -> Bool {
    !sessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (sessionID == requestedSessionID || clientSessionID == requestedSessionID)
  }

  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey {
    case sessionID = "session_id"
    case clientSessionID = "client_session_id"
    case messages
    case isProcessing = "is_processing"
  }

  /// 未协商的旧服务详情不能接收版本字段，避免绕过回执与展示水位校验。
  public init(from decoder: Decoder) throws {
    let markers = try decoder.container(keyedBy: HistoryMarker.self)
    guard !markers.contains(.metadata) else { throw AgentConversationError.invalidEvent }
    let c = try decoder.container(keyedBy: CodingKeys.self)
    sessionID = try c.decode(String.self, forKey: .sessionID)
    clientSessionID = try c.decodeIfPresent(String.self, forKey: .clientSessionID)
    messages = try c.decode([AgentConversationMessage].self, forKey: .messages)
    isProcessing = try c.decode(Bool.self, forKey: .isProcessing)
    access = try AgentConversationSessionAccess(from: decoder)
  }

  /// 消息正文与公开归属一起往返，保留旧服务缺少归属的兼容语义。
  public func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encode(sessionID, forKey: .sessionID)
    try fields.encodeIfPresent(clientSessionID, forKey: .clientSessionID)
    try fields.encode(messages, forKey: .messages)
    try fields.encode(isProcessing, forKey: .isProcessing)
    try access.encode(to: encoder)
  }

  /// 只用于识别版本边界，不参与旧协议编码。
  private enum HistoryMarker: String, CodingKey { case metadata = "history_meta" }
}

/// 一次主流请求的不可变归属，取消或切换后不能借新会话身份写入。
public struct AgentConversationRunContext: Equatable, Sendable {
  public let scopeID: String
  public let runID: String
  public let sessionID: String
  public let assistantUIID: String
  public let channel: String
  public let generation: Int

  /// 显式携带请求发起时的作用域、流和会话身份。
  public init(
    scopeID: String, runID: String, sessionID: String, assistantUIID: String,
    channel: String = "main", generation: Int = 0
  ) {
    self.scopeID = scopeID
    self.runID = runID
    self.sessionID = sessionID
    self.assistantUIID = assistantUIID
    self.channel = channel
    self.generation = generation
  }
}

/// 事件的应用结果；目标缺失与运输错误必须向调用者报告，不能猜测当前助手。
public enum AgentConversationApplyResult: Equatable, Sendable {
  case applied, ignored, recoveryRequired, unhandled
  case feedback(String, isError: Bool)
  case rejected(String, draft: String?)
}

/// 保护通道的临时展示结果；不实现 Codable，不能进入普通历史或导出。
public struct AgentConversationProtectedDelivery: Equatable, Sendable, Identifiable {
  public let id: String
  public let content: String
}

/// 无网络和界面依赖的生产归约器，消息仅保存在 Store 传入的规范数组中。
public struct AgentConversationAdapter: Sendable {
  public private(set) var scopeID: String
  public private(set) var sessionID: String
  public private(set) var activeRun: AgentConversationRunContext?
  public private(set) var protectedDeliveries: [AgentConversationProtectedDelivery] = []
  var requests: [String: RequestState] = [:]
  var callbackTransactions: [String: AgentConversationCallbackTransaction] = [:]
  var consumedChoices: Set<String> = []
  var readyChoices: [String: AgentConversationFollowUp] = [:]
  var interruptedChoices: [String: [String: AgentConversationFollowUp]] = [:]
  private var nextOrder = 0
  private let clock: @Sendable () -> Double
  private var protectedGeneration = UUID()
  private var protectedPresentationActive = false
  var steeringUsers: [String: String] = [:]
  private var unconfirmed: Set<String> = []
  var histories: [String: AgentHistoryState] = [:]
  /// 供页面明确区分回执缺失、旧服务与会话冲突。
  public private(set) var historyFeedback: AgentHistoryFeedback?

  /// 一条 HTTP 请求的归属和生命周期；不保存第二份消息投影。
  struct RequestState: Sendable {
    let context: AgentConversationRunContext
    let userUIID: String?
    let protectedGeneration: UUID
    var channel = "pending"
    var open = true
    var currentAssistantID: String
    var ownedAssistantIDs: Set<String> = []
    var toolOwners: [String: String] = [:]
    var failed = false
    var clientID: String?
    var controlCandidate = false
    var started = false
    var confirmedSelectionID: String?
    var choice: AgentConversationFollowUp?
  }

  /// 绑定认证作用域和当前会话。
  public init(
    scopeID: String, sessionID: String,
    clock: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 * 1000 }
  ) {
    self.scopeID = scopeID
    self.sessionID = sessionID
    self.clock = clock
  }

  /// 明确替换全部运行，先在唯一消息数组中退役旧请求的活动展示，再登记新主流。
  public mutating func beginRun(
    runID: String = UUID().uuidString, assistantUIID: String,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationRunContext {
    for runID in Array(requests.keys) {
      guard var state = requests[runID] else { continue }
      retire(&state, messages: &messages)
    }
    requests = [:]
    return registerRequest(runID: runID, assistantUIID: assistantUIID, messages: &messages)
  }

  /// 不同运行独立登记；复用运行名时只退役被替换请求拥有的活动展示，保留并行请求。
  public mutating func registerRequest(
    runID: String = UUID().uuidString, assistantUIID: String, userUIID: String? = nil,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationRunContext {
    if var previous = requests[runID] {
      retire(&previous, messages: &messages)
    }
    let context = AgentConversationRunContext(
      scopeID: scopeID, runID: runID, sessionID: sessionID, assistantUIID: assistantUIID,
      generation: nextOrder)
    nextOrder += 1
    if let userUIID, !userUIID.isEmpty { unconfirmed.insert(userUIID) }
    requests[runID] = RequestState(
      context: context, userUIID: userUIID,
      protectedGeneration: protectedGeneration, currentAssistantID: assistantUIID)
    activeRun = context
    return context
  }

  /// 显式取消所有开放请求，只给仍在进行的本地条目写取消状态，不伪装为成功或失败。
  public mutating func cancelRequests(messages: inout [AgentConversationMessage]) {
    for runID in Array(requests.keys) {
      guard var state = requests[runID], state.open else { continue }
      retire(&state, messages: &messages)
      requests[runID] = state
    }
    callbackTransactions = [:]
    readyChoices.removeAll()
    protectedDeliveries = []
    protectedGeneration = UUID()
  }

  /// 请求取消或被替换时仅终止其拥有的活动项，正文、历史及既有成功和失败结果保持原样。
  private mutating func retire(
    _ state: inout RequestState, messages: inout [AgentConversationMessage]
  ) {
    guard state.open else { return }
    finishChoice(&state, interrupted: true)
    state.open = false
    for index in messages.indices where state.ownedAssistantIDs.contains(messages[index].id) {
      if messages[index].status == "streaming" { messages[index].status = "cancelled" }
      if messages[index].thinking != nil { messages[index].thinking = false }
      for tool in messages[index].tools.indices
      where messages[index].tools[tool].status == "running" {
        messages[index].tools[tool].status = "cancelled"
      }
    }
  }

  /// 取消整个会话的登记及回调事务，所有迟到结果失效。
  public mutating func invalidate(sessionID: String? = nil) {
    requests = [:]
    callbackTransactions = [:]
    consumedChoices = []
    readyChoices.removeAll()
    if sessionID == nil { interruptedChoices.removeAll() }
    steeringUsers = [:]
    unconfirmed = []
    activeRun = nil
    protectedDeliveries = []
    protectedGeneration = UUID()
    if let sessionID { self.sessionID = sessionID } else { histories.removeAll() }
  }

  /// 页面退出后清除秘密并撤销现有流的秘密接收资格，普通流仍然有效。
  public mutating func setProtectedPresentationActive(_ active: Bool) {
    if !active {
      protectedDeliveries = []
      protectedGeneration = UUID()
    }
    protectedPresentationActive = active
  }

  /// 判断请求登记是否属于当前会话，终态请求可用于纯快照但不能继续接收事件。
  public func isCurrent(_ context: AgentConversationRunContext) -> Bool {
    guard let request = requests[context.runID] else { return false }
    return context.scopeID == scopeID && context.channel == "main"
      && request.context == context
  }

  /// 只在收到明确终态或显式失败前保持开放。
  public func isRequestOpen(_ context: AgentConversationRunContext) -> Bool {
    isCurrent(context) && requests[context.runID]?.open == true
  }

  /// 页面忙碌状态来自全部请求，而不是某一个 ACK 的结束。
  public var hasOpenRequests: Bool { requests.values.contains { $0.open } }

  /// 只读取已通过生产归属校验并提交的控制通道，页面不能用外来响应头猜测 ACK 身份。
  public func isSteeringRequest(_ context: AgentConversationRunContext) -> Bool {
    isCurrent(context) && requests[context.runID]?.channel == "steering"
  }

  /// 权威历史只能采用精确会话或明确别名；保留已登记请求及选择事务，不隐式重建运行。
  public mutating func adoptHistorySession(
    _ history: AgentConversationHistory, requestedSessionID: String
  ) -> Bool {
    guard sessionID == requestedSessionID,
      history.resolves(requestedSessionID: requestedSessionID)
    else { return false }
    sessionID = history.sessionID
    return true
  }

  /// 根据当前请求的助手归属定位；服务端显式 ID 不能落到历史或另一请求。
  public func messageIndex(
    assistantWireID: String?, context: AgentConversationRunContext,
    messages: [AgentConversationMessage]
  ) -> Int? {
    guard isCurrent(context), let state = requests[context.runID] else { return nil }
    if let assistantWireID, !assistantWireID.isEmpty {
      return messages.firstIndex { $0.wireID == assistantWireID }
    }
    return messages.firstIndex { $0.id == state.currentAssistantID }
  }

  /// 所有 SSE 业务事件使用同一个生产归约入口，响应控制头决定 ACK 的真实身份。
  public mutating func apply(
    eventName: String, data: Data, controlHeader: String? = nil,
    context: AgentConversationRunContext, messages: inout [AgentConversationMessage]
  ) throws -> AgentConversationApplyResult {
    guard isRequestOpen(context), var state = requests[context.runID] else { return .ignored }
    var commitRequestState = false
    defer { if commitRequestState { requests[context.runID] = state } }
    let priorChannel = state.channel
    if let controlHeader, controlHeader.lowercased() == "steering" {
      state.channel = "steering"
    } else if state.channel == "pending" {
      state.channel = "main"
    }
    let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    if raw == "[DONE]" {
      guard state.clientID == nil || state.started else { return .recoveryRequired }
      // 旧协议的运输哨兵也是明确终态，但不伪造消息或正文。
      commitRequestState = true
      close(&state, messages: &messages, failed: false)
      return .ignored
    }
    if raw?.isEmpty != false { return .ignored }
    let value = try JSONSerialization.jsonObject(with: data)
    guard let object = value as? [String: Any] else {
      throw AgentConversationError.invalidEvent
    }
    let named = eventName.lowercased()
    if let suppliedType = object["type"], !(suppliedType is String) {
      throw AgentConversationError.invalidEvent
    }
    let type =
      named == "interaction-protected" ? named : (object["type"] as? String ?? named).lowercased()
    let known = [
      "start", "delta", "tool", "thinking", "choice", "attachment", "message_update", "steering",
      "done", "error", "interaction-protected",
    ]
    guard known.contains(type) else { return .ignored }
    let candidate =
      state.controlCandidate && type == "start" && object["turn"] == nil
      && (state.channel == "steering" || controlHeader?.lowercased() == "secret-confirmation")
    if state.clientID != nil {
      guard state.started || ["start", "error", "interaction-protected"].contains(type) else {
        return .recoveryRequired
      }
      if type == "start", state.started || object["session_id"] as? String != sessionID {
        return .recoveryRequired
      }
    }
    let validated = try AgentConversationEventValidation.validate(
      type, object: object, versioned: state.clientID != nil && !candidate)
    // 未拥有普通助手的真实 ACK 可直接结束；已有助手不能借 steering 头跳过归属检查。
    let acknowledgement =
      state.channel == "steering" && priorChannel != "main" && state.ownedAssistantIDs.isEmpty
      && !messages.contains { $0.role == "assistant" && $0.id == state.currentAssistantID }
    if !acknowledgement, ["done", "error"].contains(type),
      let suppliedID = object["assistant_message_id"]
    {
      guard let wireID = Self.string(suppliedID),
        let index = messages.firstIndex(where: { $0.wireID == wireID }),
        messages[index].role == "assistant",
        messages[index].id == state.currentAssistantID
          || state.ownedAssistantIDs.contains(messages[index].id)
      else { return .recoveryRequired }
    }
    if type == "start", state.channel != "steering",
      let wireID = Self.string(object["assistant_message_id"]),
      let index = messages.firstIndex(where: { $0.wireID == wireID }),
      messages[index].id != state.currentAssistantID
        && !state.ownedAssistantIDs.contains(messages[index].id)
    {
      return .recoveryRequired
    }
    if let turn = validated.turn {
      guard
        bindEvent(
          turn, object: object, state: state, steering: validated.steeringMessage,
          messages: &messages)
      else { return .recoveryRequired }
    }
    if candidate, let id = state.clientID {
      finishHistoryTurn(id)
      if let user = state.userUIID {
        messages.removeAll { $0.id == user }
        unconfirmed.remove(user)
      }
      state.clientID = nil
    }
    if type == "error",
      let rejected = rejectRequest(
        message: Self.errorText(object), context: context, messages: &messages)
    {
      return rejected
    }
    if type == "start" { state.started = true }
    commitRequestState = true
    if type == "interaction-protected" {
      if protectedPresentationActive && state.protectedGeneration == protectedGeneration,
        let content = object["content"] as? String ?? object["message"] as? String,
        !content.isEmpty
      {
        protectedDeliveries.append(.init(id: UUID().uuidString, content: content))
        return .applied
      }
      return .ignored
    }
    if state.channel == "steering" {
      switch type {
      case "start": return .applied
      case "steering":
        if object["status"] as? String == "queued",
          let id = Self.string(object["message_id"]), let userID = state.userUIID
        {
          mergeQueuedUser(id: id, userID: userID, messages: &messages)
          return .feedback("已将追问补充传达给正在执行的智能助手。", isError: false)
        }
        return .ignored
      case "done":
        finishChoice(&state, interrupted: false)
        state.open = false
        return .applied
      case "error":
        finishChoice(&state, interrupted: true)
        state.open = false
        return .feedback(Self.errorText(object), isError: true)
      default: return .ignored
      }
    }
    switch type {
    case "start":
      if let wireID = Self.string(object["assistant_message_id"]) {
        guard bindAssistant(wireID, state: &state, messages: &messages) else {
          commitRequestState = false
          return .recoveryRequired
        }
      }
      if let session = Self.string(object["session_id"]) { sessionID = session }
      return .applied
    case "message_update":
      guard let target = object["target_message"] as? [String: Any],
        let targetID = target["id"] as? String,
        let index = messages.firstIndex(where: { $0.wireID == targetID })
      else { return .recoveryRequired }
      var replacement = messages[index]
      replacement.content = target["content"] as? String ?? ""
      replacement.status = target["status"] as? String ?? "done"
      replacement.tools = try Self.array(target["tools"], as: AgentConversationTool.self)
      replacement.attachments = try Self.array(
        target["attachments"], as: AgentConversationAttachment.self)
      replacement.choices = try Self.array(target["choices"], as: AgentConversationChoice.self)
      if let segments = target["segments"] as? [Any] {
        replacement.segments = try Self.decode([AgentConversationSegment].self, segments)
      } else {
        replacement.segments = AgentConversationMessage.legacySegments(
          content: replacement.content, tools: replacement.tools)
      }
      messages[index] = replacement
      return .applied
    case "steering":
      guard object["status"] as? String == "applied" else { return .ignored }
      guard var user = validated.steeringMessage else { throw AgentConversationError.invalidEvent }
      user.localTurnID = validated.turn?.receipt.clientID
      return applySteering(object, user: user, state: &state, messages: &messages)
    case "done":
      let content = Self.string(object["message"]) ?? Self.string(object["content"])
      // 显式身份已通过归属预检，空正文也需认领初始助手；旧协议空终态仍不创建占位。
      if Self.string(object["assistant_message_id"]) != nil || content != nil,
        let index = currentIndex(object, state: &state, messages: &messages)
      {
        if let content, messages[index].content.isEmpty {
          Self.appendText(content, to: &messages[index])
        }
      }
      close(&state, messages: &messages, failed: false)
      return .applied
    case "error":
      let text = Self.errorText(object)
      let index = currentIndex(object, state: &state, messages: &messages)
      if let index, messages[index].content.isEmpty { Self.appendText(text, to: &messages[index]) }
      close(&state, messages: &messages, failed: true)
      return .feedback(text, isError: true)
    case "thinking", "delta", "tool", "attachment", "choice":
      return applyDisplay(
        type, object: object, validated: validated, state: &state, messages: &messages)
    default: return .ignored
    }
  }

  /// HTTP EOF 没有业务终态时报告恢复需求，不能误报成功。
  public mutating func finishRequest(
    context: AgentConversationRunContext, messages: inout [AgentConversationMessage]
  ) -> AgentConversationApplyResult {
    guard isRequestOpen(context) else { return .ignored }
    return failRequest(message: "智能助手连接中断，请重新打开会话记录。", context: context, messages: &messages)
  }

  /// 网络和解码失败只收口本次请求拥有的消息，保留其他并行请求。
  public mutating func failRequest(
    message: String, context: AgentConversationRunContext,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationApplyResult {
    guard isRequestOpen(context), var state = requests[context.runID] else { return .ignored }
    close(&state, messages: &messages, failed: true)
    requests[context.runID] = state
    return .feedback(message, isError: true)
  }

  /// 仅在服务端明确拒绝且从未准入时撤销本轮回执等待；文本退回草稿，附件保留在本地失败行中。
  public mutating func rejectRequest(
    message: String, context: AgentConversationRunContext,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationApplyResult? {
    guard isRequestOpen(context), var state = requests[context.runID], !state.started,
      state.ownedAssistantIDs.isEmpty, state.choice == nil, !state.controlCandidate,
      let clientID = state.clientID, let history = histories[sessionID],
      history.pending.contains(clientID), history.servers[clientID] == nil,
      let userID = state.userUIID,
      let index = messages.firstIndex(where: {
        $0.id == userID && $0.isUser && $0.localTurnID == clientID
      })
    else { return nil }
    let draft: String?
    if messages[index].attachments.isEmpty && messages[index].choiceSelection == nil {
      draft = messages[index].content
      messages.remove(at: index)
      unconfirmed.remove(userID)
    } else {
      draft = nil
      messages[index].localTurnID = nil
      messages[index].status = "error"
    }
    finishHistoryTurn(clientID)
    close(&state, messages: &messages, failed: true)
    requests[context.runID] = state
    return .rejected(message, draft: draft)
  }

  /// 准备阶段失败且尚未分配 client_turn_id 或发出流请求时，撤回纯文本本地占位并返回草稿，避免误标为服务端未确认。
  public mutating func rollbackUnsentRequest(
    context: AgentConversationRunContext, messages: inout [AgentConversationMessage]
  ) -> String? {
    guard isRequestOpen(context), var state = requests[context.runID],
      state.clientID == nil, state.choice == nil
    else { return nil }
    var restoredDraft: String?
    if let userID = state.userUIID,
      let index = messages.firstIndex(where: { $0.id == userID && $0.isUser }),
      messages[index].attachments.isEmpty
    {
      restoredDraft = messages[index].content
      messages.remove(at: index)
      unconfirmed.remove(userID)
    }
    close(&state, messages: &messages, failed: true)
    requests[context.runID] = state
    return restoredDraft
  }

  /// 返回本地尚未被服务端历史确认的消息行，用于会话切换暂存，绝不复制无关历史。
  public func pendingRows(in messages: [AgentConversationMessage]) -> [AgentConversationMessage] {
    messages.filter { unconfirmed.contains($0.id) }
  }

  /// 切回同认证作用域的暂存会话时恢复未确认行，并重新登记其未确认身份。
  public mutating func resumePending(
    _ rows: [AgentConversationMessage], messages: inout [AgentConversationMessage]
  ) {
    messages = rows
    unconfirmed = Set(rows.map(\.id))
  }

  /// 仅在整份快照通过核验后一次提交版本、消息、会话归属及本地分支。
  public mutating func restoreSnapshot(
    _ snapshot: AgentHistorySnapshot, requestedSessionID: String, serverOnly: Bool = false,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationApplyResult {
    historyFeedback = nil
    let detail = snapshot.detail
    guard let metadata = snapshot.metadata else {
      let result = restoreHistory(
        detail, requestedSessionID: requestedSessionID, serverOnly: serverOnly, messages: &messages)
      if result == .applied && !unconfirmed.isEmpty { historyFeedback = .legacy }
      return result
    }
    guard sessionID == requestedSessionID, detail.resolves(requestedSessionID: sessionID),
      sessionID == detail.sessionID
        || (histories[sessionID] == nil && histories[detail.sessionID] == nil)
    else { return .recoveryRequired }
    var state =
      histories[detail.sessionID]
      ?? AgentHistoryState(epoch: metadata.epoch, revision: metadata.revision)
    let same = state.epoch == metadata.epoch
    if !same {
      guard serverOnly else {
        historyFeedback = .epochConflict
        return .recoveryRequired
      }
      state = AgentHistoryState(epoch: metadata.epoch, revision: metadata.revision)
    }
    if AgentHistoryProtocol.older(metadata.revision, than: state.revision) { return .ignored }
    if state.conflicts(with: detail.messages, revision: metadata.revision) {
      historyFeedback = .revisionConflict
      return .recoveryRequired
    }
    guard
      let restored = state.merge(
        detail.messages, metadata: metadata, previous: same ? messages : [],
        local: serverOnly ? [] : pendingRows(in: messages), serverOnly: serverOnly)
    else { return .recoveryRequired }
    if snapshot.hasUnknownReceipt && !serverOnly { historyFeedback = .unknown }
    histories[detail.sessionID] = state
    sessionID = detail.sessionID
    if serverOnly {
      interruptedChoices.removeValue(forKey: sessionID)
    } else {
      let committed = Set(metadata.receipts.filter { $0.commitRevision != nil }.map(\.clientID))
      interruptedChoices[sessionID] = interruptedChoices[sessionID]?.filter { _, command in
        command.turnID.map { !committed.contains($0) } ?? true
      }
    }
    messages = restored.rows
    unconfirmed = restored.pending
    return .applied
  }

  /// 原子恢复服务端历史：仅按精确消息 ID 整行替换，缺席的本地未确认行单独保留；重复 ID、角色冲突或非法别名整次拒绝。
  public mutating func restoreHistory(
    _ history: AgentConversationHistory,
    requestedSessionID: String,
    serverOnly: Bool = false,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationApplyResult {
    guard sessionID == requestedSessionID,
      history.resolves(requestedSessionID: requestedSessionID)
    else { return .recoveryRequired }
    guard histories[sessionID] == nil, histories[history.sessionID] == nil else {
      return .recoveryRequired
    }
    if !serverOnly && (history.isProcessing || !unconfirmed.isEmpty) && history.messages.isEmpty {
      sessionID = history.sessionID
      return .applied
    }
    var previous: [String: AgentConversationMessage] = [:]
    previous.reserveCapacity(messages.count)
    for existing in messages {
      if previous[existing.wireID] != nil { return .recoveryRequired }
      previous[existing.wireID] = existing
    }
    var seenWireIDs: Set<String> = []
    var seenUIIDs: Set<String> = []
    var restored: [AgentConversationMessage] = []
    restored.reserveCapacity(history.messages.count)
    for incoming in history.messages {
      guard seenWireIDs.insert(incoming.wireID).inserted else { return .recoveryRequired }
      var message = incoming
      if let existing = previous[message.wireID] {
        guard existing.role == message.role else { return .recoveryRequired }
        message.retainUIIdentity(existing.id)
      }
      guard seenUIIDs.insert(message.id).inserted else { return .recoveryRequired }
      restored.append(message)
    }
    let local =
      serverOnly
      ? []
      : pendingRows(in: messages).filter { !seenWireIDs.contains($0.wireID) }
    for row in local {
      guard seenUIIDs.insert(row.id).inserted else { return .recoveryRequired }
    }
    sessionID = history.sessionID
    if serverOnly { interruptedChoices.removeValue(forKey: sessionID) }
    messages = restored + local
    unconfirmed = Set(local.map(\.id))
    return .applied
  }

  /// 后台运行初期尚未落盘的空历史不能清除同会话消息；非空旧历史恢复见 restoreHistory。
  public static func restoredMessages(
    from history: AgentConversationHistory, preserving messages: [AgentConversationMessage]
  ) -> [AgentConversationMessage] {
    if history.isProcessing && history.messages.isEmpty { return messages }
    return history.messages.map { message in
      guard let existing = messages.first(where: { $0.wireID == message.wireID }) else {
        return message
      }
      var restored = message
      restored.retainUIIdentity(existing.id)
      return restored
    }
  }

  /// 只编码普通消息；临时秘密没有进入此数组的入口。
  public func snapshot(messages: [AgentConversationMessage], context: AgentConversationRunContext)
    throws -> Data?
  {
    guard isCurrent(context), !sessionID.isEmpty else { return nil }
    let visible = messages.filter { !$0.isProtected }
    let firstUser = visible.first(where: { $0.isUser && !$0.content.isEmpty })?.content ?? "新会话"
    return try JSONEncoder().encode(
      Snapshot(title: String(firstUser.prefix(40)), messages: visible))
  }

  /// start 仅绑定本请求助手，不能把历史或其他主流的气泡抢为当前气泡。
  private mutating func bindAssistant(
    _ wireID: String, state: inout RequestState, messages: inout [AgentConversationMessage]
  ) -> Bool {
    if let existing = messages.firstIndex(where: { $0.wireID == wireID }) {
      guard
        messages[existing].id == state.currentAssistantID
          || state.ownedAssistantIDs.contains(messages[existing].id)
      else { return false }
      state.ownedAssistantIDs.insert(messages[existing].id)
      return true
    }
    if let current = messages.firstIndex(where: { $0.id == state.currentAssistantID }) {
      messages[current].wireID = wireID
      messages[current].localTurnID = state.clientID
    } else {
      var message = Self.assistant(id: state.currentAssistantID, createdAt: clock())
      message.wireID = wireID
      message.localTurnID = state.clientID
      messages.append(message)
      unconfirmed.insert(state.currentAssistantID)
    }
    state.ownedAssistantIDs.insert(state.currentAssistantID)
    return true
  }

  /// 展示增量必须归属本请求；没有显式 ID 的旧协议才使用当前助手。
  private mutating func currentIndex(
    _ object: [String: Any], state: inout RequestState, messages: inout [AgentConversationMessage]
  ) -> Int? {
    if let wireID = Self.string(object["assistant_message_id"]) {
      guard let index = messages.firstIndex(where: { $0.wireID == wireID }),
        messages[index].id == state.currentAssistantID
          || state.ownedAssistantIDs.contains(messages[index].id)
      else { return nil }
      state.ownedAssistantIDs.insert(messages[index].id)
      return index
    }
    if let index = messages.firstIndex(where: { $0.id == state.currentAssistantID }) {
      state.ownedAssistantIDs.insert(messages[index].id)
      return index
    }
    var assistant = Self.assistant(id: state.currentAssistantID, createdAt: clock())
    assistant.localTurnID = state.clientID
    messages.append(assistant)
    unconfirmed.insert(state.currentAssistantID)
    state.ownedAssistantIDs.insert(state.currentAssistantID)
    return messages.count - 1
  }

  /// 在纯消息模型上按顺序消费正文、工具、附件和选择。
  private mutating func applyDisplay(
    _ type: String, object: [String: Any], validated: AgentConversationValidatedEvent,
    state: inout RequestState, messages: inout [AgentConversationMessage]
  ) -> AgentConversationApplyResult {
    var target = object
    let toolID =
      Self.string(object["tool_id"]) ?? Self.string(object["tool_call_id"])
      ?? Self.string(object["id"])
    if type == "tool", object["assistant_message_id"] == nil, let toolID,
      let owner = state.toolOwners[toolID],
      let message = messages.first(where: { $0.id == owner })
    {
      target["assistant_message_id"] = message.wireID
    }
    guard let index = currentIndex(target, state: &state, messages: &messages) else {
      return .recoveryRequired
    }
    switch type {
    case "thinking":
      let thinking = object["status"] as? String == "running"
      messages[index].thinking = thinking
      if thinking {
        messages[index].thinkingStartedAt = object["started_at"] as? Double
        messages[index].thinkingElapsedMs = 0
      } else {
        messages[index].thinkingElapsedMs =
          object["elapsed_ms"] as? Double ?? messages[index].thinkingElapsedMs ?? 0
      }
    case "delta":
      for i in messages[index].tools.indices
      where !messages[index].tools[i].structured && messages[index].tools[i].status == "running" {
        messages[index].tools[i].status = "done"
      }
      if let content = object["content"] as? String ?? object["delta"] as? String ?? object["text"]
        as? String
      {
        Self.appendText(content, to: &messages[index])
      }
    case "tool":
      let status = object["status"] as? String ?? "running"
      let name = Self.string(object["tool_name"])
      let text = (object["message"] as? String ?? name ?? "调用工具").replacingOccurrences(
        of: #"^=>\s*"#, with: "", options: .regularExpression
      ).trimmingCharacters(in: .whitespacesAndNewlines)
      if let toolID {
        let status = ["done", "error"].contains(status) ? status : "running"
        if let i = messages[index].tools.firstIndex(where: { $0.id == toolID }) {
          // 重复 running 不得复活已经结束的工具。
          if messages[index].tools[i].status == "running" {
            messages[index].tools[i].status = status
          }
          if messages[index].tools[i].message.isEmpty { messages[index].tools[i].message = text }
        } else {
          messages[index].tools.append(
            .init(id: toolID, toolName: name, message: text, structured: true, status: status))
          messages[index].segments.append(.tool(messages[index].tools.count - 1))
        }
        state.toolOwners[toolID] = messages[index].id
      } else if status != "done" && status != "error" && !text.isEmpty {
        for i in messages[index].tools.indices
        where !messages[index].tools[i].structured && messages[index].tools[i].status == "running" {
          messages[index].tools[i].status = "done"
        }
        messages[index].tools.append(
          .init(
            id: UUID().uuidString, toolName: name, message: text, structured: false,
            status: "running"))
        messages[index].segments.append(.tool(messages[index].tools.count - 1))
      }
    case "attachment":
      guard let attachment = validated.attachment else { return .recoveryRequired }
      if let old = messages[index].attachments.firstIndex(where: { $0.url == attachment.url }) {
        messages[index].attachments[old] = attachment
      } else {
        messages[index].attachments.append(attachment)
      }
    case "choice":
      guard var choice = validated.choice else { return .recoveryRequired }
      if choice.status == nil { choice.status = "pending" }
      if let old = messages[index].choices.firstIndex(where: { $0.id == choice.id }) {
        messages[index].choices[old] = choice
      } else {
        messages[index].choices.append(choice)
      }
    default: break
    }
    return .applied
  }

  /// 应用点重新安放用户回显并创建 continuation，迟到工具仍归原助手。
  private mutating func applySteering(
    _ object: [String: Any], user incomingUser: AgentConversationMessage, state: inout RequestState,
    messages: inout [AgentConversationMessage]
  ) -> AgentConversationApplyResult {
    guard let steeringID = Self.string(object["message_id"]),
      let continuation = Self.string(object["continuation_message_id"]),
      let old = currentIndex(object, state: &state, messages: &messages)
    else { return .recoveryRequired }
    if messages.contains(where: { $0.wireID == continuation }) { return .ignored }
    let oldID = messages[old].id
    messages[old].status = messages[old].status == "error" ? "error" : "done"
    var user = incomingUser
    user.steeringMessageID = steeringID
    let pendingID =
      user.localTurnID.flatMap { id in messages.first { $0.localTurnID == id && $0.isUser }?.id }
      ?? steeringUsers[steeringID]
    if let pendingID, let local = messages.firstIndex(where: { $0.id == pendingID }) {
      user.retainUIIdentity(messages[local].id)
      messages.remove(at: local)
    }
    steeringUsers[steeringID] = user.id
    guard let relocated = messages.firstIndex(where: { $0.id == oldID }) else {
      return .recoveryRequired
    }
    messages.insert(user, at: relocated + 1)
    let timestamp = (object["createdAt"] as? Double) ?? clock()
    var next = Self.assistant(id: continuation, createdAt: timestamp)
    next.localTurnID = user.localTurnID
    messages.insert(next, at: relocated + 2)
    unconfirmed.insert(user.id)
    unconfirmed.insert(continuation)
    state.currentAssistantID = continuation
    state.ownedAssistantIDs.insert(continuation)
    return .feedback("智能助手已接收你的实时补充指令。", isError: false)
  }

  /// ACK 与 applied 可以任意先后到达，稳定 ID 只关联同一份用户回显。
  private mutating func mergeQueuedUser(
    id: String, userID: String, messages: inout [AgentConversationMessage]
  ) {
    if let existing = messages.firstIndex(where: { $0.steeringMessageID == id }) {
      if messages[existing].id != userID,
        let pending = messages.firstIndex(where: { $0.id == userID })
      {
        unconfirmed.remove(messages[existing].id)
        messages[existing].retainUIIdentity(userID)
        messages.remove(at: pending)
      }
    } else if let pending = messages.firstIndex(where: { $0.id == userID }) {
      messages[pending].steeringMessageID = id
    }
    steeringUsers[id] = userID
  }

  /// 终态只修改本次请求的助手，保留已结束工具和其他请求状态。
  private mutating func close(
    _ state: inout RequestState, messages: inout [AgentConversationMessage], failed: Bool
  ) {
    finishChoice(&state, interrupted: failed)
    state.open = false
    state.failed = failed
    for index in messages.indices where state.ownedAssistantIDs.contains(messages[index].id) {
      messages[index].thinking = messages[index].thinking == nil ? nil : false
      if failed && messages[index].status == "streaming" {
        messages[index].status = "error"
      } else if messages[index].status == "streaming" {
        messages[index].status = "done"
      }
      for tool in messages[index].tools.indices
      where messages[index].tools[tool].status == "running" {
        messages[index].tools[tool].status =
          failed || messages[index].tools[tool].structured ? "error" : "done"
      }
    }
  }

  /// 创建无正文助手占位；只在响应确认为主流后调用。
  private static func assistant(id: String, createdAt: Double)
    -> AgentConversationMessage
  {
    .init(
      id: id, isUser: false, content: "", tools: [], segments: [], attachments: [], choices: [],
      isProtected: false, createdAt: createdAt, status: "streaming")
  }

  /// 文本和有序片段同时推进，工具边界之间的正文不会被重排。
  private static func appendText(_ text: String, to message: inout AgentConversationMessage) {
    guard !text.isEmpty else { return }
    message.content += text
    if case .text(let existing) = message.segments.last?.kind {
      message.segments[message.segments.count - 1] = .text(existing + text)
    } else {
      message.segments.append(.text(text))
    }
  }

  /// 提取非空标识，空白正文的处理不使用此方法。
  private static func string(_ value: Any?) -> String? {
    guard let value = value as? String,
      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return value
  }

  /// 读取业务错误而不把任意对象插入正文。
  private static func errorText(_ object: [String: Any]) -> String {
    object["message"] as? String ?? object["error"] as? String ?? "智能助手执行出错。"
  }

  /// 从事件对象解码实际规范模型。
  private static func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
  }

  /// 替换数组的缺省兼容规则与服务端保持一致。
  private static func array<T: Decodable>(_ value: Any?, as type: T.Type) throws -> [T] {
    guard let value = value as? [Any] else { return [] }
    return try decode([T].self, value)
  }

  /// 服务端展示快照仅包含标题和普通完整消息。
  private struct Snapshot: Encodable {
    let title: String
    let messages: [AgentConversationMessage]
  }
}

/// 事件结构合法 JSON 但不符合会话数据形状。
public enum AgentConversationError: Error, Equatable, Sendable {
  case invalidEvent, invalidCallback
}
