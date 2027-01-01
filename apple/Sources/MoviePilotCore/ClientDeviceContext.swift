import Foundation

#if canImport(UIKit)
  import UIKit
#endif

/// 客户端设备上下文请求头构造器：跨全部已认证 API 与媒体播放请求共享同一稳定匿名设备身份。
public enum ClientDeviceContext {
  /// 与历史播放进度上报保持一致的持久化键，升级后沿用原设备 ID。
  public static let clientIDDefaultsKey = "nativeV2.playback.clientId"

  /// 读取或生成当前安装的稳定匿名客户端标识。
  public static func currentClientID(userDefaults: UserDefaults = .standard) -> String {
    if let existing = userDefaults.string(forKey: clientIDDefaultsKey)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !existing.isEmpty
    {
      return sanitizeHeaderValue(existing, fallback: UUID().uuidString.lowercased())
    }
    let generated = UUID().uuidString.lowercased()
    userDefaults.set(generated, forKey: clientIDDefaultsKey)
    return generated
  }

  /// 当前设备展示名称；仅保留可安全写入 HTTP 请求头的可见 ASCII 字符。
  @MainActor
  public static func currentDeviceName() -> String {
    #if os(tvOS)
      let fallback = "Apple TV"
      let rawName = UIDevice.current.name
      let rawModel = UIDevice.current.model
    #elseif canImport(UIKit)
      let fallback = "iPhone"
      let rawName = UIDevice.current.name
      let rawModel = UIDevice.current.model
    #else
      let fallback = "Apple"
      let rawName = ""
      let rawModel = ""
    #endif
    let sanitizedName = sanitizeHeaderValue(rawName, fallback: "")
    if !sanitizedName.isEmpty { return sanitizedName }
    return sanitizeHeaderValue(rawModel, fallback: fallback)
  }

  /// 当前 App 版本号，供后端向媒体服务器声明客户端版本。
  public static func currentAppVersion(bundle: Bundle = .main) -> String {
    let raw = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    return sanitizeHeaderValue(raw, fallback: "2.0.3")
  }

  /// 生成随全部已认证 API 请求附带的设备上下文头；iOS / iPadOS / tvOS 均使用后端认可的 `iOS` 平台标识。
  @MainActor
  public static func currentHeaders(
    userDefaults: UserDefaults = .standard,
    bundle: Bundle = .main
  ) -> [String: String] {
    headers(
      clientID: currentClientID(userDefaults: userDefaults),
      deviceName: currentDeviceName(),
      platform: "iOS",
      appVersion: currentAppVersion(bundle: bundle)
    )
  }

  /// 构造经 HTTP 头部安全清洗后的设备上下文头集合，供生产与单元测试共用。
  public static func headers(
    clientID: String,
    deviceName: String,
    platform: String = "iOS",
    appVersion: String
  ) -> [String: String] {
    let safeClientID = sanitizeHeaderValue(clientID, fallback: "moviepilot-ios")
    let safeDeviceName = sanitizeHeaderValue(deviceName, fallback: "iPhone")
    let safePlatform = sanitizeHeaderValue(platform, fallback: "iOS")
    let safeVersion = sanitizeHeaderValue(appVersion, fallback: "2.0.3")
    return [
      "X-MP-Client-Id": safeClientID,
      "X-MP-Device-Name": safeDeviceName,
      "X-MP-Platform": safePlatform,
      "X-MP-App-Version": safeVersion,
    ]
  }

  /// 清洗 HTTP 请求头值：去除控制字符与非 ASCII 字符、折叠空白，避免非 ASCII 设备名导致请求头异常。
  public static func sanitizeHeaderValue(_ raw: String, fallback: String) -> String {
    var result = ""
    var previousWasSpace = true
    for scalar in raw.unicodeScalars {
      if scalar.value >= 0x21 && scalar.value <= 0x7E {
        result.unicodeScalars.append(scalar)
        previousWasSpace = false
      } else if scalar.value == 0x20 || scalar == "\t" {
        if !previousWasSpace {
          result.append(" ")
          previousWasSpace = true
        }
      }
    }
    let trimmed = result.trimmingCharacters(in: .whitespaces)
    return trimmed.isEmpty ? fallback : trimmed
  }
}
