import Foundation
import Testing

@testable import MoviePilotCore

/// 验证高级设置的动态字段、跨版本读写与草稿保护。
struct SystemPolicyTests {
  private let env: [String: JSONValue] = [
    "VERSION": .string("3"), "DB_TYPE": .string("postgresql"), "DB_WAL_ENABLE": .bool(false),
    "WALLPAPER": .string("custom"), "LOG_BACKUP_COUNT": .number(3), "DEBUG": .bool(false),
    "MOVIEPILOT_AUTO_UPDATE": .string("dev"), "GLOBAL_IMAGE_CACHE": .bool(true),
    "MODULE_ENABLE": .object(["legacy": .bool(false)]), "GITHUB_TOKEN": .null,
    "SECURITY_IMAGE_DOMAINS": .array([]), "AUTO_UPDATE_RESOURCE": .bool(false),
    "LLM_TEMPERATURE": .null, "AI_AGENT_ENABLE": .bool(true), "API_TOKEN": .null,
  ]

  /// 受限字段与已生效项不写回，模块写入保留未知条目，空数组和十进制值严格编码。
  @Test func retryMergesModulesAndSkipsHiddenChanges() throws {
    let item = SystemModuleOption(id: "a", name: "模块", enabled: true)
    let policy = try SystemPolicy(environment: env, catalog: [item])
    #expect(policy.initial["MOVIEPILOT_AUTO_UPDATE"] == "true")
    #expect(policy.initial["WALLPAPER"] == "custom")
    #expect(policy.initial["GITHUB_TOKEN"] == nil)
    var draft = policy.initial
    for key in ["AUTO_UPDATE_RESOURCE", "DB_WAL_ENABLE", "DEBUG"] { draft[key] = "true" }
    draft["module:a"] = "false"
    draft["LLM_TEMPERATURE"] = "0.5"
    draft["SECURITY_IMAGE_DOMAINS"] = "one.test, two.test"
    var latest = env
    latest["DEBUG"] = .bool(true)
    latest["MODULE_ENABLE"] = .object(["new": .bool(true), "legacy": .bool(false)])
    let updated = try SystemPolicy(environment: latest, catalog: [item])
    let delta = try policy.patch(draft, latest: updated, search: false)
    #expect(
      delta == [
        "LLM_TEMPERATURE": .number(0.5),
        "SECURITY_IMAGE_DOMAINS": .array([.string("one.test"), .string("two.test")]),
        "MODULE_ENABLE": .object(["legacy": .bool(false), "new": .bool(true), "a": .bool(false)]),
      ])
    #expect(throws: SystemPolicy.Failure.invalid) {
      try SystemPolicy(environment: env, catalog: [item, item])
    }
  }

  /// 缺项不回填，拒绝越界数值、错误开关、无效枚举和并发覆盖。
  @Test func rejectInvalidChangesAndConflicts() throws {
    let policy = try SystemPolicy(environment: env)
    for (key, value) in [
      "LOG_BACKUP_COUNT": "0", "LLM_TEMPERATURE": "3", "WALLPAPER": "missing",
      "API_TOKEN": "", "SECURITY_IMAGE_DOMAINS": "a,,b", "MISSING": "unread",
    ] {
      var draft = policy.initial
      draft[key] = key == "API_TOKEN" ? "short" : value
      #expect(throws: SystemPolicy.Failure.invalid) {
        try policy.patch(draft, latest: policy, search: true)
      }
    }
    var latest = env
    latest["LOG_BACKUP_COUNT"] = .number(5)
    var draft = policy.initial
    draft["LOG_BACKUP_COUNT"] = "7"
    let updated = try SystemPolicy(environment: latest)
    #expect(throws: SystemPolicy.Failure.conflict) {
      try policy.patch(draft, latest: updated, search: true)
    }
    latest["DEBUG"] = .string("invalid")
    #expect(throws: SystemPolicy.Failure.invalid) { try SystemPolicy(environment: latest) }
    #expect(throws: SystemPolicy.Failure.invalid) {
      try SystemPolicy(environment: ["VERSION": .string("3")])
    }
  }
}
