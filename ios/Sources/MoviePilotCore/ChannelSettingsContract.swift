import Foundation

/// 新版通知渠道设置总快照（对应 `GET /api/v1/notification/channels`）。
public struct ChannelSettingsSnapshot: Decodable, Sendable, Equatable {
  public let connections: [ChannelConnectionInfoRecord]
  public let notifications: [ChannelNotificationRoute]
  public let interactions: [ChannelInteractionPolicy]
  public let notificationTargetKinds: [String: [String]]
  public let admissionModes: [String: [String]]
  public let ruleKinds: [String: [String]]
  public let orders: [String: [String]]
  public let providers: [String: String]
  public let capabilities: [String: ChannelPlatformCapabilitiesRecord]
  public let canEditProviderConfig: Bool
  public let canDeleteConnections: Bool

  /// 初始化渠道设置快照。
  public init(
    connections: [ChannelConnectionInfoRecord] = [],
    notifications: [ChannelNotificationRoute] = [],
    interactions: [ChannelInteractionPolicy] = [],
    notificationTargetKinds: [String: [String]] = [:],
    admissionModes: [String: [String]] = [:],
    ruleKinds: [String: [String]] = [:],
    orders: [String: [String]] = [:],
    providers: [String: String] = [:],
    capabilities: [String: ChannelPlatformCapabilitiesRecord] = [:],
    canEditProviderConfig: Bool = true,
    canDeleteConnections: Bool = true
  ) {
    self.connections = connections
    self.notifications = notifications
    self.interactions = interactions
    self.notificationTargetKinds = notificationTargetKinds
    self.admissionModes = admissionModes
    self.ruleKinds = ruleKinds
    self.orders = orders
    self.providers = providers
    self.capabilities = capabilities
    self.canEditProviderConfig = canEditProviderConfig
    self.canDeleteConnections = canDeleteConnections
  }

  /// 按 `orders["notification"]` 排列后的连接列表，未列入顺序的新连接追加至末尾。
  public var orderedConnections: [ChannelConnectionInfoRecord] {
    ChannelSettingsHelper.orderedConnections(from: self)
  }

  /// 读取指定连接的通知路由。
  public func notificationRoute(for connectionID: String) -> ChannelNotificationRoute? {
    notifications.first(where: { $0.connectionId == connectionID })
  }

  /// 读取指定连接的交互策略（若当前平台支持交互）。
  public func interactionPolicy(for connectionID: String) -> ChannelInteractionPolicy? {
    interactions.first(where: { $0.connectionId == connectionID })
  }

  /// 读取指定连接的平台能力描述。
  public func capability(for connectionID: String) -> ChannelPlatformCapabilitiesRecord {
    capabilities[connectionID] ?? ChannelPlatformCapabilitiesRecord()
  }

  /// 解码渠道设置总快照，对可选扩展字典提供默认空值。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    connections = try c.decode([ChannelConnectionInfoRecord].self, forKey: .connections)
    notifications = try c.decode([ChannelNotificationRoute].self, forKey: .notifications)
    interactions = try c.decode([ChannelInteractionPolicy].self, forKey: .interactions)
    var owners: [String: String] = [:]
    for item in connections {
      guard owners.updateValue(item.identityNamespace, forKey: item.id) == nil else {
        throw NoticeFailure.invalid
      }
    }
    guard Set(notifications.map(\.connectionId)).count == notifications.count,
      Set(interactions.map(\.connectionId)).count == interactions.count,
      notifications.allSatisfy({ owners[$0.connectionId] == $0.identityNamespace }),
      interactions.allSatisfy({ owners[$0.connectionId] == $0.identityNamespace })
    else { throw NoticeFailure.invalid }
    notificationTargetKinds =
      (try c.decodeIfPresent([String: [String]].self, forKey: .notificationTargetKinds)) ?? [:]
    admissionModes =
      (try c.decodeIfPresent([String: [String]].self, forKey: .admissionModes)) ?? [:]
    ruleKinds = (try c.decodeIfPresent([String: [String]].self, forKey: .ruleKinds)) ?? [:]
    orders = (try c.decodeIfPresent([String: [String]].self, forKey: .orders)) ?? [:]
    providers = (try c.decodeIfPresent([String: String].self, forKey: .providers)) ?? [:]
    capabilities =
      (try c.decodeIfPresent(
        [String: ChannelPlatformCapabilitiesRecord].self, forKey: .capabilities))
      ?? [:]
    canEditProviderConfig =
      (try c.decodeIfPresent(Bool.self, forKey: .canEditProviderConfig)) ?? true
    canDeleteConnections =
      (try c.decodeIfPresent(Bool.self, forKey: .canDeleteConnections)) ?? true
  }

  private enum CodingKeys: String, CodingKey {
    case connections, notifications, interactions, orders, providers, capabilities
    case notificationTargetKinds = "notification_target_kinds"
    case admissionModes = "admission_modes"
    case ruleKinds = "rule_kinds"
    case canEditProviderConfig = "can_edit_provider_config"
    case canDeleteConnections = "can_delete_connections"
  }
}

/// 共享渠道连接摘要（对应 `ChannelConnectionInfo`）。
public struct ChannelConnectionInfoRecord: Decodable, Sendable, Identifiable, Equatable {
  public let id: String
  public let name: String
  public let provider: String
  public let mode: String
  public let identityNamespace: String
  public let enabled: Bool
  public let revision: Int
  public let credentialStatus: String
  public let inboundTokenConfigured: Bool
  public let canRotateCredential: Bool

  /// 是否处于平台身份待核验暂停状态。
  public var requiresVerification: Bool {
    credentialStatus == "verification_required"
  }

  /// 初始化连接摘要。
  public init(
    id: String,
    name: String,
    provider: String,
    mode: String = "standard",
    identityNamespace: String = "",
    enabled: Bool = true,
    revision: Int = 1,
    credentialStatus: String = "ready",
    inboundTokenConfigured: Bool = false,
    canRotateCredential: Bool = false
  ) {
    self.id = id
    self.name = name
    self.provider = provider
    self.mode = mode
    self.identityNamespace = identityNamespace
    self.enabled = enabled
    self.revision = revision
    self.credentialStatus = credentialStatus
    self.inboundTokenConfigured = inboundTokenConfigured
    self.canRotateCredential = canRotateCredential
  }

