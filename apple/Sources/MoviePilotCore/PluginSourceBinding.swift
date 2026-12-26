import Foundation

/// 服务端保存的在线更新身份与最近载荷来源；缺失或无效 revision（< 1）时禁止换源。
public struct PluginSourceIdentity: Decodable, Sendable, Equatable {
  public let trustedSourceType: String
  public let trustedSourceKey: String?
  public let payloadSourceType: String
  public let payloadSourceKey: String?
  public let revision: Int?

  public init(
    trustedSourceType: String,
    trustedSourceKey: String?,
    payloadSourceType: String = "unknown",
    payloadSourceKey: String? = nil,
    revision: Int?
  ) {
    self.trustedSourceType = trustedSourceType
    self.trustedSourceKey = trustedSourceKey
    self.payloadSourceType = payloadSourceType
    self.payloadSourceKey = payloadSourceKey
    self.revision = revision.flatMap { $0 >= 1 ? $0 : nil }
  }

  /// 本地载荷或遗留身份不代表已经绑定在线仓库。
  public var hasTrustedOnlineSource: Bool {
    guard trustedSourceType == "official" || trustedSourceType == "third_party" else {
      return false
    }
    return !(trustedSourceKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
  }

  /// 服务端返回当前客户端尚未识别的可信来源类型时，不得误判为未绑定。
  public var hasUnsupportedTrustedType: Bool {
    trustedSourceType != "unknown"
      && trustedSourceType != "official"
      && trustedSourceType != "third_party"
  }

  /// 服务端换源接口要求 CAS revision >= 1。
  public var hasValidRevision: Bool {
    (revision ?? 0) >= 1
  }

  /// 仅在载荷为本地或与可信绑定来源不一致时单独展示运行来源，避免重复信息。
  public var shouldShowPayloadSource: Bool {
    if payloadSourceType == "local" { return true }
    guard let key = payloadSourceKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty
    else { return false }
    return !hasTrustedOnlineSource || key != trustedSourceKey
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let rawTrusted = (try container.decodeIfPresent(String.self, forKey: .trustedSourceType))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    trustedSourceType = (rawTrusted?.isEmpty == false ? rawTrusted! : "unknown")
    let rawKey = (try container.decodeIfPresent(String.self, forKey: .trustedSourceKey))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    trustedSourceKey = rawKey?.isEmpty == false ? rawKey : nil
    let rawPayloadType = (try container.decodeIfPresent(String.self, forKey: .payloadSourceType))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    payloadSourceType = (rawPayloadType?.isEmpty == false ? rawPayloadType! : "unknown")
    let rawPayloadKey = (try container.decodeIfPresent(String.self, forKey: .payloadSourceKey))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    payloadSourceKey = rawPayloadKey?.isEmpty == false ? rawPayloadKey : nil
    let rawRevision = try container.decodeIfPresent(Int.self, forKey: .revision)
    revision = rawRevision.flatMap { $0 >= 1 ? $0 : nil }
  }

  private enum CodingKeys: String, CodingKey {
    case trustedSourceType = "trusted_source_type"
    case trustedSourceKey = "trusted_source_key"
    case payloadSourceType = "payload_source_type"
    case payloadSourceKey = "payload_source_key"
    case revision
  }
}

/// 来源选项只携带仓库标识与版本元数据，不直接请求第三方仓库。
public struct PluginSourceCandidate: Decodable, Sendable, Equatable {
  public let sourceType: String
  public let sourceKey: String?
  public let repoURL: String?
  public let packageGeneration: String
  public let pluginVersion: String?

  public init(
    sourceType: String,
    sourceKey: String?,
    repoURL: String?,
    packageGeneration: String,
    pluginVersion: String?
  ) {
    self.sourceType = sourceType
    self.sourceKey = sourceKey
    self.repoURL = repoURL
    self.packageGeneration = packageGeneration
    self.pluginVersion = pluginVersion
  }

  /// 在线绑定仅接受已知类型、稳定来源键和不含凭据的 HTTP(S) 地址。
  public var isOnline: Bool {
    guard sourceType == "official" || sourceType == "third_party" else { return false }
    guard let key = sourceKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
      return false
    }
    return PluginSourceBinding.safeURL(repoURL) != nil
  }

  /// 来源类型面向用户的简短标签。
  public var sourceTypeLabel: String {
    switch sourceType {
    case "official": "官方"
    case "third_party": "第三方"
    case "local": "本地"
    default: "未知"
    }
  }

  /// 仓库标识仅用于显示，绝不根据标签反推可提交的 URL。
  public var displayLabel: String {
    if sourceType == "local" {
      return localDisplayPath ?? "本地"
    }
    return PluginSourceBinding.sourceKeyLabel(sourceKey)
  }

