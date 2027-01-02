import AVKit
import AetherEngine
import Foundation
import MoviePilotCore
import UIKit

// MARK: - 显示模式切换首帧门控

/// 协调 tvOS 帧率/动态范围匹配期间的首帧显示，避免电视 HDMI 握手完成前露出黑屏、错误色彩或控制栏闪烁。
@MainActor
enum TVDisplayModeGate {
  /// 读取当前前台窗口场景是否启用了系统“匹配动态范围与帧率”。
  static var isDisplayCriteriaMatchingEnabled: Bool {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene =
      scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    guard
      let window = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first
    else { return true }
    return window.avDisplayManager.isDisplayCriteriaMatchingEnabled
  }

  /// 仅当首帧已就绪且显示模式切换完成后才允许揭开视频画面与 HUD。
  nonisolated static func canRevealVideo(hasFirstFrame: Bool, isAwaitingDisplaySwitch: Bool) -> Bool
  {
    hasFirstFrame && !isAwaitingDisplaySwitch
  }
}

// MARK: - 慢源卡顿检测状态机

/// 在 60 秒滑动窗口内监控播放期缺水卡顿：累计卡顿 ≥ 3 次或总时长 ≥ 20 秒时建议用户切换版本或线路。
/// 自动忽略首帧起播前、手动拖动跳转保护期与显式重连期，避免误报。
struct TVSlowSourceMonitor: Sendable {
  struct StallSample: Equatable, Sendable {
    let startedAt: TimeInterval
    var endedAt: TimeInterval?
  }

  static let windowSeconds: TimeInterval = 60
  static let stallCountThreshold = 3
  static let cumulativeDurationThreshold: TimeInterval = 20
  static let seekGraceSeconds: TimeInterval = 4

  private var samples: [StallSample] = []
  private var activeStart: TimeInterval?
  private var ignoreUntil: TimeInterval = 0
  private(set) var didTriggerAlert = false

  /// 切换剧集、线路或版本时重置窗口。
  mutating func reset() {
    samples.removeAll()
    activeStart = nil
    ignoreUntil = 0
    didTriggerAlert = false
  }

  /// 用户主动拖动进度条或切换章节后进入短暂保护期，不把跳转缓冲记为慢源。
  mutating func noteUserSeek(at now: TimeInterval) {
    activeStart = nil
    ignoreUntil = max(ignoreUntil, now + Self.seekGraceSeconds)
  }

  /// 根据当前播放阶段与首帧状态推进窗口；返回 `true` 表示本次刚达到慢源提示阈值（单会话仅触发一次）。
  mutating func record(
    now: TimeInterval,
    hasFirstFrame: Bool,
    isRebuffering: Bool,
    isReconnecting: Bool,
    isSeeking: Bool
  ) -> Bool {
    guard !didTriggerAlert else { return false }
    guard hasFirstFrame else {
      activeStart = nil
      return false
    }
    if isSeeking || isReconnecting || now < ignoreUntil {
      closeActiveSample(at: now)
      return false
    }

    if isRebuffering {
      if activeStart == nil {
        activeStart = now
        samples.append(StallSample(startedAt: now, endedAt: nil))
      }
    } else {
      closeActiveSample(at: now)
    }

    pruneExpiredSamples(now: now)
    let count = samples.count
    let totalDuration = samples.reduce(0.0) { partial, sample in
      let start = max(sample.startedAt, now - Self.windowSeconds)
      let end = sample.endedAt ?? now
      return partial + max(0, end - start)
    }
    if count >= Self.stallCountThreshold || totalDuration >= Self.cumulativeDurationThreshold {
      didTriggerAlert = true
      return true
    }
    return false
  }

  private mutating func closeActiveSample(at now: TimeInterval) {
    guard activeStart != nil else { return }
    activeStart = nil
    if !samples.isEmpty, samples[samples.count - 1].endedAt == nil {
      samples[samples.count - 1].endedAt = now
    }
  }