  /// 解码连接摘要。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    provider = try c.decode(String.self, forKey: .provider)
    mode = (try c.decodeIfPresent(String.self, forKey: .mode)) ?? "standard"
    identityNamespace = try c.decode(String.self, forKey: .identityNamespace)
    guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !identityNamespace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw NoticeFailure.invalid }
    enabled = try c.decode(Bool.self, forKey: .enabled)
    revision = try c.decode(Int.self, forKey: .revision)
    guard revision > 0 else { throw NoticeFailure.invalid }
    credentialStatus = (try c.decodeIfPresent(String.self, forKey: .credentialStatus)) ?? "ready"
    inboundTokenConfigured =
      (try c.decodeIfPresent(Bool.self, forKey: .inboundTokenConfigured)) ?? false
    canRotateCredential =
      (try c.decodeIfPresent(Bool.self, forKey: .canRotateCredential)) ?? false
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, provider, mode, enabled, revision
    case identityNamespace = "identity_namespace"
    case credentialStatus = "credential_status"
    case inboundTokenConfigured = "inbound_token_configured"
    case canRotateCredential = "can_rotate_credential"
  }
}

/// 平台能力与表单扩展描述（对应 `ChannelPlatformCapabilities`）。
public struct ChannelPlatformCapabilitiesRecord: Decodable, Sendable, Equatable {
  public let ruleKinds: [String]
  public let targetKinds: [String]
  public let accountTargets: Bool
  public let legacyUsernames: Bool
  public let threadId: Bool
  public let ruleLabels: [String: String]
  public let targetLabels: [String: String]
  public let interactionForm: String?
  public let inboundToken: Bool
  public let loginManagement: Bool
  public let credentialLabel: String
  public let credentialAction: String

  /// 初始化平台能力描述。
  public init(
    ruleKinds: [String] = [],
    targetKinds: [String] = [],
    accountTargets: Bool = false,
    legacyUsernames: Bool = false,
    threadId: Bool = false,
    ruleLabels: [String: String] = [:],
    targetLabels: [String: String] = [:],
    interactionForm: String? = nil,
    inboundToken: Bool = false,
    loginManagement: Bool = false,
    credentialLabel: String = "channelSettings.newCredential",
    credentialAction: String = "channelSettings.rotateCredential"
  ) {
    self.ruleKinds = ruleKinds
    self.targetKinds = targetKinds
    self.accountTargets = accountTargets
    self.legacyUsernames = legacyUsernames
    self.threadId = threadId
    self.ruleLabels = ruleLabels
    self.targetLabels = targetLabels
    self.interactionForm = interactionForm
    self.inboundToken = inboundToken
    self.loginManagement = loginManagement
    self.credentialLabel = credentialLabel
    self.credentialAction = credentialAction
  }

  /// 解码平台能力描述。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    ruleKinds = (try? c.decodeIfPresent([String].self, forKey: .ruleKinds)) ?? []
    targetKinds = (try? c.decodeIfPresent([String].self, forKey: .targetKinds)) ?? []
    accountTargets = (try? c.decodeIfPresent(Bool.self, forKey: .accountTargets)) ?? false
    legacyUsernames = (try? c.decodeIfPresent(Bool.self, forKey: .legacyUsernames)) ?? false
    threadId = (try? c.decodeIfPresent(Bool.self, forKey: .threadId)) ?? false
    ruleLabels = (try? c.decodeIfPresent([String: String].self, forKey: .ruleLabels)) ?? [:]
    targetLabels = (try? c.decodeIfPresent([String: String].self, forKey: .targetLabels)) ?? [:]
    interactionForm = try? c.decodeIfPresent(String.self, forKey: .interactionForm)
    inboundToken = (try? c.decodeIfPresent(Bool.self, forKey: .inboundToken)) ?? false
    loginManagement = (try? c.decodeIfPresent(Bool.self, forKey: .loginManagement)) ?? false
    credentialLabel =
      (try? c.decodeIfPresent(String.self, forKey: .credentialLabel))
      ?? "channelSettings.newCredential"
    credentialAction =
      (try? c.decodeIfPresent(String.self, forKey: .credentialAction))
      ?? "channelSettings.rotateCredential"
  }

  private enum CodingKeys: String, CodingKey {
    case ruleKinds = "rule_kinds"
    case targetKinds = "target_kinds"
    case accountTargets = "account_targets"
    case legacyUsernames = "legacy_usernames"
    case threadId = "thread_id"
    case ruleLabels = "rule_labels"
    case targetLabels = "target_labels"
    case interactionForm = "interaction_form"
    case inboundToken = "inbound_token"
    case loginManagement = "login_management"
    case credentialLabel = "credential_label"
    case credentialAction = "credential_action"
  }
}

/// 通知发送时间窗口（24 小时制 `HH:MM`，支持跨午夜）。
public struct ChannelNotificationSendTime: Codable, Sendable, Equatable {
  public var start: String
  public var end: String

  /// 初始化时间窗口。
  public init(start: String = "00:00", end: String = "23:59") {
    self.start = start
    self.end = end
  }

  /// 校验 `HH:MM` 格式是否有效。
  public static func isValidClock(_ value: String) -> Bool {
    value.range(of: #"^(?:[01][0-9]|2[0-3]):[0-5][0-9]$"#, options: .regularExpression) != nil
  }

  /// 起止时间均合法时返回 true。
  public var isValid: Bool {
    Self.isValidClock(start) && Self.isValidClock(end)
  }
}

/// 单条通知投递规则（对应 `NotificationRule`）。
public struct ChannelNotificationRule: Codable, Sendable, Equatable, Identifiable {
  public var localID: UUID
  public var name: String
  public var sendTime: ChannelNotificationSendTime?
  public var messageTypes: [String]
  public var enabled: Bool
  public var audience: String
  public var audiences: [String]?
  public var kind: String
  public var target: String?
  public var threadId: String?
  public var fallbackOnly: Bool
  public var legacyUsernames: [String]
  public var ownerIdentity: String?

  /// SwiftUI 列表稳定标识（不参与 JSON 序列化）。
  public var id: UUID { localID }

