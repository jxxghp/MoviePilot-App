import Foundation
import Testing

@testable import MoviePilotCore

/// 用户管理回归：编辑邮箱和分类权限不得清除安全字段或细粒度限制。
struct UserManagementPayloadTests {
  /// 使用真实后端用户结构，校验完整更新所需的未编辑字段和未知权限被保留。
  @Test func preservesUneditedSecurityAndProfile() throws {
    let original = try JSONDecoder().decode(
      [String: JSONValue].self,
      from: Data(
        """
        {"id":7,"name":"member","email":"old@example.test","is_otp":true,"avatar":"synthetic-avatar",
         "settings":{"theme":"dark"},"permissions":{"discovery":true,"features":{"plugin.demo.main":false}},
         "created_at":"read-only","hashed_password":"never-return-this"}
        """.utf8))
    let result = UserManagementPayload.merging(
      original: original,
      edits: [
        "email": .string("new@example.test"), "permissions": .object(["discovery": .bool(false)]),
      ])
    #expect(result["email"] == .string("new@example.test"))
    for key in ["id", "name", "is_otp", "avatar", "settings"] {
      #expect(result[key] == original[key])
    }
    #expect(
      result["permissions"]
        == .object([
          "discovery": .bool(false), "features": .object(["plugin.demo.main": .bool(false)]),
        ]))
    #expect(result["hashed_password"] == nil)
    #expect(result["created_at"] == nil)
    #expect(result["password"] == nil)
  }

  /// 显式清空和新密码仍能提交，新增账号不需要虚构原始快照。
  @Test func acceptsExplicitChangesAndCreation() {
    let edits: [String: JSONValue] = [
      "name": .string("new-member"), "email": .null, "password": .string("synthetic"),
    ]
    #expect(UserManagementPayload.merging(original: [:], edits: edits) == edits)
  }
  /// 邮箱编辑时不物化默认权限，显式变更功能时保留其它未知功能。
  @Test func mergesNestedFeaturesAndExplicitProfileEdits() throws {
    let original = try JSONDecoder().decode(
      [String: JSONValue].self,
      from: Data(
        """
        {"id":20,"name":"member","is_otp":true,
         "settings":{"nickname":"Old","telegram_userid":123,"theme":"dark"},
         "permissions":{"discovery":true,"features":{"plugin.demo.main":false,"subscribe.music":false}}}
        """.utf8))
    let result = UserManagementPayload.merging(
      original: original,
      edits: [
        "settings": .object(["nickname": .string("New"), "telegram_userid": .null]),
        "permissions": .object([
          "features": .object(["subscribe.tv": .bool(false)])
        ]),
      ])
    guard case .object(let settings) = result["settings"],
      case .object(let permissions) = result["permissions"],
      case .object(let features) = permissions["features"]
    else {
      Issue.record("用户资料、分类权限或功能权限丢失")
      return
    }
    #expect(settings["nickname"] == .string("New"))
    #expect(settings["telegram_userid"] == .null)
    #expect(settings["theme"] == .string("dark"))
    #expect(features["plugin.demo.main"] == .bool(false))
    #expect(features["subscribe.music"] == .bool(false))
    #expect(features["subscribe.tv"] == .bool(false))
    #expect(result["is_otp"] == original["is_otp"])
  }

  /// 默认启用子项不能覆盖新用户主动关闭的功能，改回默认不应物化旧账号的缺省值。
  @Test func permissionDefaultsAndHiddenOptions() throws {
    let changes = UserManagementPayload.permissionChanges(
      original: nil, categories: ["manage": true], features: ["subscribe.tv": false],
      music: false, search: false)
    guard case .object(let roles) = changes, case .object(let features) = roles["features"] else {
      Issue.record("新建用户未包含权限")
      return
    }
    #expect(features["subscribe.tv"] == .bool(false))
    #expect(features["manage.site"] == .bool(true))
    #expect(roles["manage"] == .bool(true))
    #expect(roles["search"] == nil)
    #expect(features["subscribe.music"] == nil)
    #expect(features["search.resource"] == nil)
    let old: [String: JSONValue] = [
      "permissions": .object([
        "search": .bool(false), "features": .object(["subscribe.music": .bool(false)]),
      ])
    ]
    let unchanged = UserManagementPayload.permissionChanges(
      original: old, categories: ["search": true],
      features: ["subscribe.music": true, "manage.site": true],
      music: false, search: false)
    #expect(unchanged == nil)
    let changed = UserManagementPayload.permissionChanges(
      original: old, categories: ["manage": true, "search": false],
      features: ["manage.site": false],
      music: true, search: true)
    #expect(
      changed
        == .object(["manage": .bool(true), "features": .object(["manage.site": .bool(false)])]))
  }
}
