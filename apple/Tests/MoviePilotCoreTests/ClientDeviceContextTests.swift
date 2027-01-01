import Foundation
import MoviePilotCore
import Testing

/// 验证客户端设备上下文头的稳定标识持久化与 HTTP 头部安全清洗规则。
struct ClientDeviceContextTests {
  @Test func buildsStandardHeadersAndSanitizesNonASCIIDeviceNames() {
    let normal = ClientDeviceContext.headers(
      clientID: "cid-123",
      deviceName: "iPhone 16 Pro",
      platform: "iOS",
      appVersion: "2.2.3"
    )
    #expect(normal["X-MP-Client-Id"] == "cid-123")
    #expect(normal["X-MP-Device-Name"] == "iPhone 16 Pro")
    #expect(normal["X-MP-Platform"] == "iOS")
    #expect(normal["X-MP-App-Version"] == "2.2.3")

    let mixed = ClientDeviceContext.headers(
      clientID: "cid\r\n-456",
      deviceName: "张三的 iPhone\nPro",
      platform: "iOS",
      appVersion: "2.2.3"
    )
    #expect(mixed["X-MP-Client-Id"] == "cid-456")
    #expect(mixed["X-MP-Device-Name"] == "iPhonePro")

    let pureChinese = ClientDeviceContext.headers(
      clientID: "cid-789",
      deviceName: "客厅的电视",
      platform: "iOS",
      appVersion: "2.2.3"
    )
    #expect(pureChinese["X-MP-Device-Name"] == "iPhone")
  }

  @Test func persistsAndReusesStableClientIDInUserDefaults() {
    let suite = "ClientDeviceContextTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let first = ClientDeviceContext.currentClientID(userDefaults: defaults)
    let second = ClientDeviceContext.currentClientID(userDefaults: defaults)
    #expect(!first.isEmpty)
    #expect(first == second)
    #expect(defaults.string(forKey: ClientDeviceContext.clientIDDefaultsKey) == first)
  }
}
