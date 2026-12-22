import Foundation
import MoviePilotCore
import Testing

/// 验证 `/api/v1/system/global/user` 全局用户策略解析与默认行为。
@Suite("GlobalUserPolicyTests")
struct GlobalUserPolicyTests {
  /// 缺省或无效策略沿用助手关闭状态。
  @Test("缺失、空值或无法解析的智能助手开关均默认关闭")
  func agentFieldsDefaultToFalseWhenMissingOrNullOrUnparseable() {
    #expect(GlobalUserPolicy.default.isAgentEnabled == false)
    #expect(GlobalUserPolicy.default.isAgentEntryHidden == false)
    #expect(GlobalUserPolicy.default.defaultPetID == "")
    #expect(GlobalUserPolicy.default.canShowFloatingAssistant == false)
    #expect(GlobalUserPolicy.parse(from: [:]).isAgentEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": NSNull()]).isAgentEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": ""]).isAgentEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": "   "]).isAgentEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": "unknown"]).isAgentEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": 2]).isAgentEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: Data("not-json".utf8)) == .default)
  }

  /// 兼容现有服务下发的布尔、数字和字符串策略值。
  @Test("布尔、数字与字符串形式的智能助手策略字段正确解析")
  func agentFieldsParseBooleansNumbersAndStrings() {
    #expect(GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": true]).isAgentEnabled == true)
    #expect(GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": false]).isAgentEnabled == false)
    #expect(GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": 1]).isAgentEnabled == true)
    #expect(GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": 0]).isAgentEnabled == false)
    #expect(
      GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": NSNumber(value: 1)]).isAgentEnabled == true)
    #expect(
      GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": NSNumber(value: 0)]).isAgentEnabled == false)
    for truthy in ["true", "TRUE", " True ", "1", "yes", "YES", "on", "ON"] {
      #expect(
        GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": truthy]).isAgentEnabled == true)
    }
    for falsy in ["false", "FALSE", " False ", "0", "no", "NO", "off", "OFF", " off "] {
      #expect(
        GlobalUserPolicy.parse(from: ["AI_AGENT_HIDE_ENTRY": falsy]).isAgentEntryHidden == false)
    }
  }

  /// 封装响应与扁平响应保持同样的助手策略。
  @Test("兼容 data 封装与扁平字典，正确计算悬浮助手可见状态")
  func supportsEnvelopeAndFlatDictionary() throws {
    let envelope: [String: Any] = [
      "success": true,
      "data": [
        "AI_AGENT_ENABLE": true,
        "AI_AGENT_HIDE_ENTRY": false,
        "AI_AGENT_PET": "  AgentPets:cat  ",
      ],
    ]
    let parsedEnvelope = GlobalUserPolicy.parse(from: envelope)
    #expect(parsedEnvelope.isAgentEnabled == true)
    #expect(parsedEnvelope.isAgentEntryHidden == false)
    #expect(parsedEnvelope.defaultPetID == "AgentPets:cat")
    #expect(parsedEnvelope.canShowFloatingAssistant == true)

    let flat: [String: Any] = [
      "AI_AGENT_ENABLE": "true",
      "AI_AGENT_HIDE_ENTRY": 1,
      "AI_AGENT_PET": "AgentPets:dog",
    ]
    let parsedFlat = GlobalUserPolicy.parse(from: flat)
    #expect(parsedFlat.isAgentEnabled == true)
    #expect(parsedFlat.isAgentEntryHidden == true)
    #expect(parsedFlat.defaultPetID == "AgentPets:dog")
    #expect(parsedFlat.canShowFloatingAssistant == false)

    let rawData = try JSONSerialization.data(withJSONObject: envelope)
    #expect(GlobalUserPolicy.parse(from: rawData) == parsedEnvelope)

    let defaultParsed = GlobalUserPolicy.parse(from: ["data": [:]])
    #expect(defaultParsed.isAppAgentEnabled == true)
    #expect(defaultParsed.isAgentEnabled == false)
    #expect(defaultParsed.isAgentEntryHidden == false)
    #expect(defaultParsed.defaultPetID == "")
    #expect(defaultParsed.canShowFloatingAssistant == false)
  }

  /// `APP_AGENT_ENABLE` 默认开启以兼容旧后端，显式关闭时隐藏所有助手入口与设置项。
  @Test("APP_AGENT_ENABLE 默认开启，显式关闭时禁用悬浮助手")
  func appAgentEnableDefaultsAndOverrides() {
    for payload: [String: Any] in [
      [:], ["APP_AGENT_ENABLE": NSNull()], ["APP_AGENT_ENABLE": "unknown"],
      ["APP_AGENT_ENABLE": true], ["APP_AGENT_ENABLE": 1], ["APP_AGENT_ENABLE": "on"],
    ] {
      var merged = payload
      merged["AI_AGENT_ENABLE"] = true
      let policy = GlobalUserPolicy.parse(from: merged)
      #expect(policy.isAppAgentEnabled == true)
      #expect(policy.canShowFloatingAssistant == true)
    }

    for falsy: Any in [false, 0, "false", "0", "no", "off", "FALSE"] {
      let policy = GlobalUserPolicy.parse(from: [
        "APP_AGENT_ENABLE": falsy,
        "AI_AGENT_ENABLE": true,
        "AI_AGENT_HIDE_ENTRY": false,
      ])
      #expect(policy.isAppAgentEnabled == false)
      #expect(policy.canShowFloatingAssistant == false)
    }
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