  private mutating func pruneExpiredSamples(now: TimeInterval) {
    let cutoff = now - Self.windowSeconds
    samples.removeAll { sample in
      if let end = sample.endedAt {
        return end < cutoff
      }
      return false
    }
  }
}

// MARK: - 附加花絮识别与首帧前多版本自动回退排序

/// 过滤预告片/花絮/样片版本，并在多版本片源首帧前解码失败时提供有序自动回退队列。
enum TVPlaybackVersionPolicy {
  private static let extraKeywords: [String] = [
    "trailer", "teaser", "sample", "featurette", "behind the scenes", "behind-the-scenes",
    "deleted scene", "bonus", "interview", "promo", "pv", "cm", "ncop", "nced", "menu",
    "预告", "花絮", "特辑", "样片", "删减", "彩蛋", "访谈",
  ]

  /// 根据版本名称与时长比例判断某媒体源是否属于花絮、预告片或测试样片。
  static func isLikelyExtra(
    name: String?,
    durationMs: Int?,
    referenceDurationMs: Int?
  ) -> Bool {
    if let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty {
      for kw in extraKeywords {
        if raw.contains(kw) {
          return true
        }
      }
    }
    if let durationMs, durationMs > 0, let referenceDurationMs, referenceDurationMs > 20 * 60 * 1000
    {
      let ratio = Double(durationMs) / Double(referenceDurationMs)
      if ratio < 0.35 && durationMs < 10 * 60 * 1000 {
        return true
      }
    }
    return false
  }

  /// 生成多版本候选播放顺序：首选指定版本，随后按正片优先、花絮靠后排列，供首帧前自动回退。
  static func fallbackOrder(
    sources: [MediaServerSourceDTO],
    primaryID: String?
  ) -> [MediaServerSourceDTO] {
    guard sources.count > 1 else { return sources }
    let maxDuration = sources.compactMap(\.durationMs).max()
    var primary: [MediaServerSourceDTO] = []
    var features: [MediaServerSourceDTO] = []
    var extras: [MediaServerSourceDTO] = []
    for source in sources {
      if let primaryID, !primaryID.isEmpty, source.id == primaryID {
        primary.append(source)
      } else if isLikelyExtra(
        name: source.name, durationMs: source.durationMs, referenceDurationMs: maxDuration)
      {
        extras.append(source)
      } else {
        features.append(source)
      }
    }
    return primary + features + extras
  }
}

// MARK: - 按剧集记忆片头/片尾跳过策略

/// 片头/片尾跳过决策结果。
enum TVSkipDecision: Equatable, Sendable {
  case autoSkip
  case promptManual
  case ignore
}

/// 按账号与剧集维度持久化片头/片尾跳过策略，并记录“首集是否已观看过完整片头”。
@MainActor
final class TVSeriesSkipStore {
  static let shared = TVSeriesSkipStore()

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  private func policyKey(accountScope: String, seriesKey: String) -> String {
    "tv.skip.policy.\(accountScope).\(seriesKey)"
  }

  private func seenFirstKey(accountScope: String, seriesKey: String) -> String {
    "tv.skip.seenFirst.\(accountScope).\(seriesKey)"
  }

  /// 查询某剧集独立设置的策略（未单独设置时返回 `nil`，回退全局默认）。
  func overridePolicy(accountScope: String, seriesKey: String) -> PlaybackIntroSkipPolicy? {
    guard !seriesKey.isEmpty,
      let raw = defaults.string(forKey: policyKey(accountScope: accountScope, seriesKey: seriesKey))
    else { return nil }
    return PlaybackIntroSkipPolicy(rawValue: raw)
  }

  /// 持久化某剧集的独立跳过策略；传 `nil` 恢复跟随全局默认。
  func setOverridePolicy(
    _ policy: PlaybackIntroSkipPolicy?,
    accountScope: String,
    seriesKey: String
  ) {
    guard !seriesKey.isEmpty else { return }
    let key = policyKey(accountScope: accountScope, seriesKey: seriesKey)
    if let policy {
      defaults.set(policy.rawValue, forKey: key)
    } else {
      defaults.removeObject(forKey: key)
    }
  }

