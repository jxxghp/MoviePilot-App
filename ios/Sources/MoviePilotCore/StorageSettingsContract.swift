import Foundation

/// 存储实例配置记录：保留不可变身份、提供方类型、显示名称及完整连接配置字典（不丢失插件扩展键）。
public struct StorageInstanceRecord: Codable, Sendable, Identifiable, Equatable {
  public var id: String
  public var type: String
  public var name: String
  public var config: [String: JSONValue]

  /// 初始化存储实例记录。
  public init(
    id: String,
    type: String,
    name: String,
    config: [String: JSONValue] = [:]
  ) {
    self.id = id
    self.type = type
    self.name = name
    self.config = config
  }

  /// 新配置使用不可变 ID，旧配置保留类型引用；完整保留 `config` 字段用于编辑合入。
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let decodedType = (try? container.decodeIfPresent(String.self, forKey: .type)) ?? "local"
    let decodedName = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? "存储"
    let decodedID = try? container.decodeIfPresent(String.self, forKey: .id)
    let trimmedID = decodedID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    type = decodedType
    name = decodedName
    id = trimmedID.isEmpty ? decodedType : trimmedID
    config = (try? container.decodeIfPresent([String: JSONValue].self, forKey: .config)) ?? [:]
  }

  /// 发送给后端 `/api/v1/storage/manage` 与目录引用的存储标识（优先实例 ID，回退类型）。
  public var reference: String {
    let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? type : trimmed
  }

  /// 是否已完成基本配置（本地存储免配置，远程存储以配置字典非空判定）。
  public var isConfigured: Bool {
    type.lowercased() == "local" || !config.isEmpty
  }

  /// 提供方类型中文展示名称。
  public var displayTypeLabel: String {
    StorageManagementHelper.displayTypeLabel(for: type)
  }

  /// 转换为仅含身份与名称的元数据载荷，绝不附带 `config` 以满足后端 `extra="forbid"` 约束。
  public var metadataPayload: StorageInstanceMetadataPayload {
    StorageInstanceMetadataPayload(id: reference, type: type, name: name)
  }

  /// 读取配置字典中的字符串值，兼容数值转字符串。
  public func configString(_ key: String) -> String {
    switch config[key] {
    case .string(let value):
      return value
    case .number(let value):
      return value.rounded() == value ? String(Int64(value)) : String(value)
    default:
      return ""
    }
  }

  /// 读取配置字典中的字符串数组值（如 SMB 多共享 `shares`）。
  public func configStringArray(_ key: String) -> [String]? {
    guard case .array(let items) = config[key] else { return nil }
    return items.compactMap { item in
      if case .string(let value) = item { return value }
      return nil
    }
  }

  /// 精确身份优先，旧类型选择首项；未知引用返回 nil 由调用方保留原值。
  public static func resolve(_ reference: String, in storages: [StorageInstanceRecord])
    -> StorageInstanceRecord?
  {
    storages.first(where: { $0.reference == reference })
      ?? storages.first(where: { $0.type == reference })
  }

  private enum CodingKeys: String, CodingKey {
    case id, type, name, config
  }
}

/// 仅包含身份、类型与名称的存储实例元数据提交载荷（匹配后端 `StorageInstanceSettings` 的 `extra="forbid"`）。
public struct StorageInstanceMetadataPayload: Encodable, Sendable, Equatable {
  public let id: String
  public let type: String
  public let name: String

  /// 初始化存储元数据载荷。
  public init(id: String, type: String, name: String) {
    self.id = id
    self.type = type
    self.name = name
  }
}

/// 存储类型目录项（对应 `GET /api/v1/storage/catalog`）。
public struct StorageCatalogItem: Decodable, Sendable, Identifiable, Equatable {
  public let type: String
  public let name: String
  public let nameI18n: String?
  public let icon: String?
  public let remote: Bool

  /// 唯一标识为存储类型。
  public var id: String { type }

  /// 展示名称：优先使用后端本地化名称，缺省回退原始名或内置映射。
  public var displayName: String {
    if let i18n = nameI18n?.trimmingCharacters(in: .whitespacesAndNewlines), !i18n.isEmpty {
      return i18n
    }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? StorageManagementHelper.displayTypeLabel(for: type) : trimmed
  }

  /// 初始化目录项。
  public init(
    type: String,
    name: String,
    nameI18n: String? = nil,
    icon: String? = nil,
    remote: Bool = true
  ) {
    self.type = type
    self.name = name
    self.nameI18n = nameI18n
    self.icon = icon
    self.remote = remote
  }

