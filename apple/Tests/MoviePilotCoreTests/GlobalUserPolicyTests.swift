import Foundation
import MoviePilotCore
import Testing

/// 验证 `/api/v1/system/global/user` 全局用户策略解析与向后兼容默认行为。
@Suite("GlobalUserPolicyTests")
struct GlobalUserPolicyTests {
  /// APP 助手开关缺省兼容旧服务，显式关闭时覆盖管理员和已启用的 AI 服务。
  @Test("APP 助手开关控制设置与悬浮入口，独立于服务端 AI 总开关")
  func appAgentPolicyControlsAllAssistantEntries() {
    for value: Any in [false, 0, "false", "OFF", "no"] {
      let policy = GlobalUserPolicy.parse(from: [
        "data": ["AI_AGENT_ENABLE": true, "APP_AGENT_ENABLE": value]
      ])
      #expect(policy.isAgentEnabled)
      #expect(!policy.isAppAgentEnabled)
      #expect(!policy.canShowFloatingAssistant)
      #expect(!policy.canShowAssistantSettings(isAdministrator: true))
      #expect(!policy.canShowAssistantSettings(isAdministrator: false))
    }
    for data: [String: Any] in [
      [:], ["APP_AGENT_ENABLE": NSNull()],
      ["APP_AGENT_ENABLE": "unknown"], ["APP_AGENT_ENABLE": true],
    ] {
      let policy = GlobalUserPolicy.parse(from: data)
      #expect(policy.isAppAgentEnabled)
      #expect(policy.canShowAssistantSettings(isAdministrator: true))
      #expect(!policy.canShowAssistantSettings(isAdministrator: false))
    }
    let enabled = GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": true])
    #expect(enabled.canShowAssistantSettings(isAdministrator: false))
    let hidden = GlobalUserPolicy.parse(from: [
      "AI_AGENT_ENABLE": true, "AI_AGENT_HIDE_ENTRY": true,
    ])
    #expect(!hidden.canShowAssistantSettings(isAdministrator: false))
    #expect(hidden.canShowAssistantSettings(isAdministrator: true))
  }

  /// 模块名称与语言无关，过滤只影响资源功能，播放器和媒体资料依然可检查。
  @Test("关闭资源后隐藏站点及下载器检查，其他模块保持不变")
  func resourcePolicyFiltersHealthModules() {
    let enabled = GlobalUserPolicy.default
    let disabled = GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": false])
    for id in [
      "IndexerModule", "SubtitleModule", "QbittorrentModule", "TransmissionModule",
      "RtorrentModule", " indexermodule ",
    ] {
      #expect(enabled.allowsHealthModule(id: id))
      #expect(!disabled.allowsHealthModule(id: id))
    }
    for id in [
      "TheMovieDbModule", "EmbyModule", "JellyfinModule", "PlexModule", "MusicBrainzModule",
      "RedisModule", "CustomModule",
    ] {
      #expect(disabled.allowsHealthModule(id: id))
    }
  }

