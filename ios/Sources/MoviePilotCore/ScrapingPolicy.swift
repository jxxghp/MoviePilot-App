/// 一种媒体元数据的可选策略及服务端默认值。
public struct ScrapingField: Sendable {
  public let group: String
  public let key: String
  public let title: String
  public let initial: String
  public let options: [String]
  public let labels: [String]

  /// 按共享表构造一行，显示名称与请求值保持同序。
  init(
    _ group: String, _ key: String, _ title: String, _ initial: String, _ options: [String],
    _ labels: [String]
  ) {
    self.group = group
    self.key = key
    self.title = title
    self.initial = initial
    self.options = options
    self.labels = labels
  }

  /// 隐藏音乐时保留服务端的全部音乐策略。
  public func visible(music: Bool) -> Bool { music || !key.hasPrefix("music_") }

  /// 仅省略字段使用默认值，布尔开关和历史覆盖名称按原意展示。
  func decode(_ raw: JSONValue?) throws -> String {
    switch raw {
    case nil: return initial
    case .bool(let enabled): return enabled ? "missingOnly" : "skip"
    case .string("always"): return "overwrite"
    case .string(let value) where options.contains(value): return value
    default: throw ScrapingPolicy.Failure.invalid
    }
  }
}

/// 刮削配置整表写入，按修改行与最新服务端快照合并，保留未知字段。
public struct ScrapingPolicy: Sendable {
  /// 无效的策略值或同一字段发生并发修改时停止写入。
  public enum Failure: Error { case invalid, conflict }
  private let raw: [String: JSONValue]
  public let initial: [String: String]

  /// 从已确认读取成功的配置生成表单基线。
  public init(_ raw: [String: JSONValue]) throws {
    self.raw = raw
    initial = try Dictionary(
      uniqueKeysWithValues: ScrapingForm.fields.map { ($0.key, try $0.decode(raw[$0.key])) })
  }

  /// 回读时复用相同判定，全部变更已生效则返回空操作。
  public func update(_ draft: [String: String], latest: ScrapingPolicy, music: Bool) throws
    -> [String: JSONValue]?
  {
    guard draft.keys == initial.keys else { throw Failure.invalid }
    var result = latest.raw
    for field in ScrapingForm.fields where field.visible(music: music) {
      let key = field.key
      guard let value = draft[key], field.options.contains(value) else { throw Failure.invalid }
      if value == initial[key] || value == latest.initial[key] { continue }
      guard latest.initial[key] == initial[key] else { throw Failure.conflict }
      result[key] = .string(value)
    }
    return result == latest.raw ? nil : result
  }
}
