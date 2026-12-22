import Foundation
import Testing

@testable import MoviePilotCore

/// 存储管理与新版通知渠道设置核心契约单元测试。
struct StorageAndChannelSettingsTests {
  /// 末尾文件、普通子串、整名通配符及清空都使用相同的完整目录。
  @Test func directoryNameFilterIncludesEntriesBeyondFirstPage() {
    let tail = "Z[剧]1.MKV"
    let names = (1...205).map { "part-\($0).txt" } + [tail]
    #expect(names.filter(DirectoryNameFilter("[剧]").matches) == [tail])
    #expect(names.filter(DirectoryNameFilter("z**[剧]?.mkv").matches) == [tail])
    #expect(names.filter(DirectoryNameFilter("[剧]?.mkv").matches).isEmpty)
    #expect(names.filter(DirectoryNameFilter("").matches) == names)
  }

  /// 验证存储记录完整保留 `config`，且元数据提交载荷严格不携带 `config` 字段。
  @Test func storageMetadataPayloadExcludesConfig() throws {
    let rawJSON = """
      [
        {"id": "local", "type": "local", "name": "本地存储", "config": {}},
        {"id": "storage-abc", "type": "smb", "name": "客厅 NAS", "config": {"host": "10.0.0.2", "plugin_ext": true}},
        {"type": "rclone", "name": "旧版 RClone", "config": {}}
      ]
      """
    let records = try JSONDecoder().decode([StorageInstanceRecord].self, from: Data(rawJSON.utf8))
    #expect(records.count == 3)
    #expect(records[0].isConfigured)
    #expect(records[1].isConfigured)
    #expect(records[1].reference == "storage-abc")
    #expect(records[1].config["plugin_ext"] == .bool(true))
    #expect(!records[2].isConfigured)
    #expect(records[2].reference == "rclone")

    let payloadData = try JSONEncoder().encode(records.map(\.metadataPayload))
    let decodedObjects = try #require(
      JSONSerialization.jsonObject(with: payloadData) as? [[String: Any]]
    )
    #expect(decodedObjects.count == 3)
    for item in decodedObjects {
      #expect(Set(item.keys) == Set(["id", "type", "name"]))
      #expect(item["config"] == nil)
    }
  }

  /// 验证唯一命名、自定义类型递增、稳定 ID 生成以及已存在本地存储时的目录过滤。
  @Test func storageNamingAndCatalogFiltering() {
    #expect(
      StorageManagementHelper.uniqueName(base: "阿里云盘", existingNames: ["本地存储"]) == "阿里云盘"
    )
    #expect(
      StorageManagementHelper.uniqueName(
        base: "阿里云盘", existingNames: ["阿里云盘", "阿里云盘 2"]
      ) == "阿里云盘 3"
    )
    #expect(
      StorageManagementHelper.nextCustomType(existingTypes: ["local", "custom1", "custom2"])
        == "custom3"
    )
    #expect(StorageManagementHelper.makeInstanceID(for: "local") == "local")
    #expect(
      StorageManagementHelper.makeInstanceID(for: "smb", uuidProvider: { "ABCD-1234" })
        == "storage-abcd-1234"
    )

    let existing = [StorageInstanceRecord(id: "local", type: "local", name: "本地存储")]
    let filtered = StorageManagementHelper.availableCatalogItems(
      catalog: StorageCatalogItem.builtInFallback,
      existing: existing
    )
    #expect(!filtered.contains(where: { $0.type == "local" }))
    #expect(filtered.contains(where: { $0.type == "alist" }))
    #expect(filtered.contains(where: { $0.type == "alistgo" }))
  }

  /// 验证 OpenList/AList 与 RClone 配置合入保留未知扩展键并清理互斥凭据。
  @Test func alistAndRcloneConfigMerging() {
    let base: [String: JSONValue] = [
      "username": .string("old"),
      "password": .string("secret"),
      "token": .string("old-token"),
      "custom_flag": .bool(true),
    ]
    let tokenMerged = StorageManagementHelper.buildAlistConfig(
      base: base,
      url: "https://alist.example.com",
      loginMode: .token,
      username: "ignored",
      password: "ignored",
      token: "new-token"
    )
    #expect(tokenMerged["token"] == .string("new-token"))
    #expect(tokenMerged["username"] == nil)
    #expect(tokenMerged["password"] == nil)
    #expect(tokenMerged["custom_flag"] == .bool(true))

    let guestMerged = StorageManagementHelper.buildAlistConfig(
      base: base,
      url: "https://alist.example.com",
      loginMode: .guest,
      username: "u",
      password: "p",
      token: "t"
    )
    #expect(guestMerged["username"] == nil)
    #expect(guestMerged["password"] == nil)
    #expect(guestMerged["token"] == nil)
    #expect(guestMerged["custom_flag"] == .bool(true))

    let rcloneMerged = StorageManagementHelper.buildRcloneConfig(
      base: ["extra": .string("keep")],
      reference: "storage-123",
      filepath: "",
      content: "[remote]\ntype = drive"
    )
    #expect(rcloneMerged["filepath"] == .string("/moviepilot/.config/rclone/storage-123.conf"))
    #expect(rcloneMerged["extra"] == .string("keep"))
  }

  /// 验证 SMB 多共享校验（空列表、非法字符、大小写重复）及单/多共享模式切换。
  @Test func smbSharesValidationAndMerging() {
    #expect(StorageManagementHelper.parseAndValidateSMBShares("   \n  ").error != nil)
    #expect(StorageManagementHelper.parseAndValidateSMBShares("video\n..").error != nil)
    #expect(StorageManagementHelper.parseAndValidateSMBShares("a/b").error != nil)
    #expect(StorageManagementHelper.parseAndValidateSMBShares("Media\nmedia").error != nil)
    let valid = StorageManagementHelper.parseAndValidateSMBShares("video\ndownloads\n")
    #expect(valid.error == nil)
    #expect(valid.shares == ["video", "downloads"])

    let multi = StorageManagementHelper.buildSMBConfig(
      base: ["share": .string("old"), "keep": .number(1)],
      host: "192.168.1.2",
      port: "445",
      multiShare: true,
      share: "old",
      sharesText: "video\ndownloads",
      username: "user",
      password: "pwd",
      domain: "WORKGROUP"
    )
    #expect(multi["share"] == nil)
    #expect(multi["shares"] == .array([.string("video"), .string("downloads")]))
    #expect(multi["port"] == .number(445))
    #expect(multi["keep"] == .number(1))

    let single = StorageManagementHelper.buildSMBConfig(
      base: multi,
      host: "192.168.1.2",
      port: "",
      multiShare: false,
      share: "media",
      sharesText: "",
      username: "user",
      password: "pwd",
      domain: ""
    )
    #expect(single["shares"] == nil)
    #expect(single["share"] == .string("media"))
    #expect(single["port"] == nil)
    #expect(single["domain"] == nil)
  }

  /// 验证新版通知渠道快照解码、排序逻辑、可编辑字段白名单过滤与入站令牌校验。
  @Test func channelSettingsOrderingAndFieldFiltering() throws {
    let rawJSON = """
      {
        "connections": [
          {"id": "c1", "name": "Telegram", "provider": "telegram", "mode": "standard", "identity_namespace": "tg:1", "enabled": true, "revision": 2, "credential_status": "ready", "inbound_token_configured": false, "can_rotate_credential": true},
          {"id": "c2", "name": "企微", "provider": "wechat", "mode": "app", "identity_namespace": "wx:2", "enabled": true, "revision": 3, "credential_status": "verification_required", "inbound_token_configured": true, "can_rotate_credential": true}
        ],
        "notifications": [
          {"connection_id": "c1", "identity_namespace": "tg:1", "enabled": true, "message_types": ["订阅"], "revision": 1}
        ],
        "interactions": [],
        "notification_target_kinds": {"c1": ["bound", "user", "conversation"]},
        "admission_modes": {},
        "rule_kinds": {},
        "orders": {"notification": ["c2", "c1"]},
        "providers": {"telegram": "Telegram"},
        "capabilities": {},
        "can_edit_provider_config": true,
        "can_delete_connections": true
      }
      """
    let snapshot = try JSONDecoder().decode(ChannelSettingsSnapshot.self, from: Data(rawJSON.utf8))
    #expect(snapshot.orderedConnections.map(\.id) == ["c2", "c1"])
    #expect(snapshot.orderedConnections[0].requiresVerification)

    for (original, replacement) in [
      (#""id": "c2""#, #""id": "c1""#),
      (#""connection_id": "c1""#, #""connection_id": "c2""#),
      (#""revision": 2"#, #""revision": 0"#),
      (#""revision": 1"#, #""rules": [false], "revision": 1"#),
      (#""revision": 1"#, #""not_revision": 1"#),
    ] {
      let changed = rawJSON.replacingOccurrences(of: original, with: replacement)
      #expect(throws: (any Error).self) {
        try JSONDecoder().decode(ChannelSettingsSnapshot.self, from: Data(changed.utf8))
      }
    }
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(
        ChannelConnectionFormSnapshot.self, from: Data(#"{"values":{},"editable_fields":[]}"#.utf8))
    }

    #expect(ChannelSettingsHelper.selectedTypes(["扩展事件", "订阅"]) == ["订阅", "扩展事件"])
    for invalid in [
      #"{"kind":"bound","message_types":[1]}"#,
      #"{"kind":"bound","message_types":[],"send_time":{}}"#,
    ] {
      #expect(throws: (any Error).self) {
        try JSONDecoder().decode(ChannelNotificationRule.self, from: Data(invalid.utf8))
      }
    }
    let filtered = ChannelSettingsHelper.filterEditableProviderConfig(
      ["API_URL": .string("https://api.example.com"), "TELEGRAM_TOKEN": .string("locked")],
      editableFields: ["API_URL"]
    )
    #expect(filtered == ["API_URL": .string("https://api.example.com")])

    #expect(ChannelSettingsHelper.validateInboundToken("") == nil)
    #expect(ChannelSettingsHelper.validateInboundToken("short-token") != nil)
    #expect(ChannelSettingsHelper.validateInboundToken(String(repeating: "a", count: 32)) == nil)
  }

  /// 验证通知规则的受众/目标/话题约束及删除连接载荷显式 `null` 编码。
  @Test func channelRuleValidationAndDeletePayloadEncoding() throws {
    let caps = ChannelPlatformCapabilitiesRecord(threadId: false)
    let badAll = ChannelNotificationRule(
      name: "全体",
      messageTypes: ["订阅"],
      enabled: true,
      audiences: ["admin"],
      kind: "all"
    )
    #expect(badAll.validationError(allowedKinds: ["all"], capabilities: caps) != nil)
    #expect(badAll.normalizedForSubmit().matchedAudiences == ["all"])

    let badUserAudience = ChannelNotificationRule(
      name: "群组",
      messageTypes: ["订阅"],
      enabled: true,
      audiences: ["user"],
      kind: "conversation",
      target: "-1001"
    )
    #expect(
      badUserAudience.validationError(allowedKinds: ["conversation"], capabilities: caps) != nil)

    let validBound = ChannelNotificationRule(
      name: "个人",
      sendTime: ChannelNotificationSendTime(start: "08:00", end: "23:00"),
      messageTypes: ["整理入库"],
      enabled: true,
      audiences: ["user"],
      kind: "bound"
    )
    #expect(validBound.validationError(allowedKinds: ["bound"], capabilities: caps) == nil)

    let deletePayload = ChannelConnectionDeletePayload(
      expectedRevision: 4,
      notificationRevision: 2,
      interactionRevision: nil
    )
    let encoded = try JSONEncoder().encode(deletePayload)
    let jsonObj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(jsonObj["expected_revision"] as? Int == 4)
    #expect(jsonObj["notification_revision"] as? Int == 2)
    #expect(jsonObj["interaction_revision"] is NSNull)
  }

  /// 验证全局通知默认 9 项合并与渠道绑定指令格式化。
  @Test func globalNotificationSwitchesAndBindingCommand() throws {
    let merged = GlobalNotificationSwitchRecord.mergeWithDefaults([
      GlobalNotificationSwitchRecord(type: "资源下载", action: "user", missingUser: "skip")
    ])
    #expect(merged.count == 9)
    #expect(merged[0].type == "资源下载")
    #expect(merged[0].missingUser == "skip")
    #expect(merged[0].includesPersonalScope)
    #expect(ChannelSettingsHelper.bindingCommand(code: "ABC123") == "绑定账号 ABC123")

    let batchPayload = ChannelMemberBatchPayload(
      action: "delete",
      members: [.init(id: "m1", expectedUpdatedAt: 1_700_000_000.5)],
      confirmApproved: true
    )
    let encoded = try JSONEncoder().encode(batchPayload)
    let obj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(obj["action"] as? String == "delete")
    #expect(obj["confirm_approved"] as? Bool == true)
  }
}
