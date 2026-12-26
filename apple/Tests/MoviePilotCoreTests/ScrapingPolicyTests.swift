import MoviePilotCore
import Testing

/// 刮削表单与后端默认值、历史开关及并发更新的兼容性。
struct ScrapingPolicyTests {
  /// 缺项不回填，只有歌词提供质量升级，旧布尔开关保留原义。
  @Test func defaultsAndChoices() throws {
    let policy = try ScrapingPolicy([
      "movie_nfo": .bool(false), "tv_nfo": .bool(true), "movie_disc": .string("always"),
    ])
    #expect(policy.initial.count == 28)
    #expect(policy.initial["movie_nfo"] == "skip")
    #expect(policy.initial["tv_nfo"] == "missingOnly")
    #expect(policy.initial["movie_disc"] == "overwrite")
    #expect(policy.initial["music_lyrics"] == "upgrade")
    #expect(
      ScrapingForm.fields.filter { $0.options.contains("upgrade") }.map(\.key) == ["music_lyrics"])
    for value: JSONValue in [.null, .number(1), .string("upgrade"), .string("future")] {
      #expect(throws: ScrapingPolicy.Failure.invalid) { try ScrapingPolicy(["tv_nfo": value]) }
    }
  }

  /// 合并其他端的最新值，保留隐藏项和扩展键，拒绝冲突并可重试已成功的提交。
  @Test func mergeAndReadback() throws {
    let base = try ScrapingPolicy([:])
    var draft = base.initial
    draft["music_lyrics"] = "skip"
    draft["season_backdrop"] = "overwrite"
    let current: [String: JSONValue] = ["extension": .bool(true), "episode_thumb": .bool(false)]
    let patch = try #require(try base.update(draft, latest: ScrapingPolicy(current), music: false))
    #expect(
      patch == [
        "extension": .bool(true), "episode_thumb": .bool(false),
        "season_backdrop": .string("overwrite"),
      ])
    #expect(try base.update(draft, latest: ScrapingPolicy(patch), music: false) == nil)
    let other = try ScrapingPolicy(["season_backdrop": .string("skip")])
    #expect(throws: ScrapingPolicy.Failure.conflict) {
      try base.update(draft, latest: other, music: true)
    }
    draft["movie_poster"] = "upgrade"
    #expect(throws: ScrapingPolicy.Failure.invalid) {
      try base.update(draft, latest: base, music: true)
    }
  }
}
