import Foundation
import MoviePilotCore
import Testing

/// 验证 `/api/v1/system/global/user` 全局用户策略解析与向后兼容默认行为。
@Suite("GlobalUserPolicyTests")
struct GlobalUserPolicyTests {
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

}
