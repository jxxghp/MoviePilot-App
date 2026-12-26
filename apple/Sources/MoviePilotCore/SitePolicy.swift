import Foundation

/// 管理员只加载站点白名单中的值，不缓存整份服务端配置。
public struct SitePolicy: Sendable {
  /// 部分成功时只补交未更新项，编辑冲突则提示重新打开。
  public enum Failure: Error { case invalid, conflict }
  public let initial: [String: String]

  /// 严格解析环境配置中的布尔值、数字和允许为空的字段。
  public init(environment: [String: JSONValue]) throws {
    var values: [String: String] = [:]
    for (key, _, kind) in SiteFormOptions.fields {
      guard let raw = environment[key] else { throw Failure.invalid }
      switch kind {
      case "toggle":
        if key == "COOKIECLOUD_ENABLE_LOCAL" && raw == .null {
          values[key] = "false"
          continue
        }
        guard case .bool(let flag) = raw else { throw Failure.invalid }
        values[key] = String(flag)
      case "hours", "minutes", "pages":
        if kind == "minutes" && raw == .null {
          values[key] = "0"
          continue
        }
        guard case .number(let number) = raw, let integer = Int32(exactly: number),
          integer >= (kind == "pages" ? 1 : 0)
        else { throw Failure.invalid }
        values[key] = String(integer)
      default:
        if raw == .null {
          values[key] = ""
          continue
        }
        guard case .string(let text) = raw else { throw Failure.invalid }
        values[key] = text
      }
    }
    initial = values
  }

  /// 返回 Web 支持的间隔和仿真方式，旧值不参与默认替换。
  public static func choices(_ kind: String) -> [(key: String, title: String)] {
    switch kind {
    case "hours": SiteFormOptions.hours
    case "minutes": SiteFormOptions.minutes
    case "browser": SiteFormOptions.browser
    default: []
    }
  }

  /// 隐藏的服务地址不写回。
  public static func visible(_ key: String, in draft: [String: String]) -> Bool {
    switch key {
    case "FLARESOLVERR_URL": draft["BROWSER_EMULATION"] == "flaresolverr"
    case "COOKIECLOUD_HOST": draft["COOKIECLOUD_ENABLE_LOCAL"] != "true"
    default: true
    }
  }

  /// 校验搜索页数和其他数值，拒绝负数和溢出。
  public static func validPages(_ text: String) -> Bool {
    (Int32(text) ?? 0) > 0 && text.utf8.allSatisfy { (48...57).contains($0) }
  }

  /// 在同一会话中比对最新值，避免重试时覆盖其他端已经更改的配置。
  public func patch(_ draft: [String: String], latest: SitePolicy) throws -> [String: JSONValue] {
    guard draft.keys == initial.keys else { throw Failure.invalid }
    var changes: [String: JSONValue] = [:]
    for (key, _, kind) in SiteFormOptions.fields {
      guard let value = draft[key], value != initial[key], value != latest.initial[key],
        Self.visible(key, in: draft)
      else { continue }
      guard initial[key] == latest.initial[key] else { throw Failure.conflict }
      let choices = Self.choices(kind)
      guard choices.isEmpty || choices.contains(where: { $0.key == value }) else {
        throw Failure.invalid
      }
      switch kind {
      case "toggle":
        guard let flag = Bool(value) else { throw Failure.invalid }
        changes[key] = .bool(flag)
      case "pages", "hours", "minutes":
        guard let integer = Int32(value), kind != "pages" || Self.validPages(value) else {
          throw Failure.invalid
        }
        changes[key] = .number(Double(integer))
      default: changes[key] = .string(value)
      }
    }
    return changes
  }
}
