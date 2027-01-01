import Foundation

/// 用户管理完整更新载荷：仅覆盖表单编辑项，保留 OTP、资料和未知细粒度权限。
public enum UserManagementPayload {
  /// 仅为新用户填充可用的默认项，编辑时保留缺省、隐藏和扩展权限。
  public static func permissionChanges(
    original: [String: JSONValue]?, categories: [String: Bool], features: [String: Bool],
    music: Bool, search: Bool
  ) -> JSONValue? {
    var previous: [String: JSONValue] = [:]
    if case .object(let stored) = original?["permissions"] { previous = stored }
    var previousFeatures: [String: JSONValue] = [:]
    if case .object(let stored) = previous["features"] { previousFeatures = stored }
    var changed: [String: JSONValue] = [:]
    for (key, _) in UserFormOptions.categories where key != "search" || search {
      let value = JSONValue.bool(
        categories[key] ?? (!["manage", "agent", "library"].contains(key)))
      if original == nil
        || value != (previous[key] ?? .bool(!["manage", "agent", "library"].contains(key)))
      {
        changed[key] = value
      }
    }
    var items: [String: JSONValue] = [:]
    for (key, _) in UserFormOptions.features {
      if (!music && key == "subscribe.music") || (!search && key.hasPrefix("search.")) { continue }
      let value = JSONValue.bool(features[key] ?? true)
      if original == nil
        || (features[key] != nil && value != (previousFeatures[key] ?? .bool(true)))
      {
        items[key] = value
      }
    }
    if !items.isEmpty { changed["features"] = .object(items) }
    return changed.isEmpty ? nil : .object(changed)
  }

  /// 合并编辑字段；不回传只读用户元数据，也不以空密码覆盖既有密码。
  public static func merging(
    original: [String: JSONValue], edits: [String: JSONValue]
  ) -> [String: JSONValue] {
    let preservedKeys = [
      "id", "name", "email", "avatar", "is_active", "is_superuser", "is_otp", "settings",
      "permissions",
    ]
    var result = original.filter { preservedKeys.contains($0.key) }
    for (key, value) in edits {
      if key == "settings", case .object(let changed) = value {
        var settings: [String: JSONValue] = [:]
        if case .object(let existing) = original[key] { settings = existing }
        settings.merge(changed) { _, new in new }
        result[key] = .object(settings)
      } else if key == "permissions", case .object(let changed) = value {
        var permissions: [String: JSONValue] = [:]
        if case .object(let existing) = original[key] { permissions = existing }
        var merged = changed
        if case .object(let newFeatures) = changed["features"] {
          var features: [String: JSONValue] = [:]
          if case .object(let oldFeatures) = permissions["features"] { features = oldFeatures }
          features.merge(newFeatures) { _, new in new }
          merged["features"] = .object(features)
        }
        permissions.merge(merged) { _, new in new }
        result[key] = .object(permissions)
      } else {
        result[key] = value
      }
    }
    return result
  }
}
