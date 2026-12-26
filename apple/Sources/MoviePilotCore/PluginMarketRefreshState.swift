import Foundation

/// 上游插件市场刷新任务（`plugin_market_refresh`）的调度快照。
public struct PluginMarketRefreshScheduleSnapshot: Sendable, Equatable {
  public let isRunning: Bool
  public let startedAt: String?
  public let finishedAt: String?
  public let success: Bool?
  public let progressStatus: String?
  public let errorMessage: String?

  public init(
    isRunning: Bool,
    startedAt: String? = nil,
    finishedAt: String? = nil,
    success: Bool? = nil,
    progressStatus: String? = nil,
    errorMessage: String? = nil
  ) {
    self.isRunning = isRunning
    self.startedAt = Self.normalized(startedAt)
    self.finishedAt = Self.normalized(finishedAt)
    self.success = success
    self.progressStatus = Self.normalized(progressStatus)?.lowercased()
    self.errorMessage = Self.normalized(errorMessage)
  }

  /// 将空白字符串归一化为 `nil`，避免后端清空时间戳时被误判为新终态。
  public static func normalized(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else { return nil }
    return trimmed
  }
}

/// 单次轮询后的任务状态判定结果。
public enum PluginMarketRefreshPollOutcome: Sendable, Equatable {
  case pending
  case succeeded
  case failed(message: String)
}

/// 跟踪 `plugin_market_refresh` 调度任务的运行与终态转换，兼容快速完成、首次执行与失败回传。
public struct PluginMarketRefreshTracker: Sendable, Equatable {
  public static let jobID = "plugin_market_refresh"
  public static let defaultFailureMessage = "上游插件仓库刷新失败，请稍后重试。"
  public static let timeoutMessage = "等待上游插件仓库刷新超时，请稍后重试。"

  public let previousStartedAt: String?
  public let previousFinishedAt: String?
  public private(set) var sawRunning = false

  public init(baseline: PluginMarketRefreshScheduleSnapshot?) {
    self.previousStartedAt = baseline?.startedAt
    self.previousFinishedAt = baseline?.finishedAt
  }

  /// 根据最新轮询快照推进状态机；若任务仍在运行则始终保持等待。
  public mutating func observe(_ snapshot: PluginMarketRefreshScheduleSnapshot?)
    -> PluginMarketRefreshPollOutcome
  {
    guard let snapshot else { return .pending }
    if snapshot.isRunning {
      sawRunning = true
      return .pending
    }
    let hasNewFinishedAt = snapshot.finishedAt != nil && snapshot.finishedAt != previousFinishedAt
    let hasNewStartedAt = snapshot.startedAt != nil && snapshot.startedAt != previousStartedAt
    guard sawRunning || hasNewFinishedAt || hasNewStartedAt else {
      return .pending
    }
    if snapshot.success == false || snapshot.progressStatus == "failed" {
      return .failed(message: snapshot.errorMessage ?? Self.defaultFailureMessage)
    }
    return .succeeded
  }
}