  /// 读取某剧集是否已经观看过至少一集（用于“首集后自动跳过”策略）。
  func hasCompletedFirstEpisode(accountScope: String, seriesKey: String) -> Bool {
    guard !seriesKey.isEmpty else { return false }
    return defaults.bool(forKey: seenFirstKey(accountScope: accountScope, seriesKey: seriesKey))
  }

  /// 标记该剧集已经看完首集片头或完成播放，后续集数自动跳过片头。
  func markCompletedFirstEpisode(accountScope: String, seriesKey: String) {
    guard !seriesKey.isEmpty else { return }
    defaults.set(true, forKey: seenFirstKey(accountScope: accountScope, seriesKey: seriesKey))
  }

  /// 计算当前集进入片头/片尾区间时的执行策略。
  nonisolated static func evaluate(
    policy: PlaybackIntroSkipPolicy,
    hasCompletedFirstEpisode: Bool,
    isOutro: Bool
  ) -> TVSkipDecision {
    switch policy {
    case .off:
      return .ignore
    case .manual:
      return .promptManual
    case .alwaysAuto:
      return isOutro ? .promptManual : .autoSkip
    case .afterFirst:
      if isOutro { return .promptManual }
      return hasCompletedFirstEpisode ? .autoSkip : .promptManual
    }
  }
}

// MARK: - 脱敏播放日志环形缓冲与起播阶段文案

/// 维护脱敏后的播放引擎与宿主诊断日志环形缓冲区，供播放器诊断面板与局域网扫码导出。
@MainActor
final class TVPlaybackLogStore {
  static let shared = TVPlaybackLogStore()

  private let capacity = 450
  private var lines: [String] = []
  private var registeredSecrets: Set<String> = []
  private var installedEngineHook = false
  private var startupOrigin: ContinuousClock.Instant?

  private init() {}

  /// 安装内核结构化日志订阅，并在会话登录/登出时自动注册脱敏密钥。
  func ensureEngineLoggingInstalled() {
    #if !AETHER_ENGINE_LEGACY
      guard !installedEngineHook else { return }
      installedEngineHook = true
      EngineLog.structuredHandler = { line, category, _ in
        let clean = Self.scrub(line)
        let entry = "[\(Self.timestamp())] [Engine/\(category.rawValue)] \(clean)"
        Task { @MainActor in
          TVPlaybackLogStore.shared.appendRaw(entry)
        }
      }
    #endif
  }

  /// 向内核与本机脱敏表注册需要遮蔽的敏感值（访问令牌、Cookie、CF 令牌等）。
  func registerSecret(_ value: String?) {
    guard let clean = value?.trimmingCharacters(in: .whitespacesAndNewlines), clean.count >= 4
    else { return }
    guard registeredSecrets.insert(clean).inserted else { return }
    #if !AETHER_ENGINE_LEGACY
      EngineLog.registerSecret(clean)
    #endif
  }

  /// 登出或切换账号时注销历史密钥。
  func clearSecrets() {
    #if !AETHER_ENGINE_LEGACY
      for secret in registeredSecrets {
        EngineLog.unregisterSecret(secret)
      }
    #endif
    registeredSecrets.removeAll()
  }

  /// 记录一次新的播放起播计时起点。
  func markPlaybackStart(label: String) {
    startupOrigin = ContinuousClock.now
    record(category: "Session", message: "开始起播 · \(label)")
  }

  /// 记录带相对起播毫秒数的关键里程碑。
  func recordMilestone(_ name: String) {
    let elapsedMs: Int
    if let origin = startupOrigin {
      let dur = origin.duration(to: ContinuousClock.now)
      elapsedMs =
        Int(dur.components.seconds * 1000) + Int(dur.components.attoseconds / 1_000_000_000_000_000)
    } else {
      elapsedMs = 0
    }
    record(category: "Startup", message: "\(name) (+\(elapsedMs) ms)")
  }

