import Foundation

/// 整理目录的可编辑选项，环境变量和挂载盘开关分别保存。
public struct DirectoryPolicy: Sendable {
  public static let cleanup = "MountedLocalDiskDeleteEmptyDirs"
  public static let source = "SCRAP_SOURCE"
  public static let music = "MUSIC_RENAME_FORMAT"
  public static let templates = ["MOVIE_RENAME_FORMAT", "TV_RENAME_FORMAT", music]
  public let initial: [String: String]
  public let sources: [String: String]

  /// 旧实例未提供的环境字段不可编辑，明确未配置的清理开关按 Web 默认打开。
  public init(environment: [String: JSONValue], cleanup: Bool?, sources: [String: String]) throws {
    var values = [Self.cleanup: String(cleanup ?? true)]
    for key in Self.templates + [Self.source] {
      guard let raw = environment[key] else { continue }
      guard case .string(let value) = raw else { throw SystemPolicy.Failure.invalid }
      values[key] = value
    }
    guard values.count > 1 else { throw SystemPolicy.Failure.invalid }
    self.initial = values
    self.sources = sources
  }

  /// 仅在编辑者主动清空时请求服务端默认模板，不能将未配置的旧字段误判为恢复默认。
  public func resets(_ draft: [String: String], music: Bool) -> [String] {
    Self.templates.filter { key in
      (music || key != Self.music) && initial[key] != nil && draft[key] != initial[key]
        && draft[key]?.trimmingCharacters(in: .whitespacesAndNewlines) == ""
    }
  }

  /// 写前合并与写后确认共用比较逻辑，部分成功时仅重试尚未生效的选项。
  public func changes(
    _ draft: [String: String], latest: DirectoryPolicy, defaults: [String: String], music: Bool
  ) throws -> [String: JSONValue] {
    guard initial.keys == draft.keys else { throw SystemPolicy.Failure.invalid }
    var output: [String: JSONValue] = [:]
    for (key, text) in draft where text != initial[key] && (music || key != Self.music) {
      var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
      var encoded = JSONValue.string(value)
      if key == Self.cleanup {
        guard let flag = Bool(text) else { throw SystemPolicy.Failure.invalid }
        encoded = .bool(flag)
      } else if key == Self.source {
        guard latest.sources[value] != nil else { throw SystemPolicy.Failure.invalid }
      } else if value.isEmpty {
        guard let fallback = defaults[key], !fallback.isEmpty else {
          throw SystemPolicy.Failure.invalid
        }
        value = fallback
        encoded = .null
      }
      if value == latest.initial[key] { continue }
      guard initial[key] == latest.initial[key] else { throw SystemPolicy.Failure.conflict }
      output[key] = encoded
    }
    return output
  }
}