  /// 解析后的多选通知范围（空数组表示沿用全局通知范围）。
  public var matchedAudiences: [String] {
    if let audiences {
      return audiences
    }
    return audience == "any" || audience.isEmpty ? [] : [audience]
  }

  /// 初始化通知规则。
  public init(
    localID: UUID = UUID(),
    name: String = "",
    sendTime: ChannelNotificationSendTime? = nil,
    messageTypes: [String] = [],
    enabled: Bool = true,
    audience: String = "any",
    audiences: [String]? = [],
    kind: String = "bound",
    target: String? = nil,
    threadId: String? = nil,
    fallbackOnly: Bool = false,
    legacyUsernames: [String] = [],
    ownerIdentity: String? = nil
  ) {
    self.localID = localID
    self.name = name
    self.sendTime = sendTime
    self.messageTypes = messageTypes
    self.enabled = enabled
    self.audience = audience
    self.audiences = audiences
    self.kind = kind
    self.target = target
    self.threadId = threadId
    self.fallbackOnly = fallbackOnly
    self.legacyUsernames = legacyUsernames
    self.ownerIdentity = ownerIdentity
  }

  /// 解码通知规则并自动生成本地列表标识。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    localID = UUID()
    name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    sendTime = try c.decodeIfPresent(ChannelNotificationSendTime.self, forKey: .sendTime)
    messageTypes = try c.decode([String].self, forKey: .messageTypes)
    enabled = (try c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    audience = (try c.decodeIfPresent(String.self, forKey: .audience)) ?? "any"
    audiences = try c.decodeIfPresent([String].self, forKey: .audiences)
    kind = try c.decode(String.self, forKey: .kind)
    target = try c.decodeIfPresent(String.self, forKey: .target)
    threadId = try c.decodeIfPresent(String.self, forKey: .threadId)
    fallbackOnly = (try c.decodeIfPresent(Bool.self, forKey: .fallbackOnly)) ?? false
    legacyUsernames = (try c.decodeIfPresent([String].self, forKey: .legacyUsernames)) ?? []
    ownerIdentity = try c.decodeIfPresent(String.self, forKey: .ownerIdentity)
  }

  /// 编码为严格满足后端 `NotificationRule` (`extra="forbid"`) 契约的 JSON。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    let normalized = normalizedForSubmit()
    try c.encode(normalized.name, forKey: .name)
    try c.encodeIfPresent(normalized.sendTime, forKey: .sendTime)
    try c.encode(normalized.messageTypes, forKey: .messageTypes)
    try c.encode(normalized.enabled, forKey: .enabled)
    try c.encode(normalized.audience, forKey: .audience)
    try c.encode(normalized.audiences ?? [], forKey: .audiences)
    try c.encode(normalized.kind, forKey: .kind)
    if let target = normalized.target {
      try c.encode(target, forKey: .target)
    } else {
      try c.encodeNil(forKey: .target)
    }
    if let threadId = normalized.threadId {
      try c.encode(threadId, forKey: .threadId)
    } else {
      try c.encodeNil(forKey: .threadId)
    }
    try c.encode(normalized.fallbackOnly, forKey: .fallbackOnly)
    try c.encode(normalized.legacyUsernames, forKey: .legacyUsernames)
    if let ownerIdentity = normalized.ownerIdentity {
      try c.encode(ownerIdentity, forKey: .ownerIdentity)
    } else {
      try c.encodeNil(forKey: .ownerIdentity)
    }
  }

  /// 规整提交字段：裁剪空白、按目标类型清理无效地址/话题并同步 `audience` 与 `audiences`。
  public func normalizedForSubmit() -> ChannelNotificationRule {
    var copy = self
    copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let needsTarget = ["account", "user", "conversation"].contains(kind)
    let trimmedTarget = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    copy.target = needsTarget && !trimmedTarget.isEmpty ? trimmedTarget : nil
    let trimmedThread = threadId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    copy.threadId = kind == "conversation" && !trimmedThread.isEmpty ? trimmedThread : nil
    let trimmedOwner = ownerIdentity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    copy.ownerIdentity = trimmedOwner.isEmpty ? nil : trimmedOwner

    var dedupedAudiences: [String] = []
    for item in matchedAudiences where !dedupedAudiences.contains(item) {
      dedupedAudiences.append(item)
    }
    if kind == "all" {
      dedupedAudiences = ["all"]
    }
    copy.audiences = dedupedAudiences
    copy.audience = dedupedAudiences.count == 1 ? dedupedAudiences[0] : "any"
    copy.legacyUsernames =
      legacyUsernames
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    return copy
  }

  /// 校验单条通知规则是否符合后端约束，返回首个错误提示。
  public func validationError(
    allowedKinds: [String],
    capabilities: ChannelPlatformCapabilitiesRecord
  ) -> String? {
    let normalized = normalizedForSubmit()
    if normalized.name.count > 80 {
      return "规则名称不能超过 80 个字符"
    }
    if !allowedKinds.isEmpty && !allowedKinds.contains(normalized.kind)
      && normalized.kind != "review"
    {
      return "当前渠道不支持所选接收对象类型"
    }
    if normalized.kind == "review" && normalized.enabled {
      return "待确认规则须选定明确的接收对象后才能启用"
    }
    if normalized.enabled && normalized.messageTypes.isEmpty {
      return "启用规则前请至少选择一个消息类型"
    }
    let needsTarget = ["account", "user", "conversation"].contains(normalized.kind)
    if needsTarget && normalized.target == nil {
      return "指定账号、用户或会话必须填写接收对象"
    }
    if let thread = normalized.threadId, !thread.isEmpty {
      if normalized.kind != "conversation" || !capabilities.threadId {
        return "只有支持话题的会话目标才可填写话题 ID"
      }
      if thread.count > 160 {
        return "话题 ID 不能超过 160 个字符"
      }
    }
    let validScopes = ChannelSettingsHelper.allowedAudiences(for: normalized.kind)
    let rawAudiences = matchedAudiences
    if normalized.kind == "all" && rawAudiences != ["all"] {
      return "平台全体成员投递必须限定为「全体用户通知」"
    }
    if rawAudiences.contains("user")
      && !["bound", "account", "review"].contains(normalized.kind)
    {
      return "操作用户通知只可投递至绑定地址或指定账号"
    }
    if !rawAudiences.allSatisfy({ validScopes.contains($0) }) {
      return "所选通知范围与当前接收对象类型不兼容"
    }
    if let window = normalized.sendTime, !window.isValid {
      return "发送时间必须为有效的 HH:MM 格式（00:00 - 23:59）"
    }
    return nil
  }

