import Foundation
import Testing

@testable import MoviePilotCore

/// 插件来源身份解析、候选过滤、安全 URL 校验与二次确认回归测试。
struct PluginSourceBindingTests {
  private func makeCandidate(
    type: String = "official",
    key: String? = "github:jxxghp/MoviePilot-Plugins",
    repo: String? = "https://github.com/jxxghp/MoviePilot-Plugins",
    generation: String = "v3",
    version: String? = "1.2.3"
  ) -> PluginSourceCandidate {
    PluginSourceCandidate(
      sourceType: type,
      sourceKey: key,
      repoURL: repo,
      packageGeneration: generation,
      pluginVersion: version
    )
  }

  @Test func parsesEnvelopeAndBareOptionsResponsesAndRejectsMismatchOrBadRevision() throws {
    let envelope = """
      {
        "success": true,
        "data": {
          "plugin_id": "DemoPlugin",
          "inventory_complete": true,
          "selection_status": "selected",
          "selection_reason": "",
          "identity": {
            "trusted_source_type": "official",
            "trusted_source_key": "github:jxxghp/MoviePilot-Plugins",
            "payload_source_type": "local",
            "payload_source_key": null,
            "revision": 3
          },
          "candidates": [
            {
              "source_type": "official",
              "source_key": "github:jxxghp/MoviePilot-Plugins",
              "repo_url": "https://github.com/jxxghp/MoviePilot-Plugins",
              "package_generation": "v3",
              "plugin_version": "2.0.0"
            },
            {
              "source_type": "third_party",
              "source_key": "github:someone/plugins",
              "repo_url": "https://github.com/someone/plugins",
              "package_generation": "v3",
              "plugin_version": "2.1.0"
            },
            {
              "source_type": "local",
              "source_key": null,
              "repo_url": "local://demo?path=%2Fdata%2Fplugins%2Fdemo&version=v3",
              "package_generation": "v3",
              "plugin_version": "2.2.0"
            }
          ]
        }
      }
      """
    let decoded = try JSONDecoder().decode(
      PluginSourceOptionsResponse.self, from: Data(envelope.utf8))
    #expect(decoded.success == true)
    let options = try #require(decoded.options)
    #expect(options.pluginID == "DemoPlugin")
    #expect(options.identity?.hasTrustedOnlineSource == true)
    #expect(options.identity?.hasValidRevision == true)
    #expect(options.identity?.revision == 3)
    #expect(options.identity?.shouldShowPayloadSource == true)
    #expect(options.localCandidate?.localDisplayPath == "…/plugins/demo")
    // 排除当前已绑定仓库与本地候选，仅保留可换源的第三方候选。
    #expect(options.actionCandidates.map(\.sourceKey) == ["github:someone/plugins"])

    let zeroRevision = """
      {
        "plugin_id": "DemoPlugin",
        "selection_status": "selected",
        "selection_reason": "",
        "identity": {
          "trusted_source_type": "official",
          "trusted_source_key": "github:jxxghp/MoviePilot-Plugins",
          "revision": 0
        },
        "candidates": [
          {
            "source_type": "third_party",
            "source_key": "github:someone/plugins",
            "repo_url": "https://github.com/someone/plugins",
            "package_generation": "v3",
            "plugin_version": "1.0.0"
          }
        ]
      }
      """
    let bare = try JSONDecoder().decode(
      PluginSourceOptionsResponse.self, from: Data(zeroRevision.utf8))
    let bareOpts = try #require(bare.options)
    #expect(bareOpts.identity?.revision == nil)
    #expect(bareOpts.identity?.hasValidRevision == false)
    #expect(
      PluginSourceBinding.confirmation(options: bareOpts, selectedKey: "github:someone/plugins")
        == nil)
  }

  @Test func rejectsUnsafeUrlsAndUnsupportedTrustedSourceTypes() {
    #expect(PluginSourceBinding.safeURL("https://github.com/a/b") == "https://github.com/a/b")
    #expect(PluginSourceBinding.safeURL("http://example.com/repo") == "http://example.com/repo")
    #expect(PluginSourceBinding.safeURL("local://demo?path=/tmp") == nil)
    #expect(PluginSourceBinding.safeURL("javascript:alert(1)") == nil)
    #expect(PluginSourceBinding.safeURL("https://user:pass@github.com/a/b") == nil)
    #expect(PluginSourceBinding.safeURL("https://github.com/a b") == nil)

    let futureIdentity = PluginSourceIdentity(
      trustedSourceType: "mirror_v2",
      trustedSourceKey: "mirror:demo",
      revision: 2
    )
    #expect(futureIdentity.hasUnsupportedTrustedType == true)
    #expect(futureIdentity.hasTrustedOnlineSource == false)
    let options = PluginSourceOptions(
      pluginID: "DemoPlugin",
      selectionStatus: "selected",
      selectionReason: "",
      identity: futureIdentity,
      candidates: [makeCandidate()]
    )
    #expect(
      PluginSourceBinding.confirmation(
        options: options, selectedKey: "github:jxxghp/MoviePilot-Plugins") == nil)
  }

  @Test func buildsBindAndChangeConfirmationsWithThirdPartyRiskWarning() throws {
    let official = makeCandidate(
      type: "official",
      key: "github:jxxghp/MoviePilot-Plugins",
      repo: "https://github.com/jxxghp/MoviePilot-Plugins"
    )
    let thirdParty = makeCandidate(
      type: "third_party",
      key: "github:alice/plugins",
      repo: "https://github.com/alice/plugins"
    )
    let local = makeCandidate(
      type: "local",
      key: nil,
      repo: "local://demo?path=/plugins/demo"
    )

    let unbound = PluginSourceOptions(
      pluginID: "DemoPlugin",
      selectionStatus: "conflict",
      selectionReason: "",
      identity: PluginSourceIdentity(
        trustedSourceType: "unknown", trustedSourceKey: nil, revision: nil),
      candidates: [thirdParty, local, official]
    )
    #expect(
      unbound.actionCandidates.map(\.sourceKey) == [
        "github:jxxghp/MoviePilot-Plugins", "github:alice/plugins",
      ])

    let bind = try #require(
      PluginSourceBinding.confirmation(options: unbound, selectedKey: "github:alice/plugins"))
    #expect(bind.isChange == false)
    #expect(bind.isThirdParty == true)
    #expect(bind.expectedRevision == nil)
    #expect(bind.description(pluginName: "示例").contains("第三方仓库"))

    let bound = PluginSourceOptions(
      pluginID: "DemoPlugin",
      selectionStatus: "selected",
      selectionReason: "",
      identity: PluginSourceIdentity(
        trustedSourceType: "official",
        trustedSourceKey: "github:jxxghp/MoviePilot-Plugins",
        payloadSourceType: "online",
        payloadSourceKey: "github:jxxghp/MoviePilot-Plugins",
        revision: 4
      ),
      candidates: [official, thirdParty]
    )
    #expect(bound.identity?.shouldShowPayloadSource == false)
    #expect(
      PluginSourceBinding.confirmation(
        options: bound, selectedKey: "github:jxxghp/MoviePilot-Plugins") == nil)
    let change = try #require(
      PluginSourceBinding.confirmation(options: bound, selectedKey: "github:alice/plugins"))
    #expect(change.isChange == true)
    #expect(change.expectedRevision == 4)
    #expect(change.description(pluginName: "示例").contains("jxxghp/MoviePilot-Plugins"))
    #expect(change.description(pluginName: "示例").contains("alice/plugins"))
  }

  @Test func rejectsMalformedCandidateEntries() {
    let malformed = """
      {
        "plugin_id": "DemoPlugin",
        "selection_status": "selected",
        "selection_reason": "",
        "identity": null,
        "candidates": [
          { "repo_url": "https://github.com/a/b" }
        ]
      }
      """
    #expect(throws: Error.self) {
      try JSONDecoder().decode(PluginSourceOptionsResponse.self, from: Data(malformed.utf8))
    }
  }
}
