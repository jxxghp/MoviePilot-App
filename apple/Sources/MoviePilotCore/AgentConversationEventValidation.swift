import CoreFoundation
import Foundation

/// 已验证事件的嵌套数据，在任何消息路由或状态修改前完成解码。
struct AgentConversationValidatedEvent: Sendable {
  var attachment: AgentConversationAttachment?
  var choice: AgentConversationChoice?
  var steeringMessage: AgentConversationMessage?
  var turn: AgentHistoryTurn?
}

/// 已知事件的生产边界校验；保留明确的旧协议别名，未知事件由归约器忽略。
enum AgentConversationEventValidation {
  /// 验证合同字段并提前解码嵌套模型，坏事件不会留下半次消息修改。
  static func validate(_ type: String, object source: [String: Any], versioned: Bool = false) throws
    -> AgentConversationValidatedEvent
  {
    var result = AgentConversationValidatedEvent()
    var object = source
    if versioned && (type == "start" || type == "steering") {
      result.turn = try AgentHistoryTurn(
        object.removeValue(forKey: "turn"), steering: type == "steering")
    }
    if let suppliedType = object["type"] as? String, suppliedType != type {
      throw AgentConversationError.invalidEvent
    }
    try string(object, "assistant_message_id", nonempty: true, identity: true)
    switch type {
    case "start":
      try keys(object, allowed: ["session_id"])
      try string(object, "session_id", required: true, nonempty: true, identity: true)
    case "delta":
      try keys(object, allowed: ["content", "delta", "text"])
      for field in ["content", "delta", "text"] { try string(object, field) }
      guard ["content", "delta", "text"].contains(where: { object[$0] != nil }) else {
        throw AgentConversationError.invalidEvent
      }
    case "tool":
      try keys(
        object, allowed: ["tool_id", "tool_call_id", "id", "tool_name", "message", "status"])
      for field in ["tool_id", "tool_call_id", "id"] {
        try string(object, field, nonempty: true, identity: true)
      }
      try string(object, "tool_name", nullable: true)
      try string(object, "message")
      try oneOf(object, "status", values: ["running", "done", "error"])
    case "thinking":
      try keys(object, allowed: ["status", "started_at", "elapsed_ms"])
      try oneOf(object, "status", values: ["running", "done"], required: true)
      try number(object, "started_at")
      try number(object, "elapsed_ms", minimum: 0)
    case "attachment":
      if let nested = object["attachment"] {
        try keys(object, allowed: ["attachment"])
        try attachment(dictionary(nested))
        result.attachment = try decode(AgentConversationAttachment.self, nested)
      } else {
        let legacy = object.filter { !["type", "assistant_message_id"].contains($0.key) }
        try attachment(legacy)
        result.attachment = try decode(AgentConversationAttachment.self, legacy)
      }
    case "choice":
      if let nested = object["choice"] {
        try keys(object, allowed: ["choice"])
        try choice(dictionary(nested))
        result.choice = try decode(AgentConversationChoice.self, nested)
      } else {
        let legacy = object.filter { !["type", "assistant_message_id"].contains($0.key) }
        try choice(legacy)
        result.choice = try decode(AgentConversationChoice.self, legacy)
      }
    case "message_update":
      try keys(object, allowed: ["target_message"])
      try message(dictionary(object["target_message"]), replacement: true)
    case "steering":
      try keys(
        object,
        allowed: [
          "status", "message_id", "content", "display_message", "continuation_message_id",
          "createdAt",
        ])
      try oneOf(object, "status", values: ["queued", "applied"], required: true)
      try string(object, "message_id", required: true, nonempty: true, identity: true)
      try string(object, "content")
      try string(object, "continuation_message_id", nonempty: true, identity: true)
      try number(object, "createdAt")
      if let nested = object["display_message"] {
        try message(dictionary(nested))
        result.steeringMessage = try decode(AgentConversationMessage.self, nested)
      }
      if object["status"] as? String == "applied" {
        guard result.steeringMessage?.isUser == true, object["continuation_message_id"] != nil
        else { throw AgentConversationError.invalidEvent }
      }
    case "done":
      // 旧流可以在 done 上交付最终正文；新后端仅发送 type 和助手身份。
      try keys(object, allowed: ["message", "content"])
      try string(object, "message")
      try string(object, "content")
    case "error":
      try keys(object, allowed: ["message", "error", "message_i18n", "code"])
      for field in ["message", "error", "message_i18n", "code"] { try string(object, field) }
      guard object["message"] != nil || object["error"] != nil else {
        throw AgentConversationError.invalidEvent
      }
    case "interaction-protected":
      try keys(object, allowed: ["content", "message"])
      try string(object, "content")
      try string(object, "message")
      guard object["content"] != nil || object["message"] != nil else {
        throw AgentConversationError.invalidEvent
      }
    default: break
    }
    return result
  }