  private enum CodingKeys: String, CodingKey {
    case name, enabled, audience, audiences, kind, target
    case sendTime = "send_time"
    case messageTypes = "message_types"
    case threadId = "thread_id"
    case fallbackOnly = "fallback_only"
    case legacyUsernames = "legacy_usernames"
    case ownerIdentity = "owner_identity"
  }
}

/// 单个连接的通知路由配置（对应 `NotificationRoute`）。
public struct ChannelNotificationRoute: Decodable, Sendable, Equatable {
  public let connectionId: String
  public let identityNamespace: String
  public let enabled: Bool
  public let messageTypes: [String]
  public let rules: [ChannelNotificationRule]?
  public let revision: Int

  /// 初始化通知路由。
  public init(
    connectionId: String,
    identityNamespace: String = "",
    enabled: Bool = true,
    messageTypes: [String] = [],
    rules: [ChannelNotificationRule]? = nil,
    revision: Int = 1
  ) {
    self.connectionId = connectionId
    self.identityNamespace = identityNamespace
    self.enabled = enabled
    self.messageTypes = messageTypes
    self.rules = rules
    self.revision = revision
  }

  /// 解码通知路由。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    connectionId = try c.decode(String.self, forKey: .connectionId)
    identityNamespace = try c.decode(String.self, forKey: .identityNamespace)
    guard !connectionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !identityNamespace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw NoticeFailure.invalid }
    enabled = try c.decode(Bool.self, forKey: .enabled)
    messageTypes = (try c.decodeIfPresent([String].self, forKey: .messageTypes)) ?? []
    rules = try c.decodeIfPresent([ChannelNotificationRule].self, forKey: .rules)
    revision = try c.decode(Int.self, forKey: .revision)
    guard revision > 0 else { throw NoticeFailure.invalid }
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, rules, revision
    case connectionId = "connection_id"
    case identityNamespace = "identity_namespace"
    case messageTypes = "message_types"
  }
}

/// 交互自动下载匹配规则（对应 `InteractionMatch`）。
public struct ChannelInteractionMatch: Codable, Sendable, Equatable, Identifiable {
  public var localID: UUID
  public var name: String
  public var kind: String
  public var target: String?
  public var enabled: Bool

  /// SwiftUI 列表稳定标识。
  public var id: UUID { localID }

  /// 初始化交互匹配规则。
  public init(
    localID: UUID = UUID(),
    name: String = "",
    kind: String = "user",
    target: String? = nil,
    enabled: Bool = true
  ) {
    self.localID = localID
    self.name = name
    self.kind = kind
    self.target = target
    self.enabled = enabled
  }

  /// 解码交互匹配规则。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    localID = UUID()
    name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    kind = try c.decode(String.self, forKey: .kind)
    target = try c.decodeIfPresent(String.self, forKey: .target)
    enabled = (try c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
  }

  /// 编码为严格满足 `InteractionMatch` (`extra="forbid"`) 的 JSON。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .name)
    try c.encode(kind, forKey: .kind)
    let trimmedTarget = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if kind == "private" || trimmedTarget.isEmpty {
      try c.encodeNil(forKey: .target)
    } else {
      try c.encode(trimmedTarget, forKey: .target)
    }
    try c.encode(enabled, forKey: .enabled)
  }

  /// 校验匹配规则（私聊无需目标 ID，用户/群组必填目标 ID）。
  public var validationError: String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).count > 80 {
      return "规则名称不能超过 80 个字符"
    }
    let trimmed = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if kind != "private" && trimmed.isEmpty {
      return "用户或群组匹配规则必须填写目标 ID"
    }
    return nil
  }

  private enum CodingKeys: String, CodingKey {
    case name, kind, target, enabled
  }
}

/// 首次使用准入规则（对应 `AdmissionRule`）。
public struct ChannelAdmissionRule: Codable, Sendable, Equatable, Identifiable {
  public var localID: UUID
  public var name: String
  public var kind: String
  public var target: String?
  public var enabled: Bool
  public var scopes: [String]

  /// SwiftUI 列表稳定标识。
  public var id: UUID { localID }

  /// 初始化准入规则。
  public init(
    localID: UUID = UUID(),
    name: String = "",
    kind: String = "user",
    target: String? = nil,
    enabled: Bool = true,
    scopes: [String] = ["search", "subscribe", "download"]
  ) {
    self.localID = localID
    self.name = name
    self.kind = kind
    self.target = target
    self.enabled = enabled
    self.scopes = scopes
  }

  /// 解码准入规则。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    localID = UUID()
    name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    kind = try c.decode(String.self, forKey: .kind)
    target = try c.decodeIfPresent(String.self, forKey: .target)
    enabled = (try c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    scopes = try c.decode([String].self, forKey: .scopes)
  }

  /// 编码为严格满足 `AdmissionRule` (`extra="forbid"`) 的 JSON。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .name)
    try c.encode(kind, forKey: .kind)
    let trimmedTarget = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if kind == "private" || trimmedTarget.isEmpty {
      try c.encodeNil(forKey: .target)
    } else {
      try c.encode(trimmedTarget, forKey: .target)
    }
    try c.encode(enabled, forKey: .enabled)
    try c.encode(scopes, forKey: .scopes)
  }

  /// 校验准入规则（目标 ID + 至少勾选一项权限范围）。
  public var validationError: String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).count > 80 {
      return "规则名称不能超过 80 个字符"
    }
    let trimmed = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if kind != "private" && trimmed.isEmpty {
      return "用户或群组匹配规则必须填写目标 ID"
    }
    if scopes.isEmpty {
      return "请至少勾选一项允许的操作权限"
    }
    return nil
  }

  private enum CodingKeys: String, CodingKey {
    case name, kind, target, enabled, scopes
  }
}

