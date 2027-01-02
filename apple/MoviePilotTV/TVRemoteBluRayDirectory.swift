import Foundation

#if !AETHER_ENGINE_LEGACY
  import AetherEngine
#endif

// MARK: - 蓝光剧集多标题智能匹配（Clip 链 Play-All 识别 + 时长邻近排序）

/// 在多集蓝光原盘中选择与目标单集最匹配的 MPLS 标题，自动剔除“连播全集（Play-All）”标题并按时长邻近度排序。
enum TVBluRayEpisodeMatcher {
  /// 供纯逻辑测试与真实 `TitleInfo` 复用的轻量片段键。
  struct ClipSignature: Hashable, Sendable {
    let clipID: String
    let inTicks: UInt64
    let outTicks: UInt64
  }

  /// 供匹配器消费的标准化标题描述。
  struct CandidateTitle: Equatable, Sendable {
    let id: Int
    let playlist: String?
    let durationSeconds: Double
    let clips: [ClipSignature]
  }

  #if !AETHER_ENGINE_LEGACY
    /// 从内核 `TitleInfo` 构造匹配候选列表。
    static func candidates(from titles: [TitleInfo]) -> [CandidateTitle] {
      titles.map { title in
        CandidateTitle(
          id: title.id,
          playlist: title.playlist,
          durationSeconds: title.durationSeconds,
          clips: title.clips.map {
            ClipSignature(clipID: $0.clipID, inTicks: $0.inTicks, outTicks: $0.outTicks)
          }
        )
      }
    }
  #endif

  /// 识别属于“全集连播（Play-All）”的标题 ID 集合：其片段序列按顺序包含至少 2 个其他独立标题的完整片段链。
  static func playAllTitleIDs(in titles: [CandidateTitle]) -> Set<Int> {
    var result = Set<Int>()
    for candidate in titles where candidate.clips.count >= 2 {
      var containedCount = 0
      for other in titles where other.id != candidate.id && !other.clips.isEmpty {
        if other.clips.count < candidate.clips.count,
          containsContiguousSubsequence(candidate.clips, other.clips)
        {
          containedCount += 1
          if containedCount >= 2 {
            result.insert(candidate.id)
            break
          }
        }
      }
    }
    return result
  }

  /// 根据目标单集时长选择最佳蓝光标题：排除 Play-All 与花絮过短标题后，按时长差升序匹配。
  static func bestTitleID(
    in titles: [CandidateTitle],
    targetDurationSeconds: Double?,
    episodeIndexHint: Int? = nil
  ) -> Int? {
    guard !titles.isEmpty else { return nil }
    let playAll = playAllTitleIDs(in: titles)
    let nonPlayAll = titles.filter { !playAll.contains($0.id) }
    let pool = nonPlayAll.isEmpty ? titles : nonPlayAll

    // 若已提供单集参考时长，优先按时长邻近度筛选合理区间内的正片标题
    if let target = targetDurationSeconds, target > 60 {
      let tolerance = max(180, target * 0.25)
      let nearby = pool.filter { abs($0.durationSeconds - target) <= tolerance }
      let ranked = (nearby.isEmpty ? pool : nearby).sorted { lhs, rhs in
        let dL = abs(lhs.durationSeconds - target)
        let dR = abs(rhs.durationSeconds - target)
        if abs(dL - dR) > 3 {
          return dL < dR
        }
        return (lhs.playlist ?? "") < (rhs.playlist ?? "")
      }
      if let idx = episodeIndexHint, idx >= 0, nearby.count > idx {
        // 多集时长高度一致时按播放列表编号顺序对应集数
        let byPlaylist = nearby.sorted {
          ($0.playlist ?? String($0.id)) < ($1.playlist ?? String($1.id))
        }
        let span =
          (byPlaylist.map(\.durationSeconds).max() ?? 0)
          - (byPlaylist.map(\.durationSeconds).min() ?? 0)
        if span <= 90 {
          return byPlaylist[idx].id
        }
      }
      return ranked.first?.id
    }

    if let idx = episodeIndexHint, idx >= 0 {
      let ordered = pool.sorted { ($0.playlist ?? String($0.id)) < ($1.playlist ?? String($1.id)) }
      if ordered.indices.contains(idx) {
        return ordered[idx].id
      }
    }
    return pool.max(by: { $0.durationSeconds < $1.durationSeconds })?.id
  }

  /// 检查 `haystack` 是否连续包含 `needle` 片段序列。
  private static func containsContiguousSubsequence(
    _ haystack: [ClipSignature],
    _ needle: [ClipSignature]
  ) -> Bool {
    guard !needle.isEmpty, haystack.count >= needle.count else { return false }
    for start in 0...(haystack.count - needle.count) {
      var matched = true
      for offset in 0..<needle.count {
        if haystack[start + offset] != needle[offset] {
          matched = false
          break
        }
      }
      if matched { return true }
    }
    return false
  }
}

// MARK: - 远程 BDMV 目录读取器（基于分块 HTTP Range 预读）