  /// 校验普通/完整替换消息；segments 非数组是明确保留的后端旧快照兼容规则。
  static func message(_ object: [String: Any], replacement: Bool = false) throws {
    try onlyKeys(
      object,
      allowed: [
        "id", "role", "content", "createdAt", "status", "tools", "segments", "attachments",
        "choices", "choice_selection", "steering_message_id", "thinking", "thinking_started_at",
        "thinking_elapsed_ms",
      ])
    try string(object, "id", required: true, nonempty: true, identity: true)
    try oneOf(object, "role", values: ["user", "assistant", "system"], required: !replacement)
    try number(object, "createdAt", required: !replacement)
    try string(object, "content", required: replacement)
    try string(object, "status", required: replacement)
    try string(object, "steering_message_id", nonempty: true, nullable: true, identity: true)
    if let value = object["thinking"],
      !(value is NSNumber && CFGetTypeID(value as! NSNumber) == CFBooleanGetTypeID())
    {
      throw AgentConversationError.invalidEvent
    }
    try number(object, "thinking_started_at", nullable: true)
    try number(object, "thinking_elapsed_ms")
    for nested in try array(object, "tools", required: replacement) {
      let tool = try dictionary(nested)
      try onlyKeys(
        tool,
        allowed: [
          "id", "tool_id", "tool_call_id", "tool_name", "message", "text", "status", "structured",
        ])
      guard ["id", "tool_id", "tool_call_id"].contains(where: { tool[$0] != nil }) else {
        throw AgentConversationError.invalidEvent
      }
      for field in ["id", "tool_id", "tool_call_id"] {
        try string(tool, field, nonempty: true, identity: true)
      }
      try string(tool, "tool_name", nullable: true)
      try string(tool, "status")
      try string(tool, "message")
      try string(tool, "text")
      guard tool["message"] != nil || tool["text"] != nil else {
        throw AgentConversationError.invalidEvent
      }
      _ = try decode(AgentConversationTool.self, tool)
    }
    for value in try array(object, "attachments", required: replacement) {
      try attachment(dictionary(value))
    }
    for value in try array(object, "choices", required: replacement) {
      try choice(dictionary(value))
    }
    if let segments = object["segments"] as? [Any] {
      for value in segments {
        let segment = try dictionary(value)
        try onlyKeys(segment, allowed: ["type", "content", "toolIndex"])
        try oneOf(segment, "type", values: ["text", "tool"], required: true)
        try string(segment, "content", required: segment["type"] as? String == "text")
        if segment["type"] as? String == "tool" {
          try number(segment, "toolIndex", required: true, minimum: 0, integer: true)
        } else if let value = segment["toolIndex"], !(value is NSNull) {
          throw AgentConversationError.invalidEvent
        }
      }
      _ = try decode([AgentConversationSegment].self, segments)
    } else if !replacement, object["segments"] != nil {
      throw AgentConversationError.invalidEvent
    }
    if let selection = object["choice_selection"], !(selection is NSNull) {
      let selection = try dictionary(selection)
      try string(selection, "choice_id", required: true, nonempty: true, identity: true)
      try onlyKeys(
        selection,
        allowed: [
          "choice_id", "title", "prompt", "buttons", "button_rows", "selected_label",
          "selected_value", "selected_description",
        ])
      var choiceFields = selection.filter { $0.key != "choice_id" }
      choiceFields["id"] = selection["choice_id"]
      try choice(choiceFields)
      _ = try decode(AgentConversationSelection.self, selection)
    }
  }