/// 单个连接的机器人交互策略（对应 `InteractionPolicy`）。
public struct ChannelInteractionPolicy: Decodable, Sendable, Equatable {
  public let connectionId: String
  public let identityNamespace: String
  public let enabled: Bool
  public let platformOptions: [String: JSONValue]
  public let admission: String
  public let admissionRules: [ChannelAdmissionRule]
  public let autoDownload: String
  public let autoDownloadRules: [ChannelInteractionMatch]
  public let revision: Int

  /// 初始化交互策略。
  public init(
    connectionId: String,
    identityNamespace: String = "",
    enabled: Bool = true,
    platformOptions: [String: JSONValue] = [:],
    admission: String = "manual",
    admissionRules: [ChannelAdmissionRule] = [],
    autoDownload: String = "off",
    autoDownloadRules: [ChannelInteractionMatch] = [],
    revision: Int = 1
  ) {
    self.connectionId = connectionId
    self.identityNamespace = identityNamespace
    self.enabled = enabled
    self.platformOptions = platformOptions
    self.admission = admission
    self.admissionRules = admissionRules
    self.autoDownload = autoDownload
    self.autoDownloadRules = autoDownloadRules
    self.revision = revision
  }

  /// 解码交互策略。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    connectionId = try c.decode(String.self, forKey: .connectionId)
    identityNamespace = try c.decode(String.self, forKey: .identityNamespace)
    guard !connectionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !identityNamespace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw NoticeFailure.invalid }
    enabled = try c.decode(Bool.self, forKey: .enabled)
    platformOptions =
      (try c.decodeIfPresent([String: JSONValue].self, forKey: .platformOptions)) ?? [:]
    admission = (try c.decodeIfPresent(String.self, forKey: .admission)) ?? "manual"
    admissionRules =
      (try c.decodeIfPresent([ChannelAdmissionRule].self, forKey: .admissionRules)) ?? []
    autoDownload = (try c.decodeIfPresent(String.self, forKey: .autoDownload)) ?? "off"
    autoDownloadRules =
      (try c.decodeIfPresent([ChannelInteractionMatch].self, forKey: .autoDownloadRules)) ?? []
    revision = try c.decode(Int.self, forKey: .revision)
    guard revision > 0 else { throw NoticeFailure.invalid }
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, admission, revision
    case connectionId = "connection_id"
    case identityNamespace = "identity_namespace"
    case platformOptions = "platform_options"
    case admissionRules = "admission_rules"
    case autoDownload = "auto_download"
    case autoDownloadRules = "auto_download_rules"
  }
}

/// 连接配置表单只读快照（对应 `GET /api/v1/notification/channels/{id}/connection`）。
public struct ChannelConnectionFormSnapshot: Decodable, Sendable, Equatable {
  public let revision: Int
  public let values: [String: JSONValue]
  public let editableFields: [String]

  /// 初始化表单快照。
  public init(revision: Int = 1, values: [String: JSONValue] = [:], editableFields: [String] = []) {
    self.revision = revision
    self.values = values
    self.editableFields = editableFields
  }

  /// 解码连接表单快照。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    revision = try c.decode(Int.self, forKey: .revision)
    guard revision > 0 else { throw NoticeFailure.invalid }
    values = try c.decode([String: JSONValue].self, forKey: .values)
    editableFields = try c.decode([String].self, forKey: .editableFields)
  }

  private enum CodingKeys: String, CodingKey {
    case revision, values
    case editableFields = "editable_fields"
  }
}

/// 连接删除前查询的引用统计（对应 `GET /api/v1/notification/channels/{id}/references`）。
public struct ChannelConnectionReferencesSnapshot: Decodable, Sendable, Equatable {
  public let memberCount: Int
  public let taskCount: Int

  /// 初始化引用统计。
  public init(memberCount: Int = 0, taskCount: Int = 0) {
    self.memberCount = memberCount
    self.taskCount = taskCount
  }

  private enum CodingKeys: String, CodingKey {
    case memberCount = "member_count"
    case taskCount = "task_count"
  }
}

/// 投递规则可选本地账号（对应 `GET /api/v1/notification/channels/notification-accounts`）。
public struct ChannelNotificationAccount: Decodable, Sendable, Identifiable, Equatable {
  public let identity: String
  public let name: String

  /// 唯一标识为不可变账号身份。
  public var id: String { identity }

  /// 初始化可选账号。
  public init(identity: String, name: String) {
    self.identity = identity
    self.name = name
  }
}

// MARK: - 渠道写入请求载荷

/// 创建共享渠道连接载荷（`POST /api/v1/notification/channels/connections`）。
public struct ChannelConnectionCreatePayload: Encodable, Sendable, Equatable {
  public let name: String
  public let provider: String
  public let providerConfig: [String: JSONValue]

  /// 初始化创建载荷。
  public init(name: String, provider: String, providerConfig: [String: JSONValue]) {
    self.name = name
    self.provider = provider
    self.providerConfig = providerConfig
  }

  private enum CodingKeys: String, CodingKey {
    case name, provider
    case providerConfig = "provider_config"
  }
}

/// 更新共享渠道连接载荷（`PUT /api/v1/notification/channels/{id}/connection`）。
public struct ChannelConnectionEditPayload: Encodable, Sendable, Equatable {
  public let name: String
  public let enabled: Bool
  public let providerConfig: [String: JSONValue]?
  public let inboundToken: String?
  public let expectedRevision: Int

  /// 初始化更新载荷；省略的 `providerConfig` 与 `inboundToken` 不会被编码以保留服务端现值。
  public init(
    name: String,
    enabled: Bool,
    providerConfig: [String: JSONValue]? = nil,
    inboundToken: String? = nil,
    expectedRevision: Int
  ) {
    self.name = name
    self.enabled = enabled
    self.providerConfig = providerConfig
    self.inboundToken = inboundToken
    self.expectedRevision = expectedRevision
  }

  /// 按需编码，仅发送有值的可选字段。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(name, forKey: .name)
    try c.encode(enabled, forKey: .enabled)
    if let providerConfig {
      try c.encode(providerConfig, forKey: .providerConfig)
    }
    if let inboundToken, !inboundToken.isEmpty {
      try c.encode(inboundToken, forKey: .inboundToken)
    }
    try c.encode(expectedRevision, forKey: .expectedRevision)
  }

  private enum CodingKeys: String, CodingKey {
    case name, enabled
    case providerConfig = "provider_config"
    case inboundToken = "inbound_token"
    case expectedRevision = "expected_revision"
  }
}

