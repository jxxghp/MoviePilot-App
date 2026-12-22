import Foundation
import Testing

/// 确认 SwiftPM 能从真实测试资源包加载共享夹具；业务序列由生产适配器另行验收。
@Suite("共享合同夹具资源")
struct ContractFixtureResourceTests {
  /// Bundle.module 必须保留稳定目录和独立预期，不能只把 JSON 放在源码旁。
  @Test func loadsSyncedContractFixtures() throws {
    for name in ["agent-conversation", "bridge-envelope", "device", "settings-outcomes"] {
      let url = try #require(
        Bundle.module.url(
          forResource: name, withExtension: "json", subdirectory: "Fixtures/Contracts"))
      let value = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
      #expect(value["contractVersion"] as? Int == 1)
      #expect(!(value["cases"] as? [[String: Any]] ?? []).isEmpty)
      if name == "agent-conversation" || name == "settings-outcomes" {
        #expect(!(value["sequences"] as? [[String: Any]] ?? []).isEmpty)
      }
    }
  }
}
