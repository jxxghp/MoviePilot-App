import Foundation

/// 后端 `GET /api/v1/system/global/user` 返回的用户级全局功能策略。
///
/// `isResourceSearchEnabled` 遵循向后兼容默认开启策略：
/// 仅当服务端显式返回 `false` / `0` / `"false"` / `"0"` / `"no"` / `"off"` 时关闭，
/// 旧版后端缺省字段、空值或无法解析值均默认保持 `true`。
public struct GlobalUserPolicy: Equatable, Sendable {
  /// 默认策略：智能助手关闭，资源搜索与音乐默认开启，兼容未下发开关的旧版后端。
  public static let `default` = GlobalUserPolicy()

  /// 仅明确声明 Lite 的实例关闭裁剪功能，兼容旧版服务。
  public let isLite: Bool
  /// 服务端是否启用了智能助手（`AI_AGENT_ENABLE`）。
  public let isAgentEnabled: Bool
  /// APP 智能助手入口及设置项总开关；旧版后端缺省时保持开启。
  public let isAppAgentEnabled: Bool
  /// 服务端是否隐藏了全局悬浮助手入口（`AI_AGENT_HIDE_ENTRY`）。
  public let isAgentEntryHidden: Bool
  /// 管理员配置的默认助手形象标识（`AI_AGENT_PET`）。
  public let defaultPetID: String
  /// 服务端是否开启 APP 资源搜索与站点入口（`APP_RESOURCE_SEARCH_ENABLE`）。
  public let isResourceSearchEnabled: Bool
  /// 服务端音乐全局开关，旧后端缺省时保持开启。
  public let isMusicEnabled: Bool
  /// 服务端配置的 TMDB 媒体语言（`TMDB_LOCALE`），供发现主视觉与详情 Logo 语言匹配复用。
  public let tmdbLocale: String?

  /// 创建全局用户功能策略快照。
  public init(
    isLite: Bool = false,
    isAgentEnabled: Bool = false,
    isAgentEntryHidden: Bool = false,
    defaultPetID: String = "",
    isResourceSearchEnabled: Bool = true,
    isMusicEnabled: Bool = true,
    isAppAgentEnabled: Bool = true,
    tmdbLocale: String? = nil
  ) {
    self.isLite = isLite
    self.isAgentEnabled = !isLite && isAgentEnabled
    self.isAppAgentEnabled = !isLite && isAppAgentEnabled
    self.isAgentEntryHidden = isAgentEntryHidden
    self.defaultPetID = defaultPetID
    self.isResourceSearchEnabled = isResourceSearchEnabled
    self.isMusicEnabled = isMusicEnabled
    let cleanLocale = tmdbLocale?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.tmdbLocale = (cleanLocale?.isEmpty == false) ? cleanLocale : nil
  }

  /// 仅当后端启用了智能助手且未隐藏全局悬浮入口时，才允许展示悬浮智能助手与形象开关。
  public var canShowFloatingAssistant: Bool {
    isAppAgentEnabled && isAgentEnabled && !isAgentEntryHidden
  }

  /// APP 关闭助手时管理员也不能进入设置；开启时保留管理员配置服务端助手的能力。
  public func canShowAssistantSettings(isAdministrator: Bool) -> Bool {
    isAppAgentEnabled && (isAdministrator || canShowFloatingAssistant)
  }

  /// 资源功能关闭时排除站点及下载器检查，使用稳定模块 ID 避免依赖界面语言。
  public func allowsHealthModule(id: String) -> Bool {
    isResourceSearchEnabled
      || ![
        "indexermodule", "subtitlemodule", "indexer", "subtitle",
        "qbittorrentmodule", "transmissionmodule", "rtorrentmodule",
      ].contains(
        id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
  }

  /// 历史消息分类也服从当前资源策略，避免关闭功能后继续显示其筛选入口与通知。
  public func allowsMessageCategory(_ type: String) -> Bool {
    isResourceSearchEnabled || !["站点", "资源", "下载"].contains(where: type.contains)
  }

  /// 关闭音乐时屏蔽音乐与音频类型，影视及未指定类型继续沿用原有行为。
  public func allowsMediaType(_ type: String?) -> Bool {
    isMusicEnabled
      || !["音乐", "音频", "music", "audio", "musicalbum"].contains(
        (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
  }

  /// 关闭音乐时隐藏内置纯音乐数据源，保留兼有影视能力的数据源。
  public func allowsMediaSource(_ source: String) -> Bool {
    isMusicEnabled
      || !["musicbrainz", "theaudiodb", "doubanmusic", "douban_music", "listenbrainz"].contains(
        source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
  }

  /// 从 `/api/v1/system/global/user` 的原始响应字节解析全局用户策略；非对象或无效 JSON 返回默认策略。
  public static func parse(from data: Data) -> GlobalUserPolicy {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return .default
    }
    return parse(from: json)
  }

  /// 从 `/api/v1/system/global/user` 的字典响应解析全局用户策略，同时兼容 `{"data": {...}}` 外层封装与扁平字典。
  public static func parse(from json: [String: Any]) -> GlobalUserPolicy {
    let data = (json["data"] as? [String: Any]) ?? json
    let isAgentEnabled = parseBool(data["AI_AGENT_ENABLE"], defaultValue: false)
    let isAgentEntryHidden = parseBool(data["AI_AGENT_HIDE_ENTRY"], defaultValue: false)
    let defaultPetID =
      ((data["AI_AGENT_PET"] as? String) ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let isResourceSearchEnabled = parseBool(
      data["APP_RESOURCE_SEARCH_ENABLE"],
      defaultValue: true
    )
    let tmdbLocale = (data["TMDB_LOCALE"] as? String)?.trimmingCharacters(
      in: .whitespacesAndNewlines)
    return GlobalUserPolicy(
      isLite: (data["APP_EDITION"] as? String) == "lite",
      isAgentEnabled: isAgentEnabled,
      isAgentEntryHidden: isAgentEntryHidden,
      defaultPetID: defaultPetID,
      isResourceSearchEnabled: isResourceSearchEnabled,
      isMusicEnabled: parseBool(data["MUSIC_ENABLE"], defaultValue: true),
      isAppAgentEnabled: parseBool(data["APP_AGENT_ENABLE"], defaultValue: true),
      tmdbLocale: (tmdbLocale?.isEmpty == false) ? tmdbLocale : nil
    )
  }

  /// 解析布尔策略字段；缺省、`NSNull`、空字符串或无法识别的值均回退到 `defaultValue`。
  private static func parseBool(_ raw: Any?, defaultValue: Bool) -> Bool {
    guard let raw, !(raw is NSNull) else {
      return defaultValue
    }
    if let number = raw as? NSNumber {
      if CFGetTypeID(number) == CFBooleanGetTypeID() {
        return number.boolValue
      }
      let intVal = number.intValue
      if number.doubleValue == Double(intVal) {
        if intVal == 0 { return false }
        if intVal == 1 { return true }
      }
      return defaultValue
    }
    if let boolVal = raw as? Bool {
      return boolVal
    }
    if let intVal = raw as? Int {
      if intVal == 0 { return false }
      if intVal == 1 { return true }
      return defaultValue
    }
    if let strVal = raw as? String {
      switch strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      case "true", "1", "yes", "on":
        return true
      case "false", "0", "no", "off":
        return false
      default:
        return defaultValue
      }
    }
    return defaultValue
  }
}
