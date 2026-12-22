import Foundation

/// 默认订阅规则中的「订阅时弹出更多规则编辑框」契约辅助：对齐 Web `useMediaSubscribe.ts`。
public enum DefaultSubscribeEditDialogPolicy {
  /// 将媒体类型映射到公开系统默认订阅配置键；无法识别时返回 `nil`。
  public static func settingKey(for mediaType: String) -> String? {
    let normalized = mediaType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch normalized {
    case "电影", "movie", "movies":
      return "DefaultMovieSubscribeConfig"
    case "电视剧", "tv", "series", "show":
      return "DefaultTvSubscribeConfig"
    case "音乐", "music", "album", "recording":
      return "DefaultMusicSubscribeConfig"
    default:
      return nil
    }
  }

  /// 解析 `GET /api/v1/system/setting/public/Default*SubscribeConfig` 响应中的 `show_edit_dialog` 开关。
  /// 兼容 `{ success: true, data: { value: { show_edit_dialog: ... } } }` 与直接 `{ value: ... }` 包装，
  /// 并接受布尔 `true`、数字 `1` 及字符串 `"1"`/`"true"`。
  public static func shouldShowEditDialog(from responseData: Data) -> Bool {
    guard let envelope = try? JSONDecoder().decode(SettingEnvelope.self, from: responseData) else {
      return false
    }
    if let success = envelope.success, !success {
      return false
    }
    if let nested = envelope.data?.value?.showEditDialog {
      return nested.isEnabled
    }
    if let directValue = envelope.value?.showEditDialog {
      return directValue.isEnabled
    }
    if let directFlag = envelope.showEditDialog {
      return directFlag.isEnabled
    }
    return false
  }

  /// 兼容布尔、整数与字符串三种 JSON 形式的开关值解码器。
  private struct FlexibleFlag: Decodable {
    let isEnabled: Bool

    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let boolValue = try? container.decode(Bool.self) {
        isEnabled = boolValue
      } else if let intValue = try? container.decode(Int.self) {
        isEnabled = intValue == 1
      } else if let stringValue = try? container.decode(String.self) {
        let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        isEnabled = trimmed == "1" || trimmed == "true"
      } else {
        isEnabled = false
      }
    }
  }

  private struct ConfigBody: Decodable {
    let showEditDialog: FlexibleFlag?

    enum CodingKeys: String, CodingKey {
      case showEditDialog = "show_edit_dialog"
    }
  }

  private struct DataBody: Decodable {
    let value: ConfigBody?
  }

  private struct SettingEnvelope: Decodable {
    let success: Bool?
    let data: DataBody?
    let value: ConfigBody?
    let showEditDialog: FlexibleFlag?

    enum CodingKeys: String, CodingKey {
      case success
      case data
      case value
      case showEditDialog = "show_edit_dialog"
    }
  }
}
