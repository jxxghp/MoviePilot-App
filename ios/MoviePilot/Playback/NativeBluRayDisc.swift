import Foundation
import Libbluray
import MoviePilotCore

/// 由当前设备授权的无保护蓝光光盘及其可播放列表。
struct NativeBluRayDisc: Sendable {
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

  /// 优先展示 libbluray 识别的正片，列表按时长排序。
  let mainPlaylistID: UInt32

  /// 仅允许系统选择的本地镜像或含 BDMV 的文件夹。
  static func read(_ selected: URL) throws -> Self {
    guard selected.isFileURL else { throw ReadError.unreadable }
    let isDirectory = (try? selected.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    let location: URL
    if isDirectory {
      location =
        selected.lastPathComponent.caseInsensitiveCompare("BDMV") == .orderedSame
        ? selected.deletingLastPathComponent() : selected
    } else {
      guard selected.pathExtension.caseInsensitiveCompare("iso") == .orderedSame else {
        throw ReadError.unreadable
      }
      location = selected
    }
    guard let disc = location.path.withCString({ bd_open($0, nil) }) else {
      throw ReadError.unreadable
    }
    defer { bd_close(disc) }
    guard let info = bd_get_disc_info(disc)?.pointee, info.bluray_detected != 0 else {
      throw ReadError.unreadable
    }
    guard info.aacs_detected == 0, info.bdplus_detected == 0 else { throw ReadError.protected }
    let count = bd_get_titles(disc, UInt8(TITLES_FILTER_DUP_TITLE), 0)
    let mainIndex = bd_get_main_title(disc)
    var mainID: UInt32?
    var playlists: [Playlist] = []
    for index in 0..<count {
      guard let title = bd_get_title_info(disc, index, 0) else { continue }
      defer { bd_free_title_info(title) }
      let info = title.pointee
      guard info.duration > 0, info.clip_count > 0 else { continue }
      let chapters = UnsafeBufferPointer(
        start: info.chapters, count: info.chapters == nil ? 0 : Int(info.chapter_count))
      let duration = Int(info.duration / 90)
      let positions = Set(
        chapters.lazy.map { Int($0.start / 90) }
          .filter { $0 >= 0 && $0 < duration }
      ).sorted()
      playlists.append(
        Playlist(id: info.playlist, durationMs: duration, chapterPositionsMs: positions))
      if Int(index) == Int(mainIndex) { mainID = info.playlist }
    }
    playlists.sort {
      $0.durationMs == $1.durationMs ? $0.id < $1.id : $0.durationMs > $1.durationMs
    }
    guard let longest = playlists.first else { throw ReadError.noTitles }
    return Self(location: location, playlists: playlists, mainPlaylistID: mainID ?? longest.id)
  }
}