  /// 提取本地候选的可读短路径；非本地候选返回 nil。
  public var localDisplayPath: String? {
    guard sourceType == "local",
      var raw = repoURL?.trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.isEmpty
    else { return nil }
    if let range = raw.range(of: #"^local://[^?]+\?path="#, options: .regularExpression) {
      raw.removeSubrange(range)
    }
    if let amp = raw.range(of: "&version=") { raw = String(raw[..<amp.lowerBound]) }
    if let amp = raw.range(of: "&package_version=") { raw = String(raw[..<amp.lowerBound]) }
    let decoded = raw.removingPercentEncoding ?? raw
    let parts = decoded.split(separator: "/").filter { !$0.isEmpty }
    if parts.count > 2 {
      return "…/\(parts.suffix(2).joined(separator: "/"))"
    }
    return parts.isEmpty ? nil : decoded
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    guard
      let rawType = (try container.decodeIfPresent(String.self, forKey: .sourceType))?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !rawType.isEmpty
    else {
      throw DecodingError.dataCorruptedError(
        forKey: .sourceType, in: container, debugDescription: "插件来源候选缺少类型")
    }
    sourceType = rawType
    let rawKey = (try container.decodeIfPresent(String.self, forKey: .sourceKey))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    sourceKey = rawKey?.isEmpty == false ? rawKey : nil
    let rawRepo = (try container.decodeIfPresent(String.self, forKey: .repoURL))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    repoURL = rawRepo?.isEmpty == false ? rawRepo : nil
    packageGeneration =
      (try container.decodeIfPresent(String.self, forKey: .packageGeneration)) ?? ""
    let rawVer = (try container.decodeIfPresent(String.self, forKey: .pluginVersion))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    pluginVersion = rawVer?.isEmpty == false ? rawVer : nil
  }

  private enum CodingKeys: String, CodingKey {
    case sourceType = "source_type"
    case sourceKey = "source_key"
    case repoURL = "repo_url"
    case packageGeneration = "package_generation"
    case pluginVersion = "plugin_version"
  }
}

/// 当前来源状态；候选不完整时仍允许用户明确确认服务端已经返回的可用来源。
public struct PluginSourceOptions: Decodable, Sendable, Equatable {
  public let pluginID: String
  public let inventoryComplete: Bool
  public let selectionStatus: String
  public let selectionReason: String
  public let identity: PluginSourceIdentity?
  public let candidates: [PluginSourceCandidate]

  public init(
    pluginID: String,
    inventoryComplete: Bool = true,
    selectionStatus: String,
    selectionReason: String,
    identity: PluginSourceIdentity?,
    candidates: [PluginSourceCandidate]
  ) {
    self.pluginID = pluginID
    self.inventoryComplete = inventoryComplete
    self.selectionStatus = selectionStatus
    self.selectionReason = selectionReason
    self.identity = identity
    self.candidates = candidates
  }

  /// 官方来源置顶，其次按来源键稳定排序；已绑定仓库不出现在换源目标中，本地候选永远只读。
  public var actionCandidates: [PluginSourceCandidate] {
    var seen = Set<String>()
    let boundKey = identity?.hasTrustedOnlineSource == true ? identity?.trustedSourceKey : nil
    let filtered = candidates.filter { candidate in
      guard candidate.isOnline, let key = candidate.sourceKey else { return false }
      if let boundKey, key == boundKey { return false }
      return seen.insert(key).inserted
    }
    return filtered.sorted { lhs, rhs in
      let lhsRank = lhs.sourceType == "official" ? 0 : 1
      let rhsRank = rhs.sourceType == "official" ? 0 : 1
      if lhsRank != rhsRank { return lhsRank < rhsRank }
      return (lhs.sourceKey ?? "").lowercased() < (rhs.sourceKey ?? "").lowercased()
    }
  }

  /// 安装未安装插件时展示的全部可用候选（本地 + 在线），官方与本地排前。
  public var installCandidates: [PluginSourceCandidate] {
    candidates.sorted { lhs, rhs in
      func rank(_ type: String) -> Int {
        switch type {
        case "local": 0
        case "official": 1
        default: 2
        }
      }
      let l = rank(lhs.sourceType)
      let r = rank(rhs.sourceType)
      if l != r { return l < r }
      return lhs.displayLabel.lowercased() < rhs.displayLabel.lowercased()
    }
  }

  /// 首个本地候选（只读展示，不参与在线绑定）。
  public var localCandidate: PluginSourceCandidate? {
    candidates.first { $0.sourceType == "local" }
  }

  private enum CodingKeys: String, CodingKey {
    case pluginID = "plugin_id"
    case inventoryComplete = "inventory_complete"
    case selectionStatus = "selection_status"
    case selectionReason = "selection_reason"
    case identity
    case candidates
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    guard
      let rawID = (try container.decodeIfPresent(String.self, forKey: .pluginID))?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !rawID.isEmpty
    else {
      throw DecodingError.dataCorruptedError(
        forKey: .pluginID, in: container, debugDescription: "插件来源响应缺少 plugin_id")
    }
    pluginID = rawID
    inventoryComplete =
      (try container.decodeIfPresent(Bool.self, forKey: .inventoryComplete)) ?? false
    selectionStatus =
      (try container.decodeIfPresent(String.self, forKey: .selectionStatus)) ?? "incomplete"
    selectionReason = (try container.decodeIfPresent(String.self, forKey: .selectionReason)) ?? ""
    identity = try container.decodeIfPresent(PluginSourceIdentity.self, forKey: .identity)
    candidates = try container.decode([PluginSourceCandidate].self, forKey: .candidates)
  }
}

