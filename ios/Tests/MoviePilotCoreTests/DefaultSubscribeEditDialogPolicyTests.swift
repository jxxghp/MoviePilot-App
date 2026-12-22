import Foundation
import Testing

@testable import MoviePilotCore

/// 验证默认订阅规则「订阅时弹出更多规则编辑框（`show_edit_dialog`）」的键映射与开关解析契约。
struct DefaultSubscribeEditDialogPolicyTests {
  /// 电影、电视剧、音乐及常见英文别名需映射到对应的公开系统设置键。
  @Test func mapsMediaTypeToPublicSettingKey() {
    #expect(DefaultSubscribeEditDialogPolicy.settingKey(for: "电影") == "DefaultMovieSubscribeConfig")
    #expect(
      DefaultSubscribeEditDialogPolicy.settingKey(for: "movie") == "DefaultMovieSubscribeConfig")
    #expect(DefaultSubscribeEditDialogPolicy.settingKey(for: "电视剧") == "DefaultTvSubscribeConfig")
    #expect(DefaultSubscribeEditDialogPolicy.settingKey(for: "TV") == "DefaultTvSubscribeConfig")
    #expect(DefaultSubscribeEditDialogPolicy.settingKey(for: "音乐") == "DefaultMusicSubscribeConfig")
    #expect(
      DefaultSubscribeEditDialogPolicy.settingKey(for: "album") == "DefaultMusicSubscribeConfig")
    #expect(DefaultSubscribeEditDialogPolicy.settingKey(for: "unknown") == nil)
  }

  /// 兼容标准 `{ success, data: { value } }` 与直出 `{ value }` 包装，支持布尔、`1`、`"1"`、`"true"`。
  @Test func parsesTruthyShowEditDialogFlags() {
    let cases = [
      #"{"success":true,"data":{"value":{"show_edit_dialog":true}}}"#,
      #"{"success":true,"data":{"value":{"show_edit_dialog":1}}}"#,
      #"{"success":true,"data":{"value":{"show_edit_dialog":"1"}}}"#,
      #"{"success":true,"data":{"value":{"show_edit_dialog":"true"}}}"#,
      #"{"value":{"show_edit_dialog":true}}"#,
      #"{"show_edit_dialog":true}"#,
    ]
    for raw in cases {
      #expect(DefaultSubscribeEditDialogPolicy.shouldShowEditDialog(from: Data(raw.utf8)) == true)
    }
  }

  /// 关闭、缺失、业务失败（`success: false`）、非 `1` 数值或畸形响应均不得误弹编辑框。
  @Test func rejectsDisabledFailedAndMalformedPayloads() {
    let cases = [
      #"{"success":true,"data":{"value":{"show_edit_dialog":false}}}"#,
      #"{"success":true,"data":{"value":{"show_edit_dialog":0}}}"#,
      #"{"success":true,"data":{"value":{"show_edit_dialog":2}}}"#,
      #"{"success":true,"data":{"value":{"show_edit_dialog":"0"}}}"#,
      #"{"success":true,"data":{"value":{"show_edit_dialog":"false"}}}"#,
      #"{"success":true,"data":{"value":{}}}"#,
      #"{"success":true,"data":{"value":null}}"#,
      #"{"success":false,"data":{"value":{"show_edit_dialog":true}}}"#,
      "{}",
      "invalid",
    ]
    for raw in cases {
      #expect(DefaultSubscribeEditDialogPolicy.shouldShowEditDialog(from: Data(raw.utf8)) == false)
    }
  }
}
