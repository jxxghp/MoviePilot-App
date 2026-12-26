import CryptoKit
import Foundation
import MoviePilotCore

/// 读取打包阶段的原生通行密钥声明；正式包默认开启，临时测试包可显式关闭。
public enum NativePasskeyBuildPolicy {
  /// 按安装包的布尔开关调起系统认证器；缺失或无效的构建清单不视为有效能力声明。
  public static func isEnabled(info: [String: Any]?) -> Bool {
    info?["MoviePilotNativePasskeysEnabled"] as? Bool == true
  }
}

/// 固定 RP 的一次性公开选项；调起系统认证器前验证实例绑定，防止恶意入口中继其它实例的挑战。
public struct NativePasskeyRequest: Sendable {
  public let challenge: Data
  public let relyingPartyIdentifier: String
  public let allowedCredentialIDs: [Data]
  public let excludedCredentialIDs: [Data]
  public let transactionToken: String
  public let timeout: TimeInterval
  public let registrationUserID: Data?
  public let registrationUserName: String?
  public let registrationDisplayName: String?

  /// 严格解析固定 RP 与 MPN1 挑战；注册和登录不能互换选项或任意扩大凭据范围。
  public init(startData: Data, address: ServerAddress, registration: Bool = false) throws {
    guard startData.count <= 262_144,
      let root = try JSONSerialization.jsonObject(with: startData) as? [String: Any],
      root["success"] as? Bool == true,
      let data = root["data"] as? [String: Any],
      let token = data["transaction_token"] as? String, (32...256).contains(token.utf8.count),
      Self.decodeBase64URL(token) != nil,
      let options = data["options"] as? [String: Any],
      let challengeText = options["challenge"] as? String,
      let challenge = Self.decodeBase64URL(challengeText), challenge.count == 69
    else { throw PasskeyFailure.invalid }
    let instance = address.url.absoluteString.trimmingCharacters(
      in: CharacterSet(charactersIn: "/"))
    let expectedPrefix = Data("MPN1\0".utf8) + Data(SHA256.hash(data: Data(instance.utf8)))
    guard challenge.prefix(37) == expectedPrefix else { throw PasskeyFailure.invalid }
    let rp = options["rp"] as? [String: Any]
    let rpID = registration ? rp?["id"] as? String : options["rpId"] as? String
    guard rpID == "movie-pilot.org" else { throw PasskeyFailure.invalid }
    allowedCredentialIDs = try Self.credentials(
      options["allowCredentials"], required: !registration)
    excludedCredentialIDs = try Self.credentials(options["excludeCredentials"], required: false)
    if registration {
      guard let user = options["user"] as? [String: Any],
        let id = user["id"] as? String, let userID = Self.decodeBase64URL(id), userID.count == 32,
        let name = user["name"] as? String, !name.isEmpty, name.utf8.count <= 512,
        let displayName = user["displayName"] as? String, displayName.utf8.count <= 512
      else { throw PasskeyFailure.invalid }
      registrationUserID = userID
      registrationUserName = name
      registrationDisplayName = displayName
    } else {
      registrationUserID = nil
      registrationUserName = nil
      registrationDisplayName = nil
    }
    self.challenge = challenge
    relyingPartyIdentifier = "movie-pilot.org"
    transactionToken = token
    let timeoutMillis = options["timeout"] as? Double ?? 120_000
    guard timeoutMillis.isFinite, timeoutMillis > 0 else { throw PasskeyFailure.invalid }
    timeout = min(timeoutMillis / 1_000, 120)
  }

  /// 组装固定 finish 端点的 JSON，不记录或持久化一次性凭据。
  public func finishBody(credential: Data) throws -> Data {
    guard credential.count <= 65_536,
      let object = try JSONSerialization.jsonObject(with: credential) as? [String: Any],
      object["type"] as? String == "public-key"
    else { throw PasskeyFailure.invalid }
    return try JSONSerialization.data(withJSONObject: [
      "credential": object, "transaction_token": transactionToken,
    ])
  }

  /// 拒绝畸形或空的登录允许列表，避免系统选择其它实例的凭据。
  private static func credentials(_ value: Any?, required: Bool) throws -> [Data] {
    guard let value else {
      if required { throw PasskeyFailure.invalid }
      return []
    }
    guard let entries = value as? [[String: Any]], entries.count <= 1024,
      !required || !entries.isEmpty
    else { throw PasskeyFailure.invalid }
    return try entries.map { entry in
      guard entry["type"] as? String == "public-key", let id = entry["id"] as? String,
        let decoded = decodeBase64URL(id), !decoded.isEmpty
      else { throw PasskeyFailure.invalid }
      return decoded
    }
  }

  /// 严格解码无填充 Base64URL 字段，拒绝非规范编码。
  private static func decodeBase64URL(_ value: String) -> Data? {
    guard !value.isEmpty, value.utf8.count <= 4096,
      value.utf8.allSatisfy({
        ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122)
          || $0 == 45 || $0 == 95
      })
    else { return nil }
    var raw = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    raw += String(repeating: "=", count: (4 - raw.count % 4) % 4)
    guard let decoded = Data(base64Encoded: raw) else { return nil }
    let canonical = decoded.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").trimmingCharacters(
        in: CharacterSet(charactersIn: "="))
    return canonical == value ? decoded : nil
  }
}