/// 兼容标准 `{success, data, message}` 信封与裸 `PluginSourceOptions` 响应。
public struct PluginSourceOptionsResponse: Decodable, Sendable {
  public let success: Bool?
  public let message: String?
  public let options: PluginSourceOptions?

  private enum CodingKeys: String, CodingKey {
    case success
    case message
    case data
    case pluginID = "plugin_id"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if container.contains(.success) {
      success = try container.decodeIfPresent(Bool.self, forKey: .success)
      message = try container.decodeIfPresent(String.self, forKey: .message)
      if success == true {
        options = try container.decode(PluginSourceOptions.self, forKey: .data)
      } else {
        options = nil
      }
    } else if container.contains(.pluginID) {
      success = true
      message = nil
      options = try PluginSourceOptions(from: decoder)
    } else {
      throw DecodingError.dataCorruptedError(
        forKey: .data, in: container, debugDescription: "插件来源响应格式异常")
    }
  }
}

/// 来源安装结果保留重启要求，避免把依赖尚未生效提示成完全就绪。
public struct PluginSourceInstallOutcome: Decodable, Sendable, Equatable {
  public let restartRequired: Bool
  public let message: String?

  public init(restartRequired: Bool, message: String? = nil) {
    self.restartRequired = restartRequired
    self.message = message
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    restartRequired = (try container.decodeIfPresent(Bool.self, forKey: .restartRequired)) ?? false
    message = nil
  }

  private enum CodingKeys: String, CodingKey {
    case restartRequired = "restart_required"
  }
}

/// 二次确认时冻结目标仓库和来源 revision，不随后台读取悄悄改变用户确认内容。
public struct PluginSourceConfirmation: Sendable, Equatable {
  public let target: PluginSourceCandidate
  public let currentSource: String
  public let expectedRevision: Int?

  public init(target: PluginSourceCandidate, currentSource: String, expectedRevision: Int?) {
    self.target = target
    self.currentSource = currentSource
    self.expectedRevision = expectedRevision
  }

  public var isChange: Bool { expectedRevision != nil }
  public var isThirdParty: Bool { target.sourceType == "third_party" }
  public var title: String { isChange ? "确认更换仓库" : "确认绑定仓库" }
  public var actionLabel: String { isChange ? "确认更换" : "确认绑定" }

  /// 与网页和 Android 一致，明确告知确认会安装目标当前版本，第三方来源附带风险提示。
  public func description(pluginName: String) -> String {
    let targetLabel = PluginSourceBinding.sourceKeyLabel(target.sourceKey)
    var text =
      isChange
      ? "将插件「\(pluginName)」的仓库从 \(currentSource) 更换为 \(targetLabel)。确认后会立即安装该仓库的当前版本。"
      : "将插件「\(pluginName)」绑定到 \(targetLabel)。确认后会立即安装该仓库的当前版本。"
    if isThirdParty {
      text += "\n\n这是第三方仓库，后续更新将来自该仓库，请确认来源可信后继续。"
    }
    return text
  }
}

/// 插件来源校验与确认构建纯逻辑（三端语义一致）。
public enum PluginSourceBinding {
  /// 仓库标识仅用于显示，绝不根据标签反推可提交的 URL。
  public static func sourceKeyLabel(_ key: String?) -> String {
    guard let raw = key?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return "未知"
    }
    let stripped = raw.hasPrefix("github:") ? String(raw.dropFirst("github:".count)) : raw
    return stripped.isEmpty ? "未知" : stripped
  }

  /// 在线仓库 URL 仅允许无凭据、无空白的绝对 HTTP(S) 地址。
  public static func safeURL(_ raw: String?) -> String? {
    guard let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      !clean.isEmpty, clean.count <= 2048,
      !clean.contains(where: { $0.isWhitespace }),
      let components = URLComponents(string: clean),
      let scheme = components.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = components.host, !host.isEmpty,
      components.user == nil, components.password == nil
    else { return nil }
    return clean
  }

  /// 仅从当前权威候选中建立确认；未知身份、不支持的新类型、当前仓库和缺失/无效 revision 均不可提交。
  public static func confirmation(
    options: PluginSourceOptions?,
    selectedKey: String?
  ) -> PluginSourceConfirmation? {
    guard let options, let selectedKey, !selectedKey.isEmpty else { return nil }
    if options.identity?.hasUnsupportedTrustedType == true { return nil }
    guard let candidate = options.actionCandidates.first(where: { $0.sourceKey == selectedKey })
    else { return nil }
    let bound = options.identity?.hasTrustedOnlineSource == true
    let revision: Int?
    if bound {
      guard let rev = options.identity?.revision, rev >= 1 else { return nil }
      revision = rev
    } else {
      revision = nil
    }
    return PluginSourceConfirmation(
      target: candidate,
      currentSource: bound ? sourceKeyLabel(options.identity?.trustedSourceKey) : "未绑定",
      expectedRevision: revision
    )
  }
}
