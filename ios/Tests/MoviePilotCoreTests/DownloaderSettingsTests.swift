import Foundation
import Testing

@testable import MoviePilotCore

/// 从服务端快照到最终数组，检查类型切换、默认项和原始扩展属性。
struct DownloaderSettingsTests {
  /// 切换类型移除原类型字段，保留路径与未知值，不允许覆盖其他同名实例。
  @Test func switching() throws {
    let data = Data(
      #"[{"name":"A","type":"qbittorrent","enabled":true,"default":true,"extra":9,"config":{"host":"demo","sequentail":true,"custom":42,"apikey":"synthetic"},"path_mapping":[["cloud-2:/data:a","D:/movies"]]},{"name":"B","type":"rtorrent","enabled":true}]"#
        .utf8)
    let rows = try JSONDecoder().decode([NativeDownloaderConf].self, from: data)
    let first = rows[0]
    #expect(first.configBool("incomplete_files_ext"))
    #expect(first.configBool("sequentail"))
    #expect(first.mappings.first?.reference == "cloud-2")
    #expect(first.mappings.first?.path == "/data:a")
    let edit = try NativeDownloaderConf(
      original: first, name: "C", type: "transmission", enabled: false, isDefault: true,
      fields: ["host": .string("changed"), "rename_partial_files": .bool(false)],
      mappings: first.mappings)
    let saved = try NativeDownloaderConf.updating(rows, original: first, draft: edit)
    #expect(saved[1].isDefault && !saved[0].isDefault)
    #expect(
      saved[0].config == [
        "host": .string("changed"), "custom": .number(42), "rename_partial_files": .bool(false),
      ])
    let encoded = try JSONEncoder().encode(saved)
    let objects = try JSONDecoder().decode([[String: JSONValue]].self, from: encoded)
    #expect(objects[0]["extra"] == .number(9))
    #expect(try JSONDecoder().decode([NativeDownloaderConf].self, from: encoded) == saved)
    #expect(throws: NativeDownloaderConf.Failure.self) {
      try NativeDownloaderConf.updating(saved, original: first, draft: nil)
    }
    #expect(throws: NativeDownloaderConf.Failure.self) {
      try NativeDownloaderConf.updating(rows, original: nil, draft: first)
    }
    #expect(try NativeDownloaderConf.updating(rows, original: first, draft: nil)[0].isDefault)
  }

  /// 本地盘符、远端路径和损坏数据分别验证。
  @Test func paths() throws {
    #expect(DownloaderMapping(#"D:\media"#, "/dl").valid)
    #expect(!DownloaderMapping("cloud-1:D:/media", "/dl").valid)
    #expect(!DownloaderMapping("/source", "relative").valid)
    for bad in [
      #"{"name":"A","type":"qbittorrent","config":{"category":1}}"#,
      #"{"name":"B","type":"transmission","path_mapping":[["/no-target"]]}"#, #"{"name":"C"}"#,
    ] {
      #expect(throws: (any Error).self) {
        try JSONDecoder().decode(NativeDownloaderConf.self, from: Data(bad.utf8))
      }
    }
  }
}