/// 轮换平台凭据载荷（`PUT /api/v1/notification/channels/{id}/credential`）。
public struct ChannelCredentialRotationPayload: Encodable, Sendable, Equatable {
  public let secret: String
  public let expectedRevision: Int

  /// 初始化凭据轮换载荷。
  public init(secret: String, expectedRevision: Int) {
    self.secret = secret
    self.expectedRevision = expectedRevision
  }

  private enum CodingKeys: String, CodingKey {
    case secret
    case expectedRevision = "expected_revision"
  }
}

/// 删除共享连接载荷（`DELETE /api/v1/notification/channels/{id}/connection`）。
public struct ChannelConnectionDeletePayload: Encodable, Sendable, Equatable {
  public let expectedRevision: Int
  public let notificationRevision: Int?
  public let interactionRevision: Int?

  /// 初始化删除载荷。
  public init(
    expectedRevision: Int,
    notificationRevision: Int?,
    interactionRevision: Int?
  ) {
    self.expectedRevision = expectedRevision
    self.notificationRevision = notificationRevision
    self.interactionRevision = interactionRevision
  }

  /// 后端 `ChannelConnectionDelete` 显式要求包含三个版本键（空值必须编码为 `null`）。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(expectedRevision, forKey: .expectedRevision)
    if let notificationRevision {
      try c.encode(notificationRevision, forKey: .notificationRevision)
    } else {
      try c.encodeNil(forKey: .notificationRevision)
    }
    if let interactionRevision {
      try c.encode(interactionRevision, forKey: .interactionRevision)
    } else {
      try c.encodeNil(forKey: .interactionRevision)
    }
  }

  private enum CodingKeys: String, CodingKey {
    case expectedRevision = "expected_revision"
    case notificationRevision = "notification_revision"
    case interactionRevision = "interaction_revision"
  }
}

/// 更新通知路由载荷（`PUT /api/v1/notification/channels/{id}/notification`）。
public struct ChannelNotificationRouteEditPayload: Encodable, Sendable, Equatable {
  public let enabled: Bool
  public let messageTypes: [String]?
  public let rules: [ChannelNotificationRule]?
  public let expectedRevision: Int

  /// 初始化通知路由更新载荷；支持规则的平台仅传 `rules`，兼容平台仅传 `message_types`。
  public init(
    enabled: Bool,
    messageTypes: [String]? = nil,
    rules: [ChannelNotificationRule]? = nil,
    expectedRevision: Int
  ) {
    self.enabled = enabled
    self.messageTypes = messageTypes
    self.rules = rules
    self.expectedRevision = expectedRevision
  }

  /// 省略未使用的互斥字段。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(enabled, forKey: .enabled)
    if let rules {
      try c.encode(rules, forKey: .rules)
    } else if let messageTypes {
      try c.encode(messageTypes, forKey: .messageTypes)
    }
    try c.encode(expectedRevision, forKey: .expectedRevision)
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, rules
    case messageTypes = "message_types"
    case expectedRevision = "expected_revision"
  }
}

/// 更新交互策略载荷（`PUT /api/v1/notification/channels/{id}/interaction`）。
public struct ChannelInteractionPolicyEditPayload: Encodable, Sendable, Equatable {
  public let enabled: Bool
  public let platformOptions: [String: JSONValue]?
  public let admission: String?
  public let admissionRules: [ChannelAdmissionRule]?
  public let autoDownload: String?
  public let autoDownloadRules: [ChannelInteractionMatch]?
  public let expectedRevision: Int

  /// 初始化交互策略更新载荷。
  public init(
    enabled: Bool,
    platformOptions: [String: JSONValue]? = nil,
    admission: String? = nil,
    admissionRules: [ChannelAdmissionRule]? = nil,
    autoDownload: String? = nil,
    autoDownloadRules: [ChannelInteractionMatch]? = nil,
    expectedRevision: Int
  ) {
    self.enabled = enabled
    self.platformOptions = platformOptions
    self.admission = admission
    self.admissionRules = admissionRules
    self.autoDownload = autoDownload
    self.autoDownloadRules = autoDownloadRules
    self.expectedRevision = expectedRevision
  }

  /// 仅编码显式提供的字段。
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(enabled, forKey: .enabled)
    if let platformOptions {
      try c.encode(platformOptions, forKey: .platformOptions)
    }
    if let admission {
      try c.encode(admission, forKey: .admission)
    }
    if let admissionRules {
      try c.encode(admissionRules, forKey: .admissionRules)
    }
    if let autoDownload {
      try c.encode(autoDownload, forKey: .autoDownload)
    }
    if let autoDownloadRules {
      try c.encode(autoDownloadRules, forKey: .autoDownloadRules)
    }
    try c.encode(expectedRevision, forKey: .expectedRevision)
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, admission
    case platformOptions = "platform_options"
    case admissionRules = "admission_rules"
    case autoDownload = "auto_download"
    case autoDownloadRules = "auto_download_rules"
    case expectedRevision = "expected_revision"
  }
}

/// 通知渠道排序提交载荷（`PUT /api/v1/notification/channels/order/notification`）。
public struct ChannelCardOrderPayload: Encodable, Sendable, Equatable {
  public let order: [String]
  public let expectedOrder: [String]

  /// 初始化排序载荷。
  public init(order: [String], expectedOrder: [String]) {
    self.order = order
    self.expectedOrder = expectedOrder
  }

  private enum CodingKeys: String, CodingKey {
    case order
    case expectedOrder = "expected_order"
  }
}

// MARK: - 全局通知设置与渠道授权载荷

/// 全局消息类型通知范围开关（`NotificationSwitchs`）。
public struct GlobalNotificationSwitchRecord: Codable, Sendable, Equatable, Identifiable {
  public let type: String
  public var action: String
  public var missingUser: String

  /// 唯一标识为消息类型。
  public var id: String { type }

  /// 初始化单类全局通知开关。
  public init(type: String, action: String = "admin", missingUser: String = "admin") {
    self.type = type
    self.action = action
    self.missingUser = missingUser
  }

