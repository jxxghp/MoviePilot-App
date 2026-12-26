import Foundation

/// 严格区分未配置的显式 null 与缺失或损坏的设置响应，避免把读取失败当作空配置。
public struct NativeSettingValue<Value: Decodable & Sendable>: Decodable, Sendable {
  public let value: Value?

  private enum CodingKeys: String, CodingKey { case value }

  /// 设置接口必须包含 value 键；只有显式 null 才表示尚未配置。
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    guard container.contains(.value) else {
      throw DecodingError.keyNotFound(
        CodingKeys.value,
        .init(codingPath: decoder.codingPath, debugDescription: "设置响应缺少 value。"))
    }
    value = try container.decodeIfPresent(Value.self, forKey: .value)
  }
}

/// 保存已成功读取的设置基线，仅允许用户修改过的已知字段写回。
public struct NativeSettingsWriteState: Equatable, Sendable {
  private var baseline: [String: JSONValue]?

  /// 未成功读取完整页面前，设置值保持未知。
  public init() {}

  /// 页面是否已有可信的设置基线。
  public var isLoaded: Bool { baseline != nil }

  /// 全部必要请求成功后一次性替换基线；失败请求不得调用此方法。
  public mutating func load(_ values: [String: JSONValue]) {
    baseline = values
  }

  /// 仅返回已读取且与基线不同的草稿；未知字段和未改动字段均不发请求。
  public func pendingChanges(in draft: [String: JSONValue]) -> [String: JSONValue] {
    guard let baseline else { return [:] }
    return draft.filter { key, value in
      guard let original = baseline[key] else { return false }
      return value != original
    }
  }

  /// 单项请求成功后推进该项基线，保留失败项及请求期间新增的草稿修改供重试。
  public mutating func confirmSaved(key: String, value: JSONValue) {
    guard baseline?[key] != nil else { return }
    baseline?[key] = value
  }

  /// 顺序提交已读且改动的字段，每项收到成功回执后立即确认。
  @MainActor
  public func save(
    draft: [String: JSONValue], fields: [String],
    submit: (String, JSONValue) async throws -> Void,
    confirm: (String, JSONValue) -> Void
  ) async throws {
    let changes = pendingChanges(in: draft)
    for field in fields {
      guard let value = changes[field] else { continue }
      try Task.checkCancellation()
      try await submit(field, value)
      confirm(field, value)
    }
  }
}
