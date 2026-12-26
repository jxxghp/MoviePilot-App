import Foundation
import Testing

@testable import MoviePilotCore

/// 站点编辑应完整保留隐藏字段，准确区分清空、零、未改动和并发冲突。
struct SiteEditorTests {
  /// Lite 忽略完整版的渲染开关，保留手动 Cookie、代理和扩展字段。
  @Test func liteSiteCompatibility() throws {
    let policy = GlobalUserPolicy.parse(from: [
      "data": ["APP_EDITION": "lite", "AI_AGENT_ENABLE": true]
    ])
    #expect(policy.isLite && !policy.isAgentEnabled && policy.isMusicEnabled)
    let legacy = GlobalUserPolicy.parse(from: ["AI_AGENT_ENABLE": true])
    #expect(!policy.canShowAssistantSettings(isAdministrator: true))
    #expect(!legacy.isLite && legacy.isAgentEnabled)
    let editor = try SiteEditor(response: Data(detail.utf8), expectedID: 8)
    let data = try editor.payload(editor.initial, latest: editor, isLite: policy.isLite)
    let row = try JSONDecoder().decode([String: JSONValue].self, from: data)
    #expect(row["render"] == nil)
    #expect(row["proxy"] != nil && row["cookie"] != nil && row["extension"] != nil)
  }

  private let detail =
    #"{"id":8,"name":"合成站","url":"https://site.example.test","pri":0,"domain":"example.test","timeout":0,"rss":null,"cookie":"synthetic","ua":"fixture","apikey":"demo","token":"sample","downloader":"Offline","filter":"custom","proxy":1,"render":0,"is_active":true,"public":1,"note":{"id":9007199254740993},"limit_interval":30,"limit_count":2,"limit_seconds":null,"extension":42}"#

  /// 完整编辑只改优先级，保留精确整数与未触碰的空值。
  @Test func preserveAndClear() throws {
    let editor = try SiteEditor(response: Data(detail.utf8), expectedID: 8)
    let latest = try SiteEditor(
      response: Data((#"{"success":true,"data":"# + detail + "}").utf8), expectedID: 8)
    var draft = editor.initial
    #expect(draft.proxy && !draft.render && draft.limited)
    #expect(draft.timeout == "0" && draft.priority == "0")
    draft.priority = "4"
    let data = try editor.payload(draft, latest: latest)
    let original = try JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any]
    var wanted = try #require(original)
    wanted["pri"] = 4
    let expected = try JSONSerialization.data(withJSONObject: wanted, options: [.sortedKeys])
    #expect(data == expected)
    #expect(String(decoding: data, as: UTF8.self).contains("9007199254740993"))
    draft.apiKey = ""
    draft.downloader = ""
    draft.limited = false
    draft.timeout = ""
    let cleared = try JSONDecoder().decode(
      [String: JSONValue].self, from: editor.payload(draft, latest: editor))
    #expect(cleared["apikey"] == .string("") && cleared["downloader"] == .string(""))
    #expect(cleared["timeout"] == .null && cleared["token"] == .string("sample"))
    for key in ["limit_interval", "limit_count", "limit_seconds"] {
      #expect(cleared[key] == .number(0))
    }
  }

  /// v3 省略空字段，受托管理员和 Lite 还可能缺少凭据或渲染开关。只提交确实编辑的值。
  @Test func omittedSiteFields() throws {
    let json =
      #"{"id":8,"name":"合成站","url":"https://site.example.test","domain":"example.test","pri":2,"is_active":false,"limit_count":4,"extension":42}"#
    let editor = try SiteEditor(response: Data(json.utf8), expectedID: 8)
    var draft = editor.initial
    #expect(!draft.active && !draft.render && !draft.proxy && draft.limited)
    #expect(draft.cookie.isEmpty && draft.timeout.isEmpty && draft.interval.isEmpty)
    draft.priority = "3"
    draft.downloader = "Home"
    let saved = try editor.payload(draft, latest: editor)
    var expected = try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
    expected["pri"] = .number(3)
    expected["downloader"] = .string("Home")
    #expect(try JSONDecoder().decode([String: JSONValue].self, from: saved) == expected)
    let newer = try SiteEditor(response: Data(saved), expectedID: 8)
    #expect(throws: SiteEditor.Failure.conflict) { try editor.payload(draft, latest: newer) }
  }

  /// 非完整详情、身份不符、数字错误及过期详情都不得写入。
  @Test func invalidAndStale() throws {
    let editor = try SiteEditor(response: Data(detail.utf8), expectedID: 8)
    let other = try SiteEditor(
      response: Data(detail.replacingOccurrences(of: "Offline", with: "Current").utf8),
      expectedID: 8)
    #expect(throws: SiteEditor.Failure.conflict) {
      try editor.payload(editor.initial, latest: other)
    }
    #expect(throws: SiteEditor.Failure.conflict) { try editor.payload(editor.initial, latest: nil) }
    #expect(throws: SiteEditor.Failure.invalid) {
      try SiteEditor(response: Data(detail.utf8), expectedID: 7)
    }
    for row in [
      "{}", #"{"id":8,"name":"合成站","is_active":true}"#,
      detail.replacingOccurrences(of: #""synthetic""#, with: "123"),
      #"{"success":false,"data":"# + detail + "}",
    ] {
      #expect(throws: SiteEditor.Failure.invalid) {
        try SiteEditor(response: Data(row.utf8), expectedID: 8)
      }
    }
    for invalid in ["-1", "1.5", "2147483648"] {
      var form = editor.initial
      form.count = invalid
      #expect(throws: SiteEditor.Failure.invalid) { try editor.payload(form, latest: editor) }
    }
  }

  /// 仅填地址即可创建，启用限流时写入合法零值。
  @Test func createByURL() throws {
    let editor = SiteEditor()
    var draft = editor.initial
    draft.url = "https://site.example.test"
    draft.limited = true
    draft.seconds = "0"
    let fields = try JSONDecoder().decode(
      [String: JSONValue].self, from: editor.payload(draft, latest: nil))
    #expect(fields["pri"] == .number(0))
    #expect(fields["name"] == nil && fields["id"] == nil && fields["domain"] == nil)
    #expect(fields["limit_seconds"] == .number(0) && fields["timeout"] == .number(15))
  }
}
