import CoreText
import CryptoKit
import Foundation

/// 保存设备本地的字幕字体、默认顺序和启用状态。导入和播放只读取各自已确认的文件。
public final class SubtitleFontLibrary: Sendable {
  /// 字体元数据使用随机文件标识，原始文件名只用于显示。
  public struct Font: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let family: String
    public let bytes: Int
    fileprivate let format: String
    fileprivate let digest: Data

    /// 盘上的路径只由内部的标识与字体格式组成。
    fileprivate var fileName: String { "\(id.uuidString).\(format)" }
  }

  /// 由原子清单保存的字体顺序与启用状态。
  public struct State: Codable, Equatable, Sendable {
    public fileprivate(set) var fonts: [Font] = []
    public fileprivate(set) var isEnabled = false
  }

  /// 播放期间保留当前字体文件，设置中重排或删除对下一次播放生效。
  public final class Playback: Sendable {
    public let directory: URL
    public let family: String

    /// 选定顺序中的首个有效字体并持有当前播放目录。
    fileprivate init(directory: URL, family: String) {
      self.directory = directory
      self.family = family
    }

    deinit {
      try? FileManager.default.removeItem(at: directory)
    }
  }

  /// 提供可以在设置中反馈的导入失败原因。
  public enum ImportError: Error, Equatable {
    case invalidFont
    case storageLimit
  }

  public static let formats: Set<String> = ["ttf", "otf", "ttc", "otc"]
  public static let shared = SubtitleFontLibrary(
    store: URL.applicationSupportDirectory.appending(
      path: "SubtitleFonts", directoryHint: .isDirectory),
    playbackCache: URL.cachesDirectory.appending(
      path: "SubtitleFontPlayback", directoryHint: .isDirectory))

  private static let capacity = 128 * 1024 * 1024
  private static let maximumFontBytes = 32 * 1024 * 1024
  private static let maximumFonts = 32
  private let store: URL
  private let playbackCache: URL
  private let lock = NSLock()

  /// 默认使用应用私有目录，测试可传入隔离目录。
  public init(store: URL, playbackCache: URL) {
    self.store = store
    self.playbackCache = playbackCache
  }

  /// 读取已经落盘的顺序和开关。
  public func state() throws -> State {
    try lock.withLock { try readState() }
  }

  /// 在文档提供方协调读取期间复制字体。失败时保留已有文件和清单。
  public func importFont(from source: URL) throws -> State {
    let format = source.pathExtension.lowercased()
    guard source.isFileURL, Self.formats.contains(format) else { throw ImportError.invalidFont }
    let accessed = source.startAccessingSecurityScopedResource()
    defer { if accessed { source.stopAccessingSecurityScopedResource() } }
    var coordinationError: NSError?
    var result: Result<State, any Error>?
    NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) {
      url in
      result = Result {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
          throw ImportError.invalidFont
        }
        guard size <= Self.maximumFontBytes else { throw ImportError.storageLimit }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maximumFontBytes + 1) ?? Data()
        guard data.count == size else { throw ImportError.invalidFont }
        return try lock.withLock {
          try install(data, format: format, name: source.lastPathComponent)
        }
      }
    }
    if let coordinationError { throw coordinationError }
    guard let result else { throw ImportError.invalidFont }
    return try result.get()
  }

  /// 把一个字体上移或下移一行，首项会成为播放时文本字幕的默认字体。
  public func move(_ id: UUID, offset: Int) throws -> State {
    try lock.withLock {
      var state = try readState()
      guard offset == -1 || offset == 1,
        let index = state.fonts.firstIndex(where: { $0.id == id }),
        state.fonts.indices.contains(index + offset)
      else { return state }
      state.fonts.swapAt(index, index + offset)
      try write(state)
      return state
    }
  }

  /// 已提交清单不会再引用被移除的字体，播放仍可读其本次快照。
  public func remove(_ id: UUID) throws -> State {
    try lock.withLock {
      var state = try readState()
      guard let index = state.fonts.firstIndex(where: { $0.id == id }) else { return state }
      let removed = state.fonts.remove(at: index)
      if state.fonts.isEmpty { state.isEnabled = false }
      try write(state)
      try? FileManager.default.removeItem(at: store.appending(path: removed.fileName))
      return state
    }
  }

  /// 启停导入字体时保留已安装文件与顺序。
  public func setEnabled(_ enabled: Bool) throws -> State {
    try lock.withLock {
      var state = try readState()
      state.isEnabled = enabled && !state.fonts.isEmpty
      try write(state)
      return state
    }
  }

  /// 只把当前启用且完整的字体交给字幕渲染层，优先顺序与设置中的列表一致。
  public func preparePlayback() throws -> Playback? {
    try lock.withLock {
      let files = FileManager.default
      let state = try readState()
      guard state.isEnabled else { return nil }
      let directory = playbackCache.appending(path: UUID().uuidString, directoryHint: .isDirectory)
      try files.createDirectory(at: directory, withIntermediateDirectories: true)
      var family: String?
      for font in state.fonts {
        let source = store.appending(path: font.fileName)
        guard
          (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) == font.bytes,
          let data = try? Data(contentsOf: source, options: .mappedIfSafe),
          Data(SHA256.hash(data: data)) == font.digest
        else { continue }
        let target = directory.appending(path: font.fileName)
        do {
          try files.linkItem(at: source, to: target)
        } catch {
          guard (try? files.copyItem(at: source, to: target)) != nil else { continue }
        }
        if family == nil { family = font.family }
      }
      if let family { return Playback(directory: directory, family: family) }
      try? files.removeItem(at: directory)
      return nil
    }
  }

  /// 先验证实际文件，再提交新的顺序。相同文件重复导入时只保留一份。
  private func install(_ data: Data, format: String, name: String) throws -> State {
    let files = FileManager.default
    var state = try readState()
    let digest = Data(SHA256.hash(data: data))
    if let index = state.fonts.firstIndex(where: { $0.digest == digest }) {
      let existing = store.appending(path: state.fonts[index].fileName)
      try data.write(to: existing, options: .atomic)
      state.isEnabled = true
      try write(state)
      return state
    }
    guard state.fonts.count < Self.maximumFonts,
      data.count <= Self.capacity - state.fonts.reduce(0, { $0 + $1.bytes })
    else {
      throw ImportError.storageLimit
    }
    try files.createDirectory(at: store, withIntermediateDirectories: true)
    let id = UUID()
    let target = store.appending(path: "\(id.uuidString).\(format)")
    try data.write(to: target, options: .atomic)
    do {
      guard
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(target as CFURL)
          as? [CTFontDescriptor],
        let first = descriptors.first,
        let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String,
        !family.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !family.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
      else { throw ImportError.invalidFont }
      state.fonts.append(
        Font(id: id, name: name, family: family, bytes: data.count, format: format, digest: digest))
      state.isEnabled = true
      try write(state)
      return state
    } catch {
      try? files.removeItem(at: target)
      throw error
    }
  }

  /// 清单损坏时保留原文件，禁止后续操作覆盖未知数据。
  private func readState() throws -> State {
    let manifest = store.appending(path: "index.json")
    do {
      let data = try Data(contentsOf: manifest)
      let state = try JSONDecoder().decode(State.self, from: data)
      guard state.fonts.count <= Self.maximumFonts,
        Set(state.fonts.map(\.id)).count == state.fonts.count,
        state.fonts.allSatisfy({
          Self.formats.contains($0.format) && (1...Self.maximumFontBytes).contains($0.bytes)
            && $0.digest.count == SHA256.Digest.byteCount && !$0.family.isEmpty
            && !$0.family.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }),
        state.fonts.reduce(0, { $0 + $1.bytes }) <= Self.capacity
      else { throw CocoaError(.fileReadCorruptFile) }
      return state
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return State()
    }
  }

  /// 原子写入完整清单，避免读到尚未落盘的排序或开关。
  private func write(_ state: State) throws {
    try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
    try JSONEncoder().encode(state).write(to: store.appending(path: "index.json"), options: .atomic)
  }
}
