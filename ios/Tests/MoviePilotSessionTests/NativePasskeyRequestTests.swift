import CryptoKit
import Foundation
import MoviePilotCore
import Testing

@testable import MoviePilotSession

/// 原生挑战解析的实例隔离与失败关闭边界，不依赖真实账号或系统密码管理器。
struct NativePasskeyRequestTests {
  private let instance = "https://instance.example/moviepilot"

  /// 正式包的有效开启声明可用；临时关闭和损坏的构建声明不能被实例配置覆盖。
  @Test func buildPolicyReadsValidCapabilityDeclaration() {
    #expect(!NativePasskeyBuildPolicy.isEnabled(info: nil))
    #expect(!NativePasskeyBuildPolicy.isEnabled(info: [:]))
    #expect(!NativePasskeyBuildPolicy.isEnabled(info: ["MoviePilotNativePasskeysEnabled": false]))
    #expect(!NativePasskeyBuildPolicy.isEnabled(info: ["MoviePilotNativePasskeysEnabled": "true"]))
    #expect(NativePasskeyBuildPolicy.isEnabled(info: ["MoviePilotNativePasskeysEnabled": true]))
  }

  /// 仅构造当前测试所需的服务器公开选项，随机值不写入日志。
  private func fixture(
    instance: String? = nil, registration: Bool = false,
    mutate: (inout [String: Any]) -> Void = { _ in }
  ) throws -> Data {
    let address = instance ?? self.instance
    let challenge =
      Data("MPN1\0".utf8) + Data(SHA256.hash(data: Data(address.utf8)))
      + Data(repeating: 7, count: 32)
    var options: [String: Any] = [
      "challenge": encode(challenge), "rpId": "movie-pilot.org", "timeout": 60_000,
      "allowCredentials": [["type": "public-key", "id": encode(Data("local-credential".utf8))]],
      "rp": ["id": "movie-pilot.org", "name": "MoviePilot"],
      "user": [
        "id": encode(Data(repeating: 1, count: 32)), "name": "member", "displayName": "member",
      ],
    ]
    if registration { options.removeValue(forKey: "allowCredentials") }
    mutate(&options)
    return try JSONSerialization.data(withJSONObject: [
      "success": true,
      "data": ["options": options, "transaction_token": encode(Data(repeating: 9, count: 32))],
    ])
  }

  /// 与 WebAuthn 规范相同的无填充编码，仅用于合成测试数据。
  private func encode(_ value: Data) -> String {
    value.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    )
    .trimmingCharacters(in: CharacterSet(charactersIn: "="))
  }

  /// 正常挑战保留当前实例凭据列表，系统接口不会收到事务 token。
  @Test func acceptsOnlyCurrentInstanceChallenge() throws {
    let parsed = try NativePasskeyRequest(startData: fixture(), address: ServerAddress(instance))
    #expect(parsed.challenge.count == 69)
    #expect(parsed.allowedCredentialIDs == [Data("local-credential".utf8)])
    #expect(parsed.registrationUserID == nil)
    #expect(parsed.timeout == 60)
  }

  /// 相同 RP 下另一个实例或反代路径的合法挑战仍必须在调起系统前拒绝。
  @Test(arguments: [
    "https://evil.example", "https://instance.example/other", "http://instance.example/moviepilot",
  ])
  func rejectsRelayedInstance(_ other: String) throws {
    let data = try fixture(instance: other)
    #expect(throws: PasskeyFailure.self) {
      try NativePasskeyRequest(startData: data, address: ServerAddress(instance))
    }
  }

  /// 登录允许列表缺失或为空时不能变成 discoverable 的全 RP 查询。
  @Test(arguments: [false, true]) func rejectsMissingOrEmptyAllowedList(_ missing: Bool) throws {
    let data = try fixture { options in
      if missing {
        options.removeValue(forKey: "allowCredentials")
      } else {
        options["allowCredentials"] = [] as [String]
      }
    }
    #expect(throws: PasskeyFailure.self) {
      try NativePasskeyRequest(startData: data, address: ServerAddress(instance))
    }
  }

  /// 网页旧 challenge 和其它 RP 不能通过原生解析器静默降级。
  @Test(arguments: ["rpId", "challenge"])
  func rejectsLegacyOrOtherRP(_ field: String) throws {
    let data = try fixture {
      $0[field] = field == "rpId" ? "other.example" : encode(Data(repeating: 1, count: 32))
    }
    #expect(throws: PasskeyFailure.self) {
      try NativePasskeyRequest(startData: data, address: ServerAddress(instance))
    }
  }

  /// 注册选项不能被当作登录；随机用户标识只交给注册系统接口。
  @Test func separatesRegistrationFromLogin() throws {
    let data = try fixture(registration: true)
    let parsed = try NativePasskeyRequest(
      startData: data, address: ServerAddress(instance), registration: true)
    #expect(parsed.registrationUserID?.count == 32)
    #expect(throws: PasskeyFailure.self) {
      try NativePasskeyRequest(startData: data, address: ServerAddress(instance))
    }
  }

  /// 完成请求只接受系统公钥凭据，不接受密码授权或任意标量 JSON。
  @Test func refusesNonPublicKeyFinish() throws {
    let parsed = try NativePasskeyRequest(startData: fixture(), address: ServerAddress(instance))
    #expect(throws: PasskeyFailure.self) { try parsed.finishBody(credential: Data("{}".utf8)) }
    let finish = try parsed.finishBody(
      credential: Data("{\"type\":\"public-key\",\"id\":\"local\"}".utf8))
    let body = try #require(JSONSerialization.jsonObject(with: finish) as? [String: Any])
    #expect(body["transaction_token"] as? String == parsed.transactionToken)
  }
}
