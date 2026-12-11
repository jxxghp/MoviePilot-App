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
  fileprivate mutating func retainUIIdentity(_ id: String) {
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
  public let messages: [AgentConversationMessage]
  public let isProcessing: Bool
  /// 将规范属性映射到后端字段名。
  private enum CodingKeys: String, CodingKey {
    case sessionID = "session_id"
    case messages
    case isProcessing = "is_processing"
  }
}

/// 一次主流请求的不可变归属，取消或切换后不能借新会话身份写入。
public struct AgentConversationRunContext: Equatable, Sendable {
  public let scopeID: String
  public let runID: String
  public let sessionID: String
  public let assistantUIID: String
  public let channel: String

  /// 显式携带请求发起时的作用域、流和会话身份。
  public init(
    scopeID: String, runID: String, sessionID: String, assistantUIID: String,
    channel: String = "main"
  ) {
    self.scopeID = scopeID
    self.runID = runID
    self.sessionID = sessionID
    self.assistantUIID = assistantUIID
    self.channel = channel
  }
}

/// 身份事件的应用结果；目标缺失必须触发恢复提示，不能猜测当前助手。
public enum AgentConversationApplyResult: Equatable, Sendable {
  case applied, ignored, recoveryRequired, unhandled
}

/// 无网络和界面依赖的生产适配器，直接修改 Store 使用的规范消息数组。
public struct AgentConversationAdapter: Sendable {
  public private(set) var scopeID: String
  public private(set) var sessionID: String
  public private(set) var activeRun: AgentConversationRunContext?

  /// 绑定认证作用域和当前会话。
  public init(scopeID: String, sessionID: String) {
    self.scopeID = scopeID
    self.sessionID = sessionID
  }

  /// 发起新主流，后续请求不能沿用旧运行的回执。
  public mutating func beginRun(runID: String = UUID().uuidString, assistantUIID: String)
    -> AgentConversationRunContext
  {
    let context = AgentConversationRunContext(
      scopeID: scopeID, runID: runID, sessionID: sessionID, assistantUIID: assistantUIID)
    activeRun = context
    return context
  }

  /// 取消当前运行；切换会话时同时使旧会话的保存边界失效。
  public mutating func invalidate(sessionID: String? = nil) {
    activeRun = nil
    if let sessionID { self.sessionID = sessionID }
  }

  /// 服务器 start 可规范化会话名，运行仍仅接受发起时或规范化后的同一会话。
  public func isCurrent(_ context: AgentConversationRunContext) -> Bool {
    guard let activeRun else { return false }
    return context.channel == "main" && context.scopeID == scopeID
      && context.runID == activeRun.runID
      && context.assistantUIID == activeRun.assistantUIID
      && (context.sessionID == activeRun.sessionID || context.sessionID == sessionID)
  }

  /// 根据明确的 wire 身份路由显示事件；无身份的旧协议才回退本次 UI 占位消息。
  public func messageIndex(
    assistantWireID: String?, context: AgentConversationRunContext,
    messages: [AgentConversationMessage]
  ) -> Int? {
    guard isCurrent(context) else { return nil }
    if let assistantWireID, !assistantWireID.isEmpty {
      return messages.firstIndex { $0.wireID == assistantWireID }
    }
    return messages.firstIndex { $0.id == context.assistantUIID }
  }

  /// 处理身份和完整替换事件，其余事件交还原生页面的既有分支。
  public mutating func apply(
    eventName: String, data: Data, context: AgentConversationRunContext,
    messages: inout [AgentConversationMessage]
  ) throws -> AgentConversationApplyResult {
    guard isCurrent(context) else { return .ignored }
    if String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
      == "[DONE]"
    {
      return .ignored
    }
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return .unhandled
    }
    let type = ((object["type"] as? String) ?? eventName).lowercased()
    switch type {
    case "start":
      if let wireID = object["assistant_message_id"] as? String, !wireID.isEmpty {
        guard let index = messages.firstIndex(where: { $0.id == context.assistantUIID }),
          !messages.contains(where: { $0.id != context.assistantUIID && $0.wireID == wireID })
        else { return .recoveryRequired }
        messages[index].wireID = wireID
      }
      if let session = object["session_id"] as? String, !session.isEmpty { sessionID = session }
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
        replacement.segments = try JSONDecoder().decode(
          [AgentConversationSegment].self, from: JSONSerialization.data(withJSONObject: segments))
      } else {
        replacement.segments = AgentConversationMessage.legacySegments(
          content: replacement.content, tools: replacement.tools)
      }
      messages[index] = replacement
      return .applied
    default: return .unhandled
    }
  }

  /// 后台运行初期尚未落盘的空历史不能清除同会话消息；完成后的合法空历史仍应清空。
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

  /// 仅编码当前运行的展示快照，不执行网络写入；保护通道消息不得持久化。
  public func snapshot(messages: [AgentConversationMessage], context: AgentConversationRunContext)
    throws -> Data?
  {
    guard isCurrent(context), !sessionID.isEmpty else { return nil }
    let visible = messages.filter { !$0.isProtected }
    let firstUser = visible.first(where: { $0.isUser && !$0.content.isEmpty })?.content ?? "新会话"
    return try JSONEncoder().encode(
      Snapshot(title: String(firstUser.prefix(40)), messages: visible))
  }

  /// 解码替换数组，非数组字段按后端空集合默认值处理。
  private static func array<T: Decodable>(_ value: Any?, as type: T.Type) throws -> [T] {
    guard let value = value as? [Any] else { return [] }
    return try JSONDecoder().decode([T].self, from: JSONSerialization.data(withJSONObject: value))
  }

  /// 服务端展示快照仅包含标题和完整消息。
  private struct Snapshot: Encodable {
    let title: String
    let messages: [AgentConversationMessage]
  }
}
