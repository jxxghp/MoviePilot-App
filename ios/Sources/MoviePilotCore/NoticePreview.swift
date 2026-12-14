import Foundation

/// 记录列表只展示服务端公开的标签和媒体类型。
public struct NoticeRecord: Decodable, Identifiable, Sendable, Equatable {
  public let id: String
  public let label: String
  public let media_type: String?
}

/// 各场景独立加载可选记录、默认源码和最新配置。
public struct NoticeContext: Decodable, Sendable {
  public let template_type: String
  public let source_label: String
  public let defaults: [String: String]
  public let variables: [String]
  public let default_record: NoticeRecord?
  public let configuration: NoticeConfiguration

  /// 拒绝错配的上下文，缺少可预览记录仍可编辑。
  public func checked(for scene: NoticeScene) throws -> Self {
    guard template_type == scene.rawValue, NoticeConfiguration.valid(defaults),
      default_record?.id.isEmpty != true
    else { throw NoticeFailure.invalid }
    return self
  }
}

/// 分页信息来自同一次查询。
public struct NoticeOptions: Decodable, Sendable {
  public let items: [NoticeRecord]
  public let page: Int
  public let count: Int
  public let total: Int
}

/// 渲染只使用当前草稿，预览变量不会写进实例配置。
public struct NoticeInput: Equatable, Sendable {
  public let scene: NoticeScene
  public let fields: [String: String]
  public let record: String?
  public let rich: Bool
  public let overrides: [String: JSONValue]

  /// 仅可使用标量或标量列表覆盖公开变量。
  public init(
    scene: NoticeScene, draft: NoticeDraft, record: String?, rich: Bool, overrides: String
  ) throws {
    self.scene = scene
    fields = draft.fields
    self.record = record
    self.rich = rich
    let raw = overrides.trimmingCharacters(in: .whitespacesAndNewlines)
    self.overrides =
      raw.isEmpty ? [:] : try JSONDecoder().decode([String: JSONValue].self, from: Data(raw.utf8))
    guard NoticeConfiguration.valid(fields), record?.isEmpty != true,
      record != nil || !self.overrides.isEmpty,
      self.overrides.values.allSatisfy({ value in
        if case .array(let list) = value { return list.allSatisfy(Self.scalar) }
        return Self.scalar(value)
      })
    else { throw NoticeFailure.invalid }
  }

  /// 拒绝嵌套对象及超出精确整数范围的数值。
  private static func scalar(_ value: JSONValue) -> Bool {
    switch value {
    case .array, .object: false
    case .number(let number): abs(number) < 9_007_199_254_740_992
    default: true
    }
  }

  /// 预览不带投递目标，只有明确确认试发才添加目标。
  public func body(test: Bool) throws -> Data {
    var selection: [String: JSONValue] = [:]
    if let record { selection["record_id"] = .string(record) }
    if !overrides.isEmpty { selection["overrides"] = .object(overrides) }
    var payload: [String: JSONValue] = [
      "template_type": .string(scene.rawValue),
      "template": .object(fields.mapValues(JSONValue.string)),
      "format": .string(rich ? "rich" : "plain"),
      "channel": .string("telegram"), "context": .object(selection),
    ]
    if test { payload["target"] = .string("all") }
    return try JSONEncoder().encode(payload)
  }
}

/// 服务端给出的源码位置和诊断。
public struct NoticeDiagnostic: Decodable, Sendable {
  public let field: String
  public let message: String
  public let line: Int?
  public let column: Int?
}

/// 展示服务端渲染后的文本和富文本降级结果。
public struct NoticeMessage: Decodable, Sendable {
  public let format: String
  public let title, text, html, fallback_text, image: String?
  public var visible: Bool {
    let values = format == "rich" ? [html] : [title, text, image]
    return values.contains { $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
  }
}

/// 只有完整通过服务端渲染、非空且无错误的内容才能用于试发。
public struct NoticePreview: Decodable, Sendable {
  public let valid: Bool
  public let empty: Bool
  public let errors: [NoticeDiagnostic]
  public let message: NoticeMessage?
  public let variable_values: [String: JSONValue]?
  public let encoded_chunks: [[String: JSONValue]]?
  public let fallback_reason: String?

  /// 不接受矛盾的回执，也不在本地执行模板或 HTML。
  public func checked() throws -> Self {
    guard
      errors.allSatisfy({
        NoticeField(rawValue: $0.field) != nil && ($0.line ?? 1) > 0 && ($0.column ?? 1) > 0
      })
    else { throw NoticeFailure.invalid }
    if valid {
      guard !empty, errors.isEmpty, let message, message.visible,
        message.format == "rich" || (message.format == "plain" && message.html == nil)
      else { throw NoticeFailure.invalid }
    } else if message != nil {
      throw NoticeFailure.invalid
    }
    return self
  }
}

/// 接收试发请求与实际投递分开显示。
public struct NoticeTestResult: Decodable, Sendable {
  public let accepted: Bool
  public let preview: NoticePreview
}