  /// 判断当前范围是否包含个人用户通知（用于控制 `missing_user` 回退选项显隐/启用）。
  public var includesPersonalScope: Bool {
    action.split(separator: ",").map(String.init).contains("user")
  }

  /// 默认的 9 类消息通知范围配置（与 Web `AccountSettingNotification.vue` 完全一致）。
  public static let defaults: [GlobalNotificationSwitchRecord] = [
    .init(type: "资源下载", action: "all", missingUser: "admin"),
    .init(type: "整理入库", action: "all", missingUser: "admin"),
    .init(type: "订阅", action: "all", missingUser: "admin"),
    .init(type: "站点", action: "admin", missingUser: "admin"),
    .init(type: "媒体服务器", action: "admin", missingUser: "admin"),
    .init(type: "手动处理", action: "admin", missingUser: "admin"),
    .init(type: "插件", action: "admin", missingUser: "admin"),
    .init(type: "智能体", action: "admin", missingUser: "admin"),
    .init(type: "其它", action: "admin", missingUser: "admin"),
  ]

  /// 将服务端已保存配置与默认 9 类消息合并，保留服务端已存项并补齐缺失的新类型。
  public static func mergeWithDefaults(_ saved: [GlobalNotificationSwitchRecord]?)
    -> [GlobalNotificationSwitchRecord]
  {
    guard let saved, !saved.isEmpty else { return defaults }
    var merged = saved.map { item in
      GlobalNotificationSwitchRecord(
        type: item.type,
        action: item.action.isEmpty ? "admin" : item.action,
        missingUser: item.missingUser.isEmpty ? "admin" : item.missingUser
      )
    }
    for fallback in defaults where !merged.contains(where: { $0.type == fallback.type }) {
      merged.append(fallback)
    }
    return merged
  }

  /// 解码单条开关，缺失 `missing_user` 时默认回退 `"admin"`。
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    type = try c.decode(String.self, forKey: .type)
    let scope = c.contains(.action) ? try c.decodeIfPresent(String.self, forKey: .action) : "all"
    action = scope?.isEmpty == false ? (scope ?? "admin") : "admin"
    missingUser =
      c.contains(.missingUser) ? try c.decode(String.self, forKey: .missingUser) : "admin"
    guard !type.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      ["admin", "skip"].contains(missingUser)
    else { throw NoticeFailure.invalid }
  }

  /// 沿用后端缺少用户时的回退字段名。
  private enum CodingKeys: String, CodingKey {
    case type, action
    case missingUser = "missing_user"
  }
}

/// 单个授权成员硬删除载荷（`DELETE /api/v1/authorization/{id}`）。
public struct ChannelMemberDeletePayload: Encodable, Sendable, Equatable {
  public let expectedUpdatedAt: Double
  public let confirmApproved: Bool

  /// 初始化单成员删除载荷。
  public init(expectedUpdatedAt: Double, confirmApproved: Bool) {
    self.expectedUpdatedAt = expectedUpdatedAt
    self.confirmApproved = confirmApproved
  }

  private enum CodingKeys: String, CodingKey {
    case expectedUpdatedAt = "expected_updated_at"
    case confirmApproved = "confirm_approved"
  }
}

/// 批量授权目标成员版本项。
public struct ChannelMemberBatchTargetPayload: Encodable, Sendable, Equatable {
  public let id: String
  public let expectedUpdatedAt: Double

  /// 初始化批量目标成员项。
  public init(id: String, expectedUpdatedAt: Double) {
    self.id = id
    self.expectedUpdatedAt = expectedUpdatedAt
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case expectedUpdatedAt = "expected_updated_at"
  }
}

/// 批量渠道授权操作载荷（`POST /api/v1/authorization/batch`）。
public struct ChannelMemberBatchPayload: Encodable, Sendable, Equatable {
  public let action: String
  public let members: [ChannelMemberBatchTargetPayload]
  public let scopes: [String]
  public let confirmApproved: Bool

  /// 初始化批量操作载荷。
  public init(
    action: String,
    members: [ChannelMemberBatchTargetPayload],
    scopes: [String] = ["search", "subscribe", "download"],
    confirmApproved: Bool = false
  ) {
    self.action = action
    self.members = members
    self.scopes = scopes.isEmpty ? ["search", "subscribe", "download"] : scopes
    self.confirmApproved = confirmApproved
  }

  private enum CodingKeys: String, CodingKey {
    case action, members, scopes
    case confirmApproved = "confirm_approved"
  }
}

/// 渠道设置与授权纯逻辑辅助集合。
public enum ChannelSettingsHelper {
  /// 系统内置的 9 种消息通知类型。
  public static let allMessageTypes: [String] = [
    "资源下载", "整理入库", "订阅", "站点", "媒体服务器", "手动处理", "插件", "智能体", "其它",
  ]

  /// 机器人交互支持的 4 项业务权限范围。
  public static let allInteractionScopes: [String] = [
    "search", "subscribe", "download", "schedule",
  ]

  /// 内置 12 种默认渠道提供方列表（用于兜底与顺序展示）。
  public static let builtInProviders: [(id: String, name: String)] = [
    ("wechat", "企业微信"),
    ("wechatclawbot", "微信客服"),
    ("telegram", "Telegram"),
    ("feishu", "飞书"),
    ("slack", "Slack"),
    ("discord", "Discord"),
    ("synologychat", "Synology Chat"),
    ("dingtalk", "钉钉"),
    ("vocechat", "VoceChat"),
    ("qqbot", "QQ 机器人"),
    ("apppush", "AppPush"),
    ("webpush", "WebPush"),
  ]