  /// 旧服务端缺少 `/storage/catalog` 时的内置 7 种默认存储目录。
  public static let builtInFallback: [StorageCatalogItem] = [
    StorageCatalogItem(type: "local", name: "本地存储", nameI18n: "本地存储", remote: false),
    StorageCatalogItem(type: "alipan", name: "阿里云盘", nameI18n: "阿里云盘", remote: true),
    StorageCatalogItem(type: "u115", name: "115网盘", nameI18n: "115网盘", remote: true),
    StorageCatalogItem(type: "rclone", name: "RClone", nameI18n: "RClone", remote: true),
    StorageCatalogItem(type: "alist", name: "OpenList", nameI18n: "OpenList", remote: true),
    StorageCatalogItem(type: "alistgo", name: "AList", nameI18n: "AList", remote: true),
    StorageCatalogItem(type: "smb", name: "SMB", nameI18n: "SMB", remote: true),
  ]

  private enum CodingKeys: String, CodingKey {
    case type, name, icon, remote
    case nameI18n = "name_i18n"
  }

  /// 宽松解码目录项，保证缺失可选字段时不中断列表解析。
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    type = try container.decode(String.self, forKey: .type)
    name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? type
    nameI18n = try? container.decodeIfPresent(String.self, forKey: .nameI18n)
    icon = try? container.decodeIfPresent(String.self, forKey: .icon)
    remote = (try? container.decodeIfPresent(Bool.self, forKey: .remote)) ?? (type != "local")
  }
}

/// 存储空间使用量信息（对应 `POST /api/v1/storage/manage` 的 `usage` 动作响应）。
public struct StorageUsageInfo: Decodable, Sendable, Equatable {
  public let total: Double
  public let available: Double

  /// 初始化空间使用量。
  public init(total: Double, available: Double) {
    self.total = total
    self.available = available
  }

  /// 已用空间字节数。
  public var used: Double {
    max(0, total - available)
  }

  /// 已用比例（0...1）。
  public var usedRatio: Double {
    guard total > 0 else { return 0 }
    return min(max(used / total, 0), 1)
  }

  /// 保留一位小数的使用百分比。
  public var usagePercent: Double {
    (usedRatio * 1000).rounded() / 10
  }

  /// 解码容量数据，缺失时安全回退为 0。
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    total = (try? container.decodeIfPresent(Double.self, forKey: .total)) ?? 0
    available = (try? container.decodeIfPresent(Double.self, forKey: .available)) ?? 0
  }

  private enum CodingKeys: String, CodingKey {
    case total, available
  }
}

/// OpenList / AList 登录认证方式。
public enum AlistLoginMode: String, CaseIterable, Identifiable, Sendable {
  case username
  case token
  case guest

  /// 稳定标识。
  public var id: String { rawValue }

  /// 中文展示标签。
  public var title: String {
    switch self {
    case .username: return "用户名密码"
    case .token: return "令牌 Token"
    case .guest: return "访客模式"
    }
  }

  /// 根据现有配置推断初始登录模式（与 Web `AlistConfigDialog` 一致）。
  public static func infer(from config: [String: JSONValue]) -> AlistLoginMode {
    if case .string(let token) = config["token"],
      !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return .token
    }
    if case .string(let user) = config["username"],
      !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return .username
    }
    return .guest
  }
}