#if !AETHER_ENGINE_LEGACY
  /// 远程 BDMV 文件条目（例如来自 MoviePilot 存储/WebDAV 目录列表）。
  struct TVRemoteBluRayEntry: Sendable, Hashable {
    let relativePath: String
    let url: URL
    let size: Int64
  }

  /// 面向远程 HTTP/存储目录的 `DiscDirectoryReader` 实现，支持按需随机 Range 分块读取 PLAYLIST / CLIPINF / STREAM。
  final class TVRemoteBluRayDirectory: DiscDirectoryReader, @unchecked Sendable {
    private let entries: [String: TVRemoteBluRayEntry]
    private let headers: [String: String]
    private let session: URLSession
    let preferredPlaylist: String?

    init(
      entries: [TVRemoteBluRayEntry],
      headers: [String: String] = [:],
      preferredPlaylist: String? = nil,
      session: URLSession = TVNetworkSession.shared
    ) {
      var map: [String: TVRemoteBluRayEntry] = [:]
      for entry in entries where entry.size > 0 {
        let normalized = entry.relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
          .uppercased()
        map[normalized] = entry
      }
      self.entries = map
      self.headers = headers
      self.preferredPlaylist = preferredPlaylist
      self.session = session
    }

    var discFiles: [(path: String, size: Int64)] {
      entries.map { (path: $0.key, size: $0.value.size) }.sorted { $0.path < $1.path }
    }

    func makeIndependentReader() -> (any IOReader)? { self }

    func openDiscFile(_ path: String) -> (any IOReader)? {
      let key = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).uppercased()
      guard let entry = entries[key] else { return nil }
      return RemoteRangeFileReader(entry: entry, headers: headers, session: session)
    }

    func read(_ buffer: UnsafeMutablePointer<UInt8>?, size: Int32) -> Int32 { 0 }
    func seek(offset: Int64, whence: Int32) -> Int64 { -1 }
    func close() {}
  }

  /// 使用 256 KB 分块缓存的同步桥接 HTTP Range 读取器，适配 FFmpeg / AetherEngine 自定义 I/O 线程。
  private final class RemoteRangeFileReader: IOReader, @unchecked Sendable {
    private static let chunkBytes = 256 * 1024

    private let entry: TVRemoteBluRayEntry
    private let headers: [String: String]
    private let session: URLSession
    private let lock = NSLock()
    private var cursor: Int64 = 0
    private var cachedStart: Int64 = -1
    private var cachedData = Data()
    private var isClosed = false

    init(entry: TVRemoteBluRayEntry, headers: [String: String], session: URLSession) {
      self.entry = entry
      self.headers = headers
      self.session = session
    }

    func read(_ buffer: UnsafeMutablePointer<UInt8>?, size: Int32) -> Int32 {
      guard let buffer, size > 0 else { return -1 }
      let (pos, closed) = lock.withLock { (cursor, isClosed) }
      guard !closed else { return -1 }
      guard pos < entry.size else { return 0 }

      if let copied = copyFromCache(position: pos, into: buffer, maxCount: Int(size)) {
        return Int32(copied)
      }

      let fetchEnd = min(entry.size - 1, pos + Int64(max(Self.chunkBytes, Int(size))) - 1)
      guard let fetched = fetchRange(start: pos, end: fetchEnd), !fetched.isEmpty else {
        return -1
      }
      let copyCount = min(Int(size), fetched.count)
      fetched.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return }
        memcpy(buffer, base, copyCount)
      }
      lock.withLock {
        cachedStart = pos
        cachedData = fetched
        cursor = pos + Int64(copyCount)
      }
      return Int32(copyCount)
    }

    func seek(offset: Int64, whence: Int32) -> Int64 {
      lock.withLock {
        guard !isClosed else { return -1 }
        if whence == 0x10000 { return entry.size }
        let target: Int64
        switch whence {
        case SEEK_SET: target = offset
        case SEEK_CUR: target = cursor + offset
        case SEEK_END: target = entry.size + offset
        default: return -1
        }
        guard target >= 0, target <= entry.size else { return -1 }
        cursor = target
        return cursor
      }
    }

    func close() {
      lock.withLock {
        isClosed = true
        cachedData.removeAll(keepingCapacity: false)
        cachedStart = -1
      }
    }

    private func copyFromCache(
      position: Int64, into buffer: UnsafeMutablePointer<UInt8>, maxCount: Int
    ) -> Int? {
      lock.withLock {
        guard cachedStart >= 0,
          position >= cachedStart,
          position < cachedStart + Int64(cachedData.count)
        else { return nil }
        let offset = Int(position - cachedStart)
        let available = cachedData.count - offset
        let count = min(maxCount, available)
        cachedData.withUnsafeBytes { raw in
          guard let base = raw.baseAddress else { return }
          memcpy(buffer, base.advanced(by: offset), count)
        }
        cursor = position + Int64(count)
        return count
      }
    }

    private func fetchRange(start: Int64, end: Int64) -> Data? {
      var request = URLRequest(url: entry.url, cachePolicy: .reloadIgnoringLocalCacheData)
      request.timeoutInterval = 15
      request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
      for (k, v) in headers {
        request.setValue(v, forHTTPHeaderField: k)
      }
      let semaphore = DispatchSemaphore(value: 0)
      final class Box: @unchecked Sendable { var data: Data? }
      let box = Box()
      let task = session.dataTask(with: request) { data, response, _ in
        if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
          box.data = data
        }
        semaphore.signal()
      }
      task.resume()
      _ = semaphore.wait(timeout: .now() + 16)
      return box.data
    }
  }
#endif
