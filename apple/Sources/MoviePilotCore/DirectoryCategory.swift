import Foundation

/// 从活动分类策略读取稳定 ID 和规范路径，名称仅用于显示。
public struct DirectoryCategory: Decodable, Identifiable, Sendable {
  public let id: String
  public let type: String
  public let name: String
  public let path: [String]
  public let enabled: Bool
  public var fullPath: String { path.joined(separator: "/") }
  public var label: String { fullPath == name || fullPath.isEmpty ? name : name + " · " + fullPath }

  /// 媒体类型使用后端字段名。
  private enum CodingKeys: String, CodingKey {
    case id, name, path, enabled
    case type = "media_type"
  }
}

/// 目录分类策略与整理方式校验失败错误。
public enum DirectoryCatalogError: Error, Equatable, Sendable {
  case invalid
}

/// 分类目录必须完整有效，避免缺失记录造成错误的唯一匹配。
public struct DirectoryCatalog: Decodable, Sendable {
  public let categories: [DirectoryCategory]

  /// 仅读取目录引用需要的策略字段。
  private enum CodingKeys: String, CodingKey {
    case categories
    case version = "schema_version"
  }

  /// 校验结构版本、重复 ID 和路径段。
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let rows = try container.decode([DirectoryCategory].self, forKey: .categories)
    guard try container.decode(Int.self, forKey: .version) == 2,
      Set(rows.map(\.id)).count == rows.count,
      rows.allSatisfy({ row in
        !row.path.isEmpty
          && ([row.id, row.type, row.name] + row.path).allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          }
      })
    else { throw DirectoryCatalogError.invalid }
    categories = rows
  }

  /// 有稳定 ID 时禁止用路径回退，旧数据仅匹配同媒体类型唯一的完整路径。
  public func resolve(type: String, id: String, path: String) -> DirectoryCategory? {
    let matches = categories.filter { row in
      row.enabled && row.type == type
        && (id.isEmpty ? !path.isEmpty && row.fullPath == path : row.id == id)
    }
    return matches.count == 1 ? matches.first : nil
  }
}

/// 编辑目录时保留未知扩展及其整数精度，避免全表写回时损坏未编辑的记录。
public enum DirectoryValue: Codable, Sendable, Equatable {
  case null
  case text(String)
  case number(Decimal)
  case flag(Bool)
  case object([String: Self])
  case array([Self])

  /// JSON 中的数值直接按十进制解码，避免经浮点中转丢掉大整数低位。
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let flag = try? container.decode(Bool.self) {
      self = .flag(flag)
    } else if let text = try? container.decode(String.self) {
      self = .text(text)
    } else if let number = try? container.decode(Decimal.self) {
      self = .number(number)
    } else if let array = try? container.decode([Self].self) {
      self = .array(array)
    } else {
      self = .object(try container.decode([String: Self].self))
    }
  }

  /// 还原每个扩展值的原始 JSON 类型。
  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null: try container.encodeNil()
    case .text(let text): try container.encode(text)
    case .number(let number): try container.encode(number)
    case .flag(let flag): try container.encode(flag)
    case .array(let array): try container.encode(array)
    case .object(let object): try container.encode(object)
    }
  }
}

/// 保存前后的目录快照保留原始记录顺序。
public typealias DirectoryRow = [String: DirectoryValue]

/// 提交前比对原始快照，回读时允许服务端将省略的分类字段规范为 null。
public enum DirectoryWrite {
  /// 只替换编辑器管理的字段，明确清空的键从旧记录移除。
  public static func replacing(_ original: DirectoryRow, known: [String], with draft: DirectoryRow)
    -> DirectoryRow
  {
    var result = original
    for key in known { result[key] = draft[key] }
    return result
  }

  /// 允许已绑定分类 ID 的路径被服务端更新，清空 ID 时旧路径也必须消失。
  public static func confirmed(_ expected: [DirectoryRow], by saved: [DirectoryRow]) -> Bool {
    guard expected.count == saved.count else { return false }
    return zip(expected, saved).allSatisfy { left, right in
      var a = left.filter { $0.value != .null }
      var b = right.filter { $0.value != .null }
      if case .text(let id) = a["media_category_id"], !id.isEmpty {
        guard case .text(let path) = b["media_category"], !path.isEmpty else { return false }
        a.removeValue(forKey: "media_category")
        b.removeValue(forKey: "media_category")
      }
      return a == b
    }
  }
}

/// 只接受两个账号都支持的方式，跨账号时禁止任何形式的链接。
public struct DirectoryTransfers: Decodable, Sendable {
  public let transtype: [String: String]

  /// 根据服务端能力和精确实例身份筛选，并提供明确的不整理选项。
  public func options(to target: Self, sameInstance: Bool) throws -> [(String, String)] {
    for catalog in [transtype, target.transtype] {
      guard
        catalog.allSatisfy({
          !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })
      else { throw DirectoryCatalogError.invalid }
    }
    let keys = transtype.keys.filter {
      target.transtype[$0] != nil
        && (sameInstance || !["link", "softlink", "reflink"].contains($0))
    }
    return [("", "不整理")] + keys.sorted().map { ($0, transtype[$0] ?? $0) }
  }
}
