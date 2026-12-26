#if !AETHER_ENGINE_LEGACY
  import AetherEngine
  import Foundation

  /// 向引擎暴露授权 BDMV 目录里的播放列表、片段及定位信息。
  final class LocalBluRayDirectory: DiscDirectoryReader {
    private let files: [String: (URL, Int64)]
    let preferredPlaylist: String? = nil

    /// 接受原盘根目录或直接选中的 BDMV 目录，不跟随目录中的符号链接。
    init(_ selected: URL) throws {
      guard selected.isFileURL else { throw NativeBluRayDisc.ReadError.unreadable }
      let fileManager = FileManager.default
      let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
      let isBDMV = selected.lastPathComponent.caseInsensitiveCompare("BDMV") == .orderedSame
      let root = isBDMV ? selected : selected.appendingPathComponent("BDMV", isDirectory: true)
      let rootInfo = try root.resourceValues(forKeys: keys)
      guard rootInfo.isDirectory == true, rootInfo.isSymbolicLink != true else {
        throw NativeBluRayDisc.ReadError.unreadable
      }
      if !isBDMV,
        ["AACS", "BDSVM"].contains(where: {
          fileManager.fileExists(atPath: selected.appendingPathComponent($0).path)
        })
      {
        throw NativeBluRayDisc.ReadError.protected
      }

      let fileKeys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
      var entries: [String: (URL, Int64)] = [:]
      for name in ["PLAYLIST", "CLIPINF", "STREAM"] {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        guard let info = try? directory.resourceValues(forKeys: keys),
          info.isDirectory == true, info.isSymbolicLink != true
        else { continue }
        let children = try fileManager.contentsOfDirectory(
          at: directory, includingPropertiesForKeys: Array(fileKeys), options: .skipsHiddenFiles)
        for url in children {
          let info = try url.resourceValues(forKeys: fileKeys)
          guard info.isRegularFile == true, info.isSymbolicLink != true,
            let size = info.fileSize, size > 0
          else { continue }
          entries["BDMV/\(name)/\(url.lastPathComponent.uppercased())"] = (url, Int64(size))
        }
      }
      guard !entries.isEmpty else { throw NativeBluRayDisc.ReadError.noTitles }
      files = entries
    }

    /// 独立读取器共享只读文件列表，每次打开的片段使用独立游标。
    func makeIndependentReader() -> (any IOReader)? { self }

    /// 目录自身没有字节，列表中的每个文件单独交给引擎。
    var discFiles: [(path: String, size: Int64)] {
      files.map { (path: $0.key, size: $0.value.1) }.sorted { $0.path < $1.path }
    }

    /// 只打开已枚举且仍为普通文件的片段。
    func openDiscFile(_ path: String) -> (any IOReader)? {
      guard let (url, _) = files[path.uppercased()] else { return nil }
      return DiscFileReader(url)
    }

    /// 目录读取只通过文件入口，目录本身为空。
    func read(_ buffer: UnsafeMutablePointer<UInt8>?, size: Int32) -> Int32 { 0 }

    /// 目录没有字节位置。
    func seek(offset: Int64, whence: Int32) -> Int64 { -1 }

    /// 目录只保存路径，单个文件由其读取器关闭。
    func close() {}
  }

  /// 光盘文件的随机访问游标。文件描述符的读取、跳转和关闭由锁串行化。
  private final class DiscFileReader: IOReader, @unchecked Sendable {
    private let size: Int64
    private let lock = NSLock()
    private var descriptor: Int32

    /// 拒绝已被替换成符号链接的光盘文件。
    init?(_ url: URL) {
      let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
      guard fd >= 0 else { return nil }
      var info = stat()
      guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
        Darwin.close(fd)
        return nil
      }
      size = info.st_size
      descriptor = fd
    }

    /// 从当前游标复制至引擎提供的缓冲区。
    func read(_ buffer: UnsafeMutablePointer<UInt8>?, size: Int32) -> Int32 {
      lock.withLock {
        guard descriptor >= 0, let buffer, size > 0 else { return -1 }
        return Int32(Darwin.read(descriptor, buffer, Int(size)))
      }
    }

    /// 支持正常的文件 seek 和 FFmpeg 的非移动长度查询。
    func seek(offset: Int64, whence: Int32) -> Int64 {
      lock.withLock {
        guard descriptor >= 0 else { return -1 }
        if whence == 0x10000 { return size }
        return lseek(descriptor, offset, whence)
      }
    }

    /// 释放文件句柄，允许引擎重复执行清理。
    func close() {
      lock.withLock {
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
      }
    }

    deinit { close() }
  }
#endif
