import Foundation

/// 将 iOS 系统分享回调转换为插件桥接可观察的结果。
public struct PluginDeviceShareResult: Equatable, Sendable {
  /// 分享在系统 Activity Controller 中的最终结果。
  public enum Outcome: String, Sendable {
    case completed
    case cancelled
  }

  /// 结果状态，只有系统确认完成时才是 `completed`。
  public let outcome: Outcome
  /// 兼容字段：分享完成时为 `true`。
  public let completed: Bool
  /// 兼容字段：用户取消时为 `true`。
  public let cancelled: Bool

  /// 根据 UIKit 的 completion 回调构造一致的桥接结果。
  public init(activityCompleted: Bool) {
    outcome = activityCompleted ? .completed : .cancelled
    completed = activityCompleted
    cancelled = !activityCompleted
  }

  /// 生成传给遗留插件桥的 JSON 对象。
  public var bridgePayload: [String: Any] {
    ["outcome": outcome.rawValue, "completed": completed, "cancelled": cancelled]
  }
}
