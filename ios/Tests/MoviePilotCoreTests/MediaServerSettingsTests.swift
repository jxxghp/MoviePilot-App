import Foundation
import Testing

@testable import MoviePilotCore

/// 媒体服务器与实际 Web 配置保持同一组字段、清空和并发语义。
struct MediaServerSettingsTests {
  /// 原始快照同时包含设置页不认识的服务与扩展项。
  private func rows() throws -> [NativeMediaServerConf] {
    try JSONDecoder().decode(
      [NativeMediaServerConf].self,
      from: Data(
        #"[{"name":"A","type":"emby","sync_interval":0,"sync_libraries":["one"],"extra":12,"config":{"host":"demo","play_host":"old","apikey":"fixture","username":"a","future":true}},{"name":"B","type":"future"}]"#
          .utf8))
  }

  /// 清空播放地址与省略间隔必须生效，再次保存不能丢掉扩展和隐藏的服务。
  @Test func clearAndConflict() throws {
    let before = try rows()
    let first = before[0]
    #expect(first.interval == "0")
    let ids = NativeMediaServerConf.toggled(first.libraries, id: "two")
    #expect(ids == ["one", "two"])
    #expect(NativeMediaServerConf.toggled(ids, id: "all") == ["all"])
    let draft = try NativeMediaServerConf(
      original: first, name: "A", type: "emby", enabled: true, interval: "", libraries: ids,
      fields: ["host": .string("demo"), "play_host": .string(""), "username": .string("new")])
    let after = try NativeMediaServerConf.updating(before, original: first, draft: draft)
    let data = try JSONEncoder().encode(after)
    let loaded = try JSONDecoder().decode([NativeMediaServerConf].self, from: data)
    #expect(loaded[0].config["play_host"] == .string(""))
    #expect(loaded[0].config["future"] == .bool(true))
    #expect(loaded[0].libraries == ids)
    #expect(loaded[0].interval == "")
    #expect(loaded[1] == before[1])
    #expect(String(decoding: data, as: UTF8.self).contains(#""extra":12"#))
    #expect(throws: NativeMediaServerConf.Failure.self) {
      try NativeMediaServerConf.updating(after, original: first, draft: nil)
    }
    #expect(throws: NativeMediaServerConf.Failure.self) {
      try NativeMediaServerConf.updating(after, original: nil, draft: draft)
    }
  }

  /// 切换类型不能把旧密钥带进账号型服务，专用字段仅提交给支持的服务器。
  @Test func serverFields() throws {
    let original = try rows()[0]
    for type in [
      "navidrome", "trimemedia", "ugreen", "zspace", "mediavault", "plex", "jellyfin", "emby",
    ] {
      let draft = try NativeMediaServerConf(
        original: original, name: "test", type: type, enabled: true, interval: "0",
        libraries: ["all"],
        fields: [
          "host": .string("example"), "username": .string("member"), "apikey": .string("demo"),
          "password": .string("synthetic"),
          "token": .string("example"), "access_code": .string("test"),
          "mode": .string("media_service"), "scan_mode": .string("full_override"),
          "verify_ssl": .bool(false), "timeout": .number(45),
        ])
      let config = draft.config
      #expect((config["apikey"] != nil) == ["emby", "jellyfin", "mediavault"].contains(type))
      #expect(
        (config["password"] != nil)
          == ["navidrome", "trimemedia", "ugreen", "zspace"].contains(type))
      #expect((config["access_code"] != nil) == (type == "trimemedia"))
      #expect((config["timeout"] != nil) == (type == "plex"))
      #expect((config["verify_ssl"] != nil) == (type == "ugreen"))
      #expect(config["scan_mode"] == nil)
    }
  }
  /// 已存的数字优先级不能让更改后的扫描模式失效。
  @Test func legacyScan() throws {
    let row = try JSONDecoder().decode(
      NativeMediaServerConf.self,
      from: Data(
        #"{"name":"U","type":"ugreen","config":{"host":"local","scan_type":3,"scan_mode":1}}"#.utf8)
    )
    #expect(row.scanMode == "full_override")
    let edited = try NativeMediaServerConf(
      original: row, name: "U", type: "ugreen", enabled: true, interval: "", libraries: ["all"],
      fields: [
        "host": .string("local"), "mode": .string("internal"),
        "scan_mode": .string("new_and_modified"),
      ])
    #expect(edited.config["scan_type"] == nil)
    #expect(edited.scanMode == "new_and_modified")
  }
}