  /// 校验附件标识、大小与摘要，生成附件没有上传 32 MiB 限制。
  private static func attachment(_ object: [String: Any]) throws {
    try onlyKeys(
      object,
      allowed: [
        "kind", "url", "download_url", "name", "mime_type", "size", "sha256", "ref", "local_path",
        "status",
      ])
    for field in ["kind", "url"] { try string(object, field, required: true, nonempty: true) }
    for field in ["download_url", "mime_type", "ref"] {
      try string(object, field, nonempty: true, nullable: true)
    }
    for field in ["name", "local_path", "status", "sha256"] {
      try string(object, field, nullable: true)
    }
    try number(object, "size", minimum: 0, integer: true, nullable: true)
    if let digest = object["sha256"] as? String,
      digest.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) == nil
    {
      throw AgentConversationError.invalidEvent
    }
    _ = try decode(AgentConversationAttachment.self, object)
  }

  /// 校验按钮行及选择快照，空数组仍是真实空状态。
  private static func choice(_ object: [String: Any]) throws {
    try onlyKeys(
      object,
      allowed: [
        "id", "title", "prompt", "buttons", "button_rows", "status", "selected_label",
        "selected_value", "selected_description",
      ])
    try string(object, "id", required: true, nonempty: true, identity: true)
    for field in ["title", "selected_label", "selected_value", "selected_description"] {
      try string(object, field, nullable: true)
    }
    for field in ["prompt", "status"] { try string(object, field) }
    for value in try array(object, "buttons") { try button(dictionary(value)) }
    for row in try array(object, "button_rows") {
      guard let buttons = row as? [Any] else { throw AgentConversationError.invalidEvent }
      for value in buttons { try button(dictionary(value)) }
    }
    _ = try decode(AgentConversationChoice.self, object)
  }

  /// 按钮标签和回调值必须是非空字符串。
  private static func button(_ object: [String: Any]) throws {
    try onlyKeys(object, allowed: ["label", "callback_data", "description"])
    for field in ["label", "callback_data"] {
      try string(object, field, required: true, nonempty: true)
    }
    try string(object, "description", nullable: true)
  }

  /// 事件公共字段可省略于命名事件，未声明的字段不能被静默忽略。
  private static func keys(_ object: [String: Any], allowed: Set<String>) throws {
    try onlyKeys(object, allowed: allowed.union(["type", "assistant_message_id"]))
  }

  /// 字段白名单与共享合同保持同一边界，兼容别名单独在对应对象列出。
  private static func onlyKeys(_ object: [String: Any], allowed: Set<String>) throws {
    guard Set(object.keys).isSubset(of: allowed) else { throw AgentConversationError.invalidEvent }
  }

  /// 必需字符串与合法 null 显式区分；身份拒绝纯空白但保留原始精确值，显示文本不裁剪。
  private static func string(
    _ object: [String: Any], _ key: String, required: Bool = false, nonempty: Bool = false,
    nullable: Bool = false, identity: Bool = false
  ) throws {
    guard let value = object[key] else {
      if required { throw AgentConversationError.invalidEvent }
      return
    }
    if nullable && value is NSNull { return }
    guard let value = value as? String, !nonempty || !value.isEmpty,
      !identity || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw AgentConversationError.invalidEvent
    }
  }

  /// 数字必须有限，并拒绝 Foundation 把 JSON 布尔桥接成 0/1 的宽松转换。
  private static func number(
    _ object: [String: Any], _ key: String, required: Bool = false, minimum: Double? = nil,
    integer: Bool = false, nullable: Bool = false
  ) throws {
    guard let raw = object[key] else {
      if required { throw AgentConversationError.invalidEvent }
      return
    }
    if nullable && raw is NSNull { return }
    guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
      number.doubleValue.isFinite,
      minimum == nil || number.doubleValue >= minimum!,
      !integer || number.doubleValue.rounded() == number.doubleValue
    else { throw AgentConversationError.invalidEvent }
  }

  /// 有限状态字段不接受未知状态后再归一化为 running。
  private static func oneOf(
    _ object: [String: Any], _ key: String, values: Set<String>, required: Bool = false
  ) throws {
    try string(object, key, required: required)
    if let value = object[key] as? String, !values.contains(value) {
      throw AgentConversationError.invalidEvent
    }
  }

  /// 必需对象缺失或类型错误在修改消息前失败。
  private static func dictionary(_ value: Any?) throws -> [String: Any] {
    guard let value = value as? [String: Any] else { throw AgentConversationError.invalidEvent }
    return value
  }

  /// 非数组不能冒充空集合；只有明确的 segments 旧规则例外。
  private static func array(_ object: [String: Any], _ key: String, required: Bool = false) throws
    -> [Any]
  {
    guard let value = object[key] else {
      if required { throw AgentConversationError.invalidEvent }
      return []
    }
    guard let value = value as? [Any] else { throw AgentConversationError.invalidEvent }
    return value
  }

  /// 使用生产 Codable 模型读取嵌套数据，无副作用。
  private static func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
  }
}