  /// 关闭资源时只收起相关设置，并验证开启后可正常恢复且不会误伤媒体服务模块。
  @Test("资源设置与内置模块遵循相同策略")
  func resourcePolicyFiltersSystemSettings() throws {
    for key in [
      "AUTO_UPDATE_RESOURCE", "DATA_CLEANUP_DOWNLOAD_HISTORY_DAYS",
      "DATA_CLEANUP_SITE_USERDATA_DAYS", "DATA_CLEANUP_DOWNLOAD_FAILURE_DAYS",
      "MUSIC_SITE_ACCESS_ENABLE",
    ] {
      let field = try #require(SystemForm.fields.first { $0.key == key })
      let draft = [key: "true", "DATA_CLEANUP_ENABLE": "true", "MUSIC_ENABLE": "true"]
      #expect(!field.visible(in: draft, search: false))
      #expect(field.visible(in: draft, search: true))
    }
    let data = Data(#"{"id":"IndexerModule","name":"Localized indexer","enabled":true}"#.utf8)
    let module = try JSONDecoder().decode(SystemModuleOption.self, from: data)
    let policy = try SystemPolicy(
      environment: [
        "VERSION": .string("synthetic"),
        "GLOBAL_IMAGE_CACHE": .bool(true), "MODULE_ENABLE": .object(["IndexerModule": .bool(true)]),
      ],
      catalog: [module])
    let field = try #require(policy.fields.first { $0.key == "module:IndexerModule" })
    #expect(!field.visible(in: policy.initial, search: false))
    #expect(field.visible(in: policy.initial, search: true))
  }

  /// 缺失与畸形资源开关不得误关旧版后端入口。
  @Test("缺失、空值或无法解析的 APP_RESOURCE_SEARCH_ENABLE 均默认开启")
  func resourceSearchDefaultsToTrueWhenMissingOrNullOrUnparseable() {
    #expect(GlobalUserPolicy.default.isResourceSearchEnabled == true)
    #expect(GlobalUserPolicy.parse(from: [:]).isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": NSNull()])
        .isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": ""])
        .isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": "   "])
        .isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": "unknown"])
        .isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": 2])
        .isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: Data("not-json".utf8))
        .isResourceSearchEnabled == true)
  }

  /// 兼容后端布尔及零一数值。
  @Test("布尔与数字形式的 APP_RESOURCE_SEARCH_ENABLE 正确解析")
  func resourceSearchParsesBooleansAndNumbers() {
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": true])
        .isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": false])
        .isResourceSearchEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": 1])
        .isResourceSearchEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": 0])
        .isResourceSearchEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": NSNumber(value: 0)])
        .isResourceSearchEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": NSNumber(value: 1)])
        .isResourceSearchEnabled == true)
  }

  /// 文本开关不受大小写和首尾空白影响。
  @Test("字符串形式的 APP_RESOURCE_SEARCH_ENABLE 不区分大小写且支持常见开关词")
  func resourceSearchParsesStringValuesCaseInsensitively() {
    for falsy in ["false", "FALSE", " False ", "0", "no", "NO", "off", "OFF", " off "] {
      #expect(
        GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": falsy])
          .isResourceSearchEnabled == false)
    }
    for truthy in ["true", "TRUE", " True ", "1", "yes", "YES", "on", "ON"] {
      #expect(
        GlobalUserPolicy.parse(from: ["APP_RESOURCE_SEARCH_ENABLE": truthy])
          .isResourceSearchEnabled == true)
    }
  }

  /// 两类历史响应均保留彼此独立的助手与资源策略。
  @Test("兼容 data 封装与扁平字典，并与 AI_AGENT_ENABLE 策略字段保持一致")
  func supportsEnvelopeAndFlatDictionaryWithAgentParity() throws {
    let envelope: [String: Any] = [
      "success": true,
      "data": [
        "AI_AGENT_ENABLE": true,
        "AI_AGENT_HIDE_ENTRY": false,
        "AI_AGENT_PET": "  AgentPets:cat  ",
        "APP_RESOURCE_SEARCH_ENABLE": false,
      ],
    ]
    let parsedEnvelope = GlobalUserPolicy.parse(from: envelope)
    #expect(parsedEnvelope.isAgentEnabled == true)
    #expect(parsedEnvelope.isAgentEntryHidden == false)
    #expect(parsedEnvelope.defaultPetID == "AgentPets:cat")
    #expect(parsedEnvelope.isResourceSearchEnabled == false)
    #expect(parsedEnvelope.canShowFloatingAssistant == true)

    let flat: [String: Any] = [
      "AI_AGENT_ENABLE": "true",
      "AI_AGENT_HIDE_ENTRY": 1,
      "AI_AGENT_PET": "AgentPets:dog",
      "APP_RESOURCE_SEARCH_ENABLE": "true",
    ]
    let parsedFlat = GlobalUserPolicy.parse(from: flat)
    #expect(parsedFlat.isAgentEnabled == true)
    #expect(parsedFlat.isAgentEntryHidden == true)
    #expect(parsedFlat.defaultPetID == "AgentPets:dog")
    #expect(parsedFlat.isResourceSearchEnabled == true)
    #expect(parsedFlat.canShowFloatingAssistant == false)

    let rawData = try JSONSerialization.data(withJSONObject: envelope)
    #expect(GlobalUserPolicy.parse(from: rawData) == parsedEnvelope)

    let defaultParsed = GlobalUserPolicy.parse(from: ["data": [:]])
    #expect(defaultParsed.isAgentEnabled == false)
    #expect(defaultParsed.isAgentEntryHidden == false)
    #expect(defaultParsed.defaultPetID == "")
    #expect(defaultParsed.isResourceSearchEnabled == true)
    #expect(defaultParsed.canShowFloatingAssistant == false)
  }
  /// 音乐开关默认开启，明确关闭时涵盖中英文类型与纯音乐来源。
  @Test("音乐默认开启，兼容旧后端并按显式值关闭")
  func musicPolicyDefaultsAndFilters() {
    for payload: [String: Any] in [
      [:], ["MUSIC_ENABLE": NSNull()], ["MUSIC_ENABLE": "unknown"], ["MUSIC_ENABLE": true],
    ] {
      let policy = GlobalUserPolicy.parse(from: payload)
      #expect(policy.isMusicEnabled)
      #expect(policy.allowsMediaType("音乐"))
      #expect(policy.allowsMediaSource("musicbrainz"))
    }
    for value: Any in [false, 0, "false", "OFF", "no"] {
      let policy = GlobalUserPolicy.parse(from: ["data": ["MUSIC_ENABLE": value]])
      #expect(!policy.isMusicEnabled)
      for type in ["音乐", "Music", "audio"] { #expect(!policy.allowsMediaType(type)) }
      for source in ["musicbrainz", "doubanmusic", "theaudiodb"] {
        #expect(!policy.allowsMediaSource(source))
      }
      #expect(policy.allowsMediaType("电影"))
      #expect(policy.allowsMediaType(nil))
      #expect(policy.allowsMediaSource("douban"))
    }
  }

  /// 单次 `/system/global/user` 解析同时提取 `TMDB_LOCALE`，避免发现页重复请求该接口。
  @Test("单次 global/user 策略响应可同时提取并规范化 TMDB_LOCALE")
  func parsesTMDBLocaleFromSingleGlobalUserResponse() throws {
    let envelope = Data(#"{"success":true,"data":{"TMDB_LOCALE":" zh-TW "}}"#.utf8)
    let parsedEnvelope = GlobalUserPolicy.parse(from: envelope)
    #expect(parsedEnvelope.tmdbLocale == "zh-TW")

    let flat = GlobalUserPolicy.parse(from: ["TMDB_LOCALE": "en"])
    #expect(flat.tmdbLocale == "en")

    let blank = GlobalUserPolicy.parse(from: ["TMDB_LOCALE": "   "])
    #expect(blank.tmdbLocale == nil)
    #expect(GlobalUserPolicy.default.tmdbLocale == nil)
  }

}
