import AetherEngine
import Foundation
import MoviePilotCore

/// 由当前设备授权的无保护蓝光光盘及其可播放列表。
struct NativeBluRayDisc: Sendable {
  private static let subtitleExtensions: Set<String> = ["srt", "ass", "ssa", "vtt"]
  private static let subtitleFolders: Set<String> = [
    "sub", "subs", "subtitle", "subtitles", "字幕", "字幕文件",
  ]
  static let subtitleLimit = 12

  /// 播放列表自身的时间轴可跨片段，章节为相对列表起点的毫秒。
  struct Playlist: Identifiable, Sendable {
    let id: UInt32
    let durationMs: Int
    let chapterPositionsMs: [Int]
  }

  /// 区分损坏或不可读来源、未支持的光盘保护、无播放列表。
  enum ReadError: LocalizedError {
    case unreadable
    case protected
    case noTitles

    /// 用户可返回或重新选择来源。
    var errorDescription: String? {
      switch self {
      case .unreadable: L10n.text("无法读取蓝光光盘，请检查文件或文件夹。")
      case .protected: L10n.text("此光盘受保护，无法播放。")
      case .noTitles: L10n.text("此光盘没有可播放的列表。")
      }
    }
  }

  let location: URL
  let playlists: [Playlist]

  /// 引擎识别的正片标题 ID。
  let mainPlaylistID: UInt32

  /// 使用 AetherEngine 的光盘标题顺序与章节轴，确保选择和载入使用同一个 ID。
  static func read(_ selected: URL) throws -> Self {
    guard selected.isFileURL else { throw ReadError.unreadable }
    #if !AETHER_ENGINE_LEGACY
      if (try? selected.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
        let reader = try LocalBluRayDirectory(selected)
        let result = try AetherEngine.probe(source: .custom(reader))
        let mainID = result.selectedDiscTitleID ?? 0
        let playlists = result.discTitles.compactMap { title in
          guard title.playlist != nil, let id = UInt32(exactly: title.id) else {
            return nil as Playlist?
          }
          return Playlist(
            id: id, durationMs: milliseconds(title.durationSeconds),
            chapterPositionsMs: title.id == mainID
              ? result.discChapters.map { milliseconds($0.startSeconds) } : [])
        }
        guard let first = playlists.first else { throw ReadError.noTitles }
        return Self(
          location: selected, playlists: playlists,
          mainPlaylistID: UInt32(exactly: mainID) ?? first.id)
      }
    #endif
    guard selected.pathExtension.caseInsensitiveCompare("iso") == .orderedSame else {
      throw ReadError.unreadable
    }
    let inspection = AetherEngine.inspectDisc(url: selected)
    guard inspection.bdmvPresent else { throw ReadError.unreadable }
    if inspection.rootEntries.contains(where: {
      $0.uppercased() == "[D] AACS" || $0.uppercased() == "[D] BDSVM"
    }) {
      throw ReadError.protected
    }
    let playlists = inspection.titles.compactMap { title -> Playlist? in
      guard let id = UInt32(exactly: title.id) else { return nil }
      let duration = milliseconds(title.durationSeconds)
      let positions = Set(title.chapterStartsSeconds.map(milliseconds).filter { $0 < duration })
      return Playlist(id: id, durationMs: duration, chapterPositionsMs: positions.sorted())
    }
    guard let first = playlists.first else { throw ReadError.noTitles }
    let main =
      playlists.indices.contains(inspection.selectedTitleIndex)
      ? playlists[inspection.selectedTitleIndex].id : first.id
    return Self(location: selected, playlists: playlists, mainPlaylistID: main)
  }

  /// 将引擎提供的光盘时标转成播放器所用的毫秒。
  private static func milliseconds(_ seconds: Double) -> Int {
    Int(exactly: (seconds * 1_000).rounded()) ?? 0
  }

  /// 在用户授权的原盘目录及常见字幕子目录内查找外挂字幕。
  static func sidecarSubtitles(in selection: URL) -> [URL] {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
    guard let metadata = try? selection.resourceValues(forKeys: keys),
      metadata.isDirectory == true, metadata.isSymbolicLink != true
    else { return [] }
    let files = FileManager.default
    let rootEntries =
      (try? files.contentsOfDirectory(
        at: selection, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
    var subtitles = rootEntries.lazy.filter(isReadableSubtitle).sorted {
      $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
    }
    for entry in rootEntries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
    where subtitleFolders.contains(entry.lastPathComponent.lowercased()) {
      guard let attributes = try? entry.resourceValues(forKeys: keys),
        attributes.isDirectory == true, attributes.isSymbolicLink != true
      else { continue }
      let children =
        (try? files.contentsOfDirectory(
          at: entry,
          includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey],
          options: .skipsHiddenFiles)) ?? []
      subtitles.append(
        contentsOf: children.filter(isReadableSubtitle).sorted {
          $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        })
    }
    return Array(subtitles.prefix(subtitleLimit))
  }

  /// 在选取或载入时确认字幕格式、普通文件类型与移动端读取上限。
  static func isReadableSubtitle(_ url: URL) -> Bool {
    guard url.isFileURL, subtitleExtensions.contains(url.pathExtension.lowercased()),
      let attributes = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey,
      ]),
      attributes.isRegularFile == true, attributes.isSymbolicLink != true,
      let size = attributes.fileSize, (1...2_097_152).contains(size)
    else { return false }
    return true
  }
}
