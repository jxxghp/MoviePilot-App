import Foundation
import MoviePilotCore
import Testing

/// 使用合成 TrueType 验证文件落盘、顺序和播放时的文件所有权。
struct SubtitleFontLibraryTests {
  /// 重排决定下一次播放的默认字体，正在播放的文件保留到会话释放。
  @Test func importsReordersAndRetainsCurrentPlayback() throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let library = fixture.library()
    let alpha = try fixture.font("Fixture Alpha")
    let beta = try fixture.font("Fixture Beta")
    let added = try library.importFont(from: alpha).fonts
    let first = try #require(added.first)
    let duplicate = try library.importFont(from: alpha)
    #expect(duplicate.fonts == [first])
    let second = try #require(try library.importFont(from: beta).fonts.last)
    let initial = try #require(try library.preparePlayback())
    #expect(initial.family == "Fixture Alpha")
    #expect(try FileManager.default.contentsOfDirectory(atPath: initial.directory.path).count == 2)

    _ = try library.move(second.id, offset: -1)
    let reopened = fixture.library()
    #expect(try reopened.state().fonts == [second, first])
    #expect(try reopened.preparePlayback()?.family == "Fixture Beta")
    _ = try library.remove(first.id)
    #expect(try FileManager.default.contentsOfDirectory(atPath: initial.directory.path).count == 2)
    _ = try library.setEnabled(false)
    #expect(try reopened.preparePlayback() == nil)
    #expect(try reopened.state().fonts == [second])
  }

  /// 坏文件与丢失的文件都不会替换已有字体或阻断下一款有效字体。
  @Test func ignoresInvalidFilesAndUsesNextValidFont() throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let library = fixture.library()
    _ = try library.importFont(from: fixture.font("Fixture First"))
    let initial = try library.importFont(from: fixture.font("Fixture Next"))
    let invalid = fixture.root.appending(path: "corrupt.otf")
    try Data("invalid".utf8).write(to: invalid)
    #expect(throws: SubtitleFontLibrary.ImportError.invalidFont) {
      _ = try library.importFont(from: invalid)
    }
    #expect(try library.state() == initial)

    let first = try #require(initial.fonts.first)
    let target = fixture.root.appending(path: "fonts/\(first.id.uuidString).ttf")
    let replacement = Data(repeating: 0, count: first.bytes)
    try replacement.write(to: target, options: .atomic)
    #expect(try library.preparePlayback()?.family == "Fixture Next")
    _ = try library.importFont(from: fixture.font("Fixture First"))
    #expect(try library.preparePlayback()?.family == "Fixture First")
  }

  /// 测试仅写入独立目录，字体由现有 CoreText 合成逻辑产生。
  private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// 建立本次用例专属文件目录。
    init() throws {
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// 重开相同落盘目录以检查读取到的真实状态。
    func library() -> SubtitleFontLibrary {
      SubtitleFontLibrary(
        store: root.appending(path: "fonts"), playbackCache: root.appending(path: "playback"))
    }

    /// 合成测试用字体，不注册到系统。
    func font(_ family: String) throws -> URL {
      let url = root.appending(path: "\(family).ttf")
      let data = try #require(
        SubtitleTrueTypeFontSynthesizer.synthesizeFontData(
          familyName: family, codepointRanges: [0x0020...0x007E]))
      try data.write(to: url, options: .atomic)
      return url
    }

    /// 只清除当前用例专属的文件。
    func cleanup() { try? FileManager.default.removeItem(at: root) }
  }
}
