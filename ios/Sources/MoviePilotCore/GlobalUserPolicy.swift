import Foundation

/// 后端 `GET /api/v1/system/global/user` 返回的用户级全局功能策略。
public struct GlobalUserPolicy: Equatable, Sendable {
  /// 默认策略：智能助手关闭。
  public static let `default` = GlobalUserPolicy()

  /// 服务端是否启用了智能助手（`AI_AGENT_ENABLE`）。
  public let isAgentEnabled: Bool
  /// 服务端是否隐藏了全局悬浮助手入口（`AI_AGENT_HIDE_ENTRY`）。
  public let isAgentEntryHidden: Bool
  /// 管理员配置的默认助手形象标识（`AI_AGENT_PET`）。
  public let defaultPetID: String

  /// 创建全局用户功能策略快照。
  public init(
    isAgentEnabled: Bool = false,
    isAgentEntryHidden: Bool = false,
    defaultPetID: String = ""
  ) {
    self.isAgentEnabled = isAgentEnabled
    self.isAgentEntryHidden = isAgentEntryHidden
    self.defaultPetID = defaultPetID
  }

  /// 仅当后端启用了智能助手且未隐藏全局悬浮入口时，才允许展示悬浮智能助手与形象开关。
  public var canShowFloatingAssistant: Bool {
    isAgentEnabled && !isAgentEntryHidden
  }

  /// 从 `/api/v1/system/global/user` 的原始响应字节解析全局用户策略；非对象或无效 JSON 返回默认策略。
  public static func parse(from data: Data) -> GlobalUserPolicy {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return .default
    }
    return parse(from: json)
  }

  /// 从 `/api/v1/system/global/user` 的字典响应解析全局用户策略，同时兼容 `{"data": {...}}` 外层封装与扁平字典。
  public static func parse(from json: [String: Any]) -> GlobalUserPolicy {
    let data = (json["data"] as? [String: Any]) ?? json
    let isAgentEnabled = parseBool(data["AI_AGENT_ENABLE"], defaultValue: false)
    let isAgentEntryHidden = parseBool(data["AI_AGENT_HIDE_ENTRY"], defaultValue: false)
    let defaultPetID =
      ((data["AI_AGENT_PET"] as? String) ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return GlobalUserPolicy(
      isAgentEnabled: isAgentEnabled,
      isAgentEntryHidden: isAgentEntryHidden,
      defaultPetID: defaultPetID
    )
  }

  /// 解析布尔策略字段；缺省、`NSNull`、空字符串或无法识别的值均回退到 `defaultValue`。
  private static func parseBool(_ raw: Any?, defaultValue: Bool) -> Bool {
    guard let raw, !(raw is NSNull) else {
      return defaultValue
    }
    if let number = raw as? NSNumber {
      if CFGetTypeID(number) == CFBooleanGetTypeID() {
        return number.boolValue
      }
      let intVal = number.intValue
      if number.doubleValue == Double(intVal) {
        if intVal == 0 { return false }
        if intVal == 1 { return true }
      }
      return defaultValue
    }
    if let boolVal = raw as? Bool {
      return boolVal
    }
    if let intVal = raw as? Int {
      if intVal == 0 { return false }
      if intVal == 1 { return true }
      return defaultValue
    }
    if let strVal = raw as? String {
      switch strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      case "true", "1", "yes", "on":
        return true
      case "false", "0", "no", "off":
        return false
      default:
        return defaultValue
      }
    }
    return defaultValue
  }
}