  /// 合并服务端声明的 `providers` 与内置 12 种默认提供方，保留内置顺序并将插件渠道附在末尾。
  public static func mergedProviders(serverProviders: [String: String]) -> [(
    id: String, name: String
  )] {
    var result: [(id: String, name: String)] = []
    var seen: Set<String> = []
    for item in builtInProviders {
      let label = serverProviders[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
      result.append((item.id, (label?.isEmpty == false ? label! : item.name)))
      seen.insert(item.id)
    }
    for (key, value) in serverProviders.sorted(by: { $0.key < $1.key }) where !seen.contains(key) {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      result.append((key, trimmed.isEmpty ? key : trimmed))
    }
    return result
  }

  /// 返回提供方类型的显示名称。
  public static func displayProviderName(
    _ provider: String, serverProviders: [String: String] = [:]
  )
    -> String
  {
    if let label = serverProviders[provider]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !label.isEmpty
    {
      return label
    }
    if let match = builtInProviders.first(where: { $0.id.lowercased() == provider.lowercased() }) {
      return match.name
    }
    return provider.isEmpty ? "自定义渠道" : provider
  }

  /// 保留旧渠道或插件扩展的消息类型，已知项使用界面顺序。
  public static func selectedTypes(_ selected: Set<String>) -> [String] {
    allMessageTypes.filter { selected.contains($0) }
      + selected.subtracting(allMessageTypes).sorted()
  }

  /// 按 `orders["notification"]` 排序连接列表，任何不在顺序表中的连接按原序追加在后。
  public static func orderedConnections(from snapshot: ChannelSettingsSnapshot)
    -> [ChannelConnectionInfoRecord]
  {
    let order = snapshot.orders["notification"] ?? []
    guard !order.isEmpty else { return snapshot.connections }
    let byID = Dictionary(uniqueKeysWithValues: snapshot.connections.map { ($0.id, $0) })
    var ordered: [ChannelConnectionInfoRecord] = []
    var seen: Set<String> = []
    for id in order {
      if let conn = byID[id], !seen.contains(id) {
        ordered.append(conn)
        seen.insert(id)
      }
    }
    for conn in snapshot.connections where !seen.contains(conn.id) {
      ordered.append(conn)
      seen.insert(conn.id)
    }
    return ordered
  }

  /// 严格过滤可编辑的平台配置键，仅提交服务端 `editable_fields` 声明允许修改的键。
  public static func filterEditableProviderConfig(
    _ draft: [String: JSONValue],
    editableFields: [String]
  ) -> [String: JSONValue]? {
    guard !editableFields.isEmpty else { return nil }
    let allowed = Set(editableFields)
    var filtered: [String: JSONValue] = [:]
    for (key, value) in draft where allowed.contains(key) {
      filtered[key] = value
    }
    return filtered.isEmpty ? nil : filtered
  }

  /// 校验回调入站令牌：留空代表保留原值（返回 nil），非空时必须为 32 至 256 个字符。
  public static func validateInboundToken(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed.count < 32 || trimmed.count > 256 {
      return "回调验证令牌长度须在 32 至 256 个字符之间"
    }
    return nil
  }

  /// 根据通知目标类型返回允许勾选的通知范围集合。
  public static func allowedAudiences(for kind: String) -> [String] {
    switch kind {
    case "all":
      return ["all"]
    case "bound", "account", "review":
      return ["admin", "user", "all"]
    default:
      return ["admin", "all"]
    }
  }

  /// 将接收对象类型映射为中文标签，优先消费平台能力目录的翻译键。
  public static func targetKindLabel(
    _ kind: String,
    capabilities: ChannelPlatformCapabilitiesRecord? = nil
  ) -> String {
    if let i18nKey = capabilities?.targetLabels[kind] {
      return localizedCapabilityLabel(key: i18nKey, fallback: defaultTargetKindLabel(kind))
    }
    return defaultTargetKindLabel(kind)
  }

  /// 将交互匹配条件类型映射为中文标签，优先消费平台能力目录的翻译键。
  public static func ruleKindLabel(
    _ kind: String,
    capabilities: ChannelPlatformCapabilitiesRecord? = nil
  ) -> String {
    if let i18nKey = capabilities?.ruleLabels[kind] {
      return localizedCapabilityLabel(key: i18nKey, fallback: defaultRuleKindLabel(kind))
    }
    return defaultRuleKindLabel(kind)
  }

  /// 将后端 `channelSettings.*` 翻译键转换为中文可读文案。
  public static func localizedCapabilityLabel(key: String, fallback: String) -> String {
    switch key {
    case "channelSettings.ruleKind.channel": return "频道"
    case "channelSettings.ruleKind.group": return "群组"
    case "channelSettings.ruleKind.user": return "用户"
    case "channelSettings.ruleKind.private": return "私聊"
    case "channelSettings.deliveryRules.channel": return "指定频道"
    case "channelSettings.newCredential": return "新的机器人令牌"
    case "channelSettings.rotateCredential": return "核验并轮换令牌"
    case "channelSettings.newAppSecret": return "新的应用密钥"
    case "channelSettings.rotateAppSecret": return "核验并轮换密钥"
    default:
      if key.contains(".") {
        return fallback
      }
      return key.isEmpty ? fallback : key
    }
  }

  /// 通知范围中文标签。
  public static func audienceLabel(_ audience: String) -> String {
    switch audience {
    case "admin": return "管理员通知"
    case "user": return "操作用户通知"
    case "all": return "全体用户通知"
    default: return "沿用全局通知范围"
    }
  }

  /// 首次使用准入模式中文标签。
  public static func admissionModeLabel(_ mode: String) -> String {
    switch mode {
    case "manual": return "人工审批"
    case "manual_rules": return "审批 + 免审规则"
    case "rules": return "仅规则放行"
    case "open": return "开放接入"
    default: return mode
    }
  }

  /// 自动下载模式中文标签。
  public static func autoDownloadModeLabel(_ mode: String) -> String {
    switch mode {
    case "off": return "关闭"
    case "specified": return "指定规则"
    case "all": return "全部允许"
    default: return mode
    }
  }

  /// 构造用户在机器人私聊中发送的绑定指令文本（与 Web `ChannelBindingDialog.vue` 一致）。
  public static func bindingCommand(code: String) -> String {
    let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    return "绑定账号 \(trimmed)"
  }

  private static func defaultTargetKindLabel(_ kind: String) -> String {
    switch kind {
    case "bound": return "按消息绑定地址"
    case "account": return "指定接收账号"
    case "user": return "指定用户"
    case "conversation": return "指定群组或会话"
    case "webhook": return "此连接的 Webhook"
    case "all": return "平台全体成员"
    case "review": return "待确认接收对象"
    default: return kind
    }
  }

  private static func defaultRuleKindLabel(_ kind: String) -> String {
    switch kind {
    case "user": return "用户"
    case "group": return "群组"
    case "private": return "私聊"
    default: return kind
    }
  }
}