  /// 写入一条自动脱敏后的宿主日志。
  func record(category: String, message: String) {
    var safe = Self.scrub(message)
    for secret in registeredSecrets {
      safe = safe.replacingOccurrences(of: secret, with: "***")
    }
    appendRaw("[\(Self.timestamp())] [\(category)] \(safe)")
  }

  /// 导出完整日志文本（含设备、系统版本和当前诊断快照）。
  func exportText(diagnosticSnapshot: String) -> String {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.x"
    let os = ProcessInfo.processInfo.operatingSystemVersionString
    var header = [
      "=== MoviePilot for Apple TV 脱敏诊断日志 ===",
      "版本: \(version) | 系统: tvOS \(os)",
      "导出时间: \(ISO8601DateFormatter().string(from: Date()))",
      "",
      "--- 实时音画诊断 ---",
      diagnosticSnapshot.isEmpty ? "（当前无活跃播放会话）" : diagnosticSnapshot,
      "",
      "--- 最近事件与内核日志（共 \(lines.count) 条） ---",
    ]
    header.append(contentsOf: lines)
    return header.joined(separator: "\n")
  }

  /// 返回最近若干条日志用于 TV 诊断页快速预览。
  func recentLines(limit: Int = 12) -> [String] {
    Array(lines.suffix(max(1, limit)))
  }

  private func appendRaw(_ entry: String) {
    lines.append(entry)
    if lines.count > capacity {
      lines.removeFirst(lines.count - capacity)
    }
  }

  /// 剥离可能夹带的 URL 查询凭据或 Bearer 头部。
  nonisolated static func scrub(_ text: String) -> String {
    var out = text
    let patterns = [
      #"(?i)(token|api_key|apikey|password|pass|auth|cf-access-token)=([^&\s]+)"#,
      #"(?i)(Bearer\s+)([A-Za-z0-9._\-~+/=]+)"#,
    ]
    for pattern in patterns {
      if let regex = try? NSRegularExpression(pattern: pattern) {
        let range = NSRange(out.startIndex..<out.endIndex, in: out)
        out = regex.stringByReplacingMatches(
          in: out, options: [], range: range, withTemplate: "$1***")
      }
    }
    return out
  }

  nonisolated private static func timestamp() -> String {
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "HH:mm:ss.SSS"
    return fmt.string(from: Date())
  }

  #if !AETHER_ENGINE_LEGACY
    /// 将内核起播阶段映射为直观中文提示。
    nonisolated static func startupStageLabel(_ stage: StartupStage) -> String {
      switch stage {
      case .connecting: return "正在连接片源…"
      case .openingContainer: return "正在读取媒体容器…"
      case .analyzingStreams: return "正在解析音视频与字幕轨…"
      case .preparingDisplay: return "正在匹配电视动态范围与帧率…"
      case .selectingRoute: return "正在选择最佳解码路径…"
      case .buildingSession: return "正在初始化播放会话…"
      case .preparingPlayback: return "正在预读起播缓冲…"
      case .awaitingFirstFrame: return "正在渲染首帧画面…"
      case .presenting: return "播放就绪"
      }
    }
  #endif
}

// MARK: - Top Shelf 内容偏好

/// Apple TV 桌面 Top Shelf 展示模式。
enum TVTopShelfContentMode: String, CaseIterable, Identifiable, Sendable {
  case continueAndLatest = "mixed"
  case continueOnly = "continue"
  case latestOnly = "latest"

  var id: String { rawValue }

  /// 展示名称。
  var title: String {
    switch self {
    case .continueAndLatest: return "继续观看 + 最近入库"
    case .continueOnly: return "仅继续观看"
    case .latestOnly: return "仅最近入库"
    }
  }
}