/// 存储管理纯逻辑辅助集合：命名去重、ID 生成、目录筛选与各类型配置合入校验。
public enum StorageManagementHelper {
  /// 返回存储提供方类型的中文显示名称。
  public static func displayTypeLabel(for type: String) -> String {
    switch type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "local": return "本地存储"
    case "alipan": return "阿里云盘"
    case "u115": return "115网盘"
    case "rclone": return "RClone"
    case "alist": return "OpenList"
    case "alistgo": return "AList"
    case "smb": return "SMB"
    default: return type.isEmpty ? "自定义存储" : type
    }
  }

  /// 为新增存储生成不与现有名称冲突的唯一名称（`<base>`, `<base> 2`, ...）。
  public static func uniqueName(base: String, existingNames: [String]) -> String {
    let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
    let fallbackBase = trimmedBase.isEmpty ? "存储" : trimmedBase
    let existingSet = Set(
      existingNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    )
    if !existingSet.contains(fallbackBase.lowercased()) {
      return fallbackBase
    }
    var index = 2
    while existingSet.contains("\(fallbackBase) \(index)".lowercased()) {
      index += 1
    }
    return "\(fallbackBase) \(index)"
  }

  /// 为自定义存储生成递增的默认类型标识（`custom1`, `custom2`, ...）。
  public static func nextCustomType(existingTypes: [String]) -> String {
    let existingSet = Set(
      existingTypes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    )
    var index = 1
    while existingSet.contains("custom\(index)") {
      index += 1
    }
    return "custom\(index)"
  }

  /// 生成稳定的存储实例 ID：本地存储固定为 `local`，其余为 `storage-<uuid>`。
  public static func makeInstanceID(
    for type: String,
    uuidProvider: () -> String = { UUID().uuidString }
  ) -> String {
    if type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "local" {
      return "local"
    }
    return "storage-\(uuidProvider().lowercased())"
  }

  /// 过滤可新增的存储类型目录：若已存在 `local` 实例，则隐藏本地存储选项。
  public static func availableCatalogItems(
    catalog: [StorageCatalogItem],
    existing: [StorageInstanceRecord]
  ) -> [StorageCatalogItem] {
    let hasLocal = existing.contains { $0.type.lowercased() == "local" }
    let source = catalog.isEmpty ? StorageCatalogItem.builtInFallback : catalog
    return source.filter { item in
      !(hasLocal && item.type.lowercased() == "local")
    }
  }

  /// 生成 RClone 默认配置文件路径。
  public static func defaultRcloneFilePath(for reference: String) -> String {
    let fileStem = reference == "rclone" ? "rclone" : reference
    return "/moviepilot/.config/rclone/\(fileStem).conf"
  }

  /// 合入 RClone 配置，保留未知扩展键。
  public static func buildRcloneConfig(
    base: [String: JSONValue],
    reference: String,
    filepath: String,
    content: String
  ) -> [String: JSONValue] {
    var merged = base
    let trimmedPath = filepath.trimmingCharacters(in: .whitespacesAndNewlines)
    merged["filepath"] = .string(
      trimmedPath.isEmpty ? defaultRcloneFilePath(for: reference) : trimmedPath
    )
    merged["content"] = .string(content)
    return merged
  }

  /// 合入 OpenList / AList 配置，按登录方式清理互斥认证键，保留未知扩展键。
  public static func buildAlistConfig(
    base: [String: JSONValue],
    url: String,
    loginMode: AlistLoginMode,
    username: String,
    password: String,
    token: String
  ) -> [String: JSONValue] {
    var merged = base
    merged["url"] = .string(url.trimmingCharacters(in: .whitespacesAndNewlines))
    switch loginMode {
    case .username:
      merged["username"] = .string(username.trimmingCharacters(in: .whitespacesAndNewlines))
      merged["password"] = .string(password)
      merged.removeValue(forKey: "token")
    case .token:
      merged["token"] = .string(token.trimmingCharacters(in: .whitespacesAndNewlines))
      merged.removeValue(forKey: "username")
      merged.removeValue(forKey: "password")
    case .guest:
      merged.removeValue(forKey: "username")
      merged.removeValue(forKey: "password")
      merged.removeValue(forKey: "token")
    }
    return merged
  }

  /// 解析并校验 SMB 多共享名称列表：要求非空、禁止 `.`/`..`/`/`/`\`/`:`/NUL，且大小写不敏感无重复。
  public static func parseAndValidateSMBShares(_ rawText: String) -> (
    shares: [String], error: String?
  ) {
    let names =
      rawText
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    if names.isEmpty {
      return ([], "请至少填写一个共享名称")
    }
    let forbidden = CharacterSet(charactersIn: "/\\:\u{0}")
    for name in names {
      if name == "." || name == ".." || name.rangeOfCharacter(from: forbidden) != nil {
        return (names, "共享名称不能为 . / .. 或包含 / \\ : 等非法字符")
      }
    }
    let lowered = Set(names.map { $0.lowercased() })
    if lowered.count != names.count {
      return (names, "共享名称存在重复（不区分大小写）")
    }
    return (names, nil)
  }

  /// 合入 SMB 配置：支持单共享与多共享模式切换，保留未知扩展键及可选端口。
  public static func buildSMBConfig(
    base: [String: JSONValue],
    host: String,
    port: String,
    multiShare: Bool,
    share: String,
    sharesText: String,
    username: String,
    password: String,
    domain: String
  ) -> [String: JSONValue] {
    var merged = base
    merged["host"] = .string(host.trimmingCharacters(in: .whitespacesAndNewlines))
    let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedPort.isEmpty {
      merged.removeValue(forKey: "port")
    } else if let numericPort = Int(trimmedPort) {
      merged["port"] = .number(Double(numericPort))
    } else {
      merged["port"] = .string(trimmedPort)
    }
    if multiShare {
      let parsed = parseAndValidateSMBShares(sharesText).shares
      merged["shares"] = .array(parsed.map(JSONValue.string))
      merged.removeValue(forKey: "share")
    } else {
      merged["share"] = .string(share.trimmingCharacters(in: .whitespacesAndNewlines))
      merged.removeValue(forKey: "shares")
    }
    merged["username"] = .string(username.trimmingCharacters(in: .whitespacesAndNewlines))
    merged["password"] = .string(password)
    let trimmedDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedDomain.isEmpty {
      merged.removeValue(forKey: "domain")
    } else {
      merged["domain"] = .string(trimmedDomain)
    }
    return merged
  }
}
