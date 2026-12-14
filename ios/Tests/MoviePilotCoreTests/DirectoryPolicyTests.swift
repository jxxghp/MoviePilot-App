import MoviePilotCore
import Testing

/// 整理选项按来源目录校验，模板清空按实例默认值确认。
struct DirectoryPolicyTests {
  /// 核实音乐关闭、部分成功、清理盘开关及清空后的服务端回读。
  @Test func updateAndReset() throws {
    let film = "MOVIE_RENAME_FORMAT"
    let env: [String: JSONValue] = [
      film: .string("old"), DirectoryPolicy.music: .string("artist"),
      DirectoryPolicy.source: .string("legacy"),
    ]
    let baseline = try DirectoryPolicy(environment: env, cleanup: nil, sources: ["douban": "豆瓣"])
    var draft = baseline.initial
    draft[film] = " "
    draft[DirectoryPolicy.music] = ""
    draft[DirectoryPolicy.cleanup] = "false"
    draft[DirectoryPolicy.source] = "douban"
    let defaults = [film: "{{title}}"]
    #expect(baseline.resets(draft, music: false) == [film])
    let first = try baseline.changes(draft, latest: baseline, defaults: defaults, music: false)
    #expect(
      first == [
        film: .null, DirectoryPolicy.cleanup: .bool(false),
        DirectoryPolicy.source: .string("douban"),
      ])
    let updated = try DirectoryPolicy(
      environment: [film: .string("{{title}}"), DirectoryPolicy.source: .string("douban")],
      cleanup: nil, sources: baseline.sources)
    #expect(
      try baseline.changes(draft, latest: updated, defaults: defaults, music: false) == [
        DirectoryPolicy.cleanup: .bool(false)
      ])
    #expect(throws: SystemPolicy.Failure.invalid) {
      try baseline.changes(draft, latest: baseline, defaults: defaults, music: true)
    }
  }

  /// 同名模板被其他端修改或来源已移除均阻止提交。
  @Test func rejectConflict() throws {
    let key = "TV_RENAME_FORMAT"
    let base = try DirectoryPolicy(
      environment: [key: .string("a"), DirectoryPolicy.source: .string("tmdb")], cleanup: false,
      sources: [:])
    let latest = try DirectoryPolicy(environment: [key: .string("b")], cleanup: true, sources: [:])
    var draft = base.initial
    draft[key] = "c"
    #expect(throws: SystemPolicy.Failure.conflict) {
      try base.changes(draft, latest: latest, defaults: [:], music: true)
    }
    draft = base.initial
    draft[DirectoryPolicy.source] = "missing"
    #expect(throws: SystemPolicy.Failure.invalid) {
      try base.changes(draft, latest: base, defaults: [:], music: true)
    }
    #expect(throws: SystemPolicy.Failure.invalid) {
      try DirectoryPolicy(environment: [key: .bool(false)], cleanup: nil, sources: [:])
    }
  }
}
