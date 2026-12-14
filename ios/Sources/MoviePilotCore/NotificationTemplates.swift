import Foundation

/// 四种系统通知共用一份带修订号的配置。
public enum NoticeScene: String, CaseIterable, Sendable {
  case organizeSuccess, downloadAdded, subscribeAdded, subscribeComplete

  public var title: String {
    switch self {
    case .organizeSuccess: "整理成功"
    case .downloadAdded: "添加下载"
    case .subscribeAdded: "添加订阅"
    case .subscribeComplete: "订阅完成"
    }
  }
}

/// 三个独立的文字覆盖项。未启用的项仅在本地保留草稿。
public enum NoticeField: String, CaseIterable, Sendable {
  case title, text
  case rich = "rich_message"

  public var label: String {
    switch self {
    case .title: "标题"
    case .text: "普通正文"
    case .rich: "富文本 HTML"
    }
  }
}

/// 编辑器只存自定义源码，系统默认值供只读展示。
public struct NoticeDraft: Equatable, Sendable {
  public var custom: Set<String>
  public var values: [String: String]

  /// 不将继承值复制成自定义值，保留显式清空。
  public init(_ saved: [String: String]) {
    values = saved
    custom = Set(saved.keys)
  }

  public var fields: [String: String] {
    Dictionary(uniqueKeysWithValues: custom.map { ($0, values[$0] ?? "") })
  }
}

/// 保存回执与重新读取的版本须一致。
public enum NoticeFailure: Error, Sendable {
  case invalid, unconfirmed, stale
}

/// 保留完整场景映射，拒绝丢失修订号或未知字段的配置。
public struct NoticeConfiguration: Decodable, Sendable, Equatable {
  public typealias Templates = [String: [String: String]]
  public let value: Templates
  public let revision: String

  /// 配置值可以显式为空，缺少配置键则不能用于编辑。
  private enum CodingKeys: CodingKey { case value, revision }

  /// 只有空配置可以初始化为空字典。
  public init(from decoder: Decoder) throws {
    let box = try decoder.container(keyedBy: CodingKeys.self)
    revision = try box.decode(String.self, forKey: .revision)
    value = try box.decode(Templates?.self, forKey: .value) ?? [:]
    guard !revision.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      value.allSatisfy({ NoticeScene(rawValue: $0.key) != nil && Self.valid($0.value) })
    else { throw NoticeFailure.invalid }
  }

  /// 服务端以 Unicode 码位限制每项源码长度。
  public static func valid(_ fields: [String: String]) -> Bool {
    fields.allSatisfy {
      NoticeField(rawValue: $0.key) != nil && $0.value.unicodeScalars.count <= 32768
    }
  }

  /// 逐场景合并，恢复默认时保留场景空对象。
  public func updating(_ scene: NoticeScene, draft: NoticeDraft) throws -> Templates {
    let fields = draft.fields
    guard Self.valid(fields) else { throw NoticeFailure.invalid }
    var next = value
    next[scene.rawValue] = fields
    return next
  }
}

/// 只在修订号、保存快照与独立回读都一致时确认提交。
public struct NoticeReceipt: Decodable, Sendable {
  private let previous_revision: String
  private let revision: String
  private let saved_value: NoticeConfiguration.Templates?
  private let values_redacted: Bool
  private let changed: Bool

  /// 值被服务端遮蔽时以回读为准，绝不使用遮蔽文本更新编辑器。
  public func confirm(
    base: NoticeConfiguration, sent: NoticeConfiguration.Templates,
    readback: NoticeConfiguration
  ) throws {
    guard previous_revision == base.revision, revision == readback.revision,
      (revision != previous_revision) == changed, sent == readback.value,
      sent == base.value || changed, values_redacted || saved_value == sent
    else { throw NoticeFailure.unconfirmed }
  }
}

/// 只允许明确的 null 使用默认值，错误或缺项时禁止保存。
public struct NoticeSetting<Value: Decodable & Sendable>: Decodable, Sendable {
  public let value: Value?

  /// 设置读取响应必须包含 value。
  private enum CodingKeys: CodingKey { case value }

  /// 对比服务端未配置与错误响应。
  public init(from decoder: Decoder) throws {
    let box = try decoder.container(keyedBy: CodingKeys.self)
    value = try box.decode(Value?.self, forKey: .value)
  }
}

/// 兼容单个对象和多个发送时段，空列表表示全天允许发送。
public struct NoticeSchedule: Codable, Equatable, Sendable {
  public var windows: [ChannelNotificationSendTime]

  /// 未配置时在表单中展示一个全天窗口。
  public init(_ windows: [ChannelNotificationSendTime] = [.init()]) {
    self.windows = windows.isEmpty ? [.init()] : windows
  }

  /// 保留历史配置的秒数，运行时按分钟匹配，不允许非法时钟。
  public var valid: Bool {
    !windows.isEmpty
      && windows.allSatisfy { window in
        [window.start, window.end].allSatisfy {
          $0.wholeMatch(of: /(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?/) != nil
        }
      }
  }

  /// 任一时段损坏时拒绝整个快照，防止后续保存丢失窗口。
  public init(from decoder: Decoder) throws {
    let box = try decoder.singleValueContainer()
    if let item = try? box.decode(ChannelNotificationSendTime.self) {
      self.init([item])
    } else {
      self.init(try box.decode([ChannelNotificationSendTime].self))
    }
    guard valid else { throw NoticeFailure.invalid }
  }

  /// 单时段按 Web 常用格式发送，多时段保留次序。
  public func encode(to encoder: Encoder) throws {
    guard valid else { throw NoticeFailure.invalid }
    var box = encoder.singleValueContainer()
    if windows.count == 1 { try box.encode(windows[0]) } else { try box.encode(windows) }
  }
}

/// 全局设置只有两项读取、校验都通过才能进入编辑。
public struct NoticeSettings: Equatable, Sendable {
  public var switches: [GlobalNotificationSwitchRecord]
  public var time: NoticeSchedule

  /// 拒绝重复消息类型，保留所有已配置项及其顺序。
  public init(switches: [GlobalNotificationSwitchRecord]?, time: NoticeSchedule?) throws {
    let all = GlobalNotificationSwitchRecord.mergeWithDefaults(switches)
    let clock = time ?? NoticeSchedule()
    guard Set(all.map(\.type)).count == all.count, clock.valid else { throw NoticeFailure.invalid }
    self.switches = all
    self.time = clock
  }
}
