import CoreFoundation
import Foundation

/// 已通过设备桥参数校验、可交给 iOS 系统通知中心的本地通知。
public struct PluginDeviceNotificationRequest: Equatable, Sendable {
  /// 对插件公开的通知标识；同一插件重复提交相同标识表示替换。
  public let id: String
  /// 以长度前缀隔离插件身份，避免不同插件或分隔符组合互相覆盖。
  public let systemIdentifier: String
  public let title: String
  public let body: String
  /// 零表示立即提交；正值完整交给系统触发器，不偷偷改成其它延迟。
  public let delaySec: Double

  /// 从桥接 JSON 读取严格通知参数，任何无效字段都在授权和系统提交之前拒绝。
  public init(payload: [String: Any], pluginID: String, makeID: () -> String) throws {
    let allowed = Set(["title", "body", "id", "delaySec"])
    guard Set(payload.keys).isSubset(of: allowed) else {
      throw PluginDeviceNotificationFailure(
        code: "UNSUPPORTED_PARAMETER", status: 400, message: "通知包含不支持的参数")
    }
    guard let rawTitle = payload["title"] as? String,
      !rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw PluginDeviceNotificationFailure.invalid("通知标题不能为空")
    }
    if let value = payload["body"], !(value is String) {
      throw PluginDeviceNotificationFailure.invalid("通知内容必须是字符串")
    }
    if let value = payload["id"] {
      guard let string = value as? String,
        !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        throw PluginDeviceNotificationFailure.invalid("通知标识不能为空")
      }
    }
    let delay: Double
    if let value = payload["delaySec"] {
      guard let number = value as? NSNumber,
        CFGetTypeID(number) != CFBooleanGetTypeID(),
        number.doubleValue.isFinite, number.doubleValue >= 0
      else {
        throw PluginDeviceNotificationFailure.invalid("通知延迟必须是有限非负数")
      }
      delay = number.doubleValue
    } else {
      delay = 0
    }
    let notificationID = (payload["id"] as? String) ?? makeID()
    guard !notificationID.isEmpty else {
      throw PluginDeviceNotificationFailure.invalid("通知标识不能为空")
    }
    id = notificationID
    systemIdentifier = "mp.plugin.notify:\(pluginID.utf8.count):\(pluginID)\(notificationID)"
    title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    body = (payload["body"] as? String) ?? ""
    delaySec = delay
  }
}

/// 本地通知的桥接失败；保留明确的权限、参数和系统提交错误。
public struct PluginDeviceNotificationFailure: Error, Equatable, Sendable {
  public let code: String
  public let status: Int
  public let message: String

  /// 创建可直接映射为设备桥错误响应的失败。
  public init(code: String, status: Int, message: String) {
    self.code = code
    self.status = status
    self.message = message
  }

  /// 为无效通知参数生成一致的业务错误。
  public static func invalid(_ message: String) -> Self {
    Self(code: "INVALID_NOTIFICATION", status: 400, message: message)
  }
}

/// 系统已接纳本地通知的回执；不承诺通知已经显示或用户已经阅读。
public struct PluginDeviceNotificationReceipt: Equatable, Sendable {
  public let id: String

  /// 保存系统成功提交的公开通知标识。
  public init(id: String) {
    self.id = id
  }

  /// iOS 通知由系统持有，不依赖当前 App 进程继续执行。
  public var bridgePayload: [String: Any] {
    ["scheduled": true, "id": id, "mechanism": "system", "persistent": true]
  }
}

/// 设备桥和主机回归共同运行的生产通知处理器，系统边界由调用端注入。
@MainActor
public enum PluginDeviceNotificationHandler {
  /// 供实际能力响应消费的参数报告；支持状态与用户通知授权分开判断。
  public static var capabilityReport: [String: Any] {
    [
      "support": "supported",
      "parameters": [
        "title": "supported", "body": "supported", "id": "supported",
        "delaySec": "supported",
      ],
      "resultObservation": "scheduled",
      "limitations": [String](),
    ]
  }

  /// 完成参数校验、授权和系统提交；拒绝、取消和提交失败都不会返回成功回执。
  public static func handle(
    payload: [String: Any],
    pluginID: String,
    makeID: () -> String = { "plugin_\(UUID().uuidString)" },
    requestAuthorization: () async throws -> Bool,
    submit: (PluginDeviceNotificationRequest) async throws -> Void
  ) async throws -> PluginDeviceNotificationReceipt {
    let request = try PluginDeviceNotificationRequest(
      payload: notificationParameters(from: payload), pluginID: pluginID, makeID: makeID)
    try Task.checkCancellation()
    let granted: Bool
    do {
      granted = try await requestAuthorization()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw PluginDeviceNotificationFailure(
        code: "NOTIFY_FAILED", status: 500, message: error.localizedDescription)
    }
    try Task.checkCancellation()
    guard granted else {
      throw PluginDeviceNotificationFailure(
        code: "PERMISSION_DENIED", status: 403, message: "未获得系统通知权限")
    }
    do {
      try await submit(request)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw PluginDeviceNotificationFailure(
        code: "NOTIFY_FAILED", status: 500, message: error.localizedDescription)
    }
    try Task.checkCancellation()
    return PluginDeviceNotificationReceipt(id: request.id)
  }

  /// SDK 把 requestId 放在 payload 中；仅剥离这一传输元数据，业务参数仍按严格合同校验。
  private static func notificationParameters(from wirePayload: [String: Any]) throws -> [String:
    Any]
  {
    var parameters = wirePayload
    if let metadata = parameters.removeValue(forKey: "requestId") {
      guard let requestID = metadata as? String, !requestID.isEmpty else {
        throw PluginDeviceNotificationFailure.invalid("通知请求标识必须是非空字符串")
      }
    }
    return parameters
  }
}
