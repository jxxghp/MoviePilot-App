import AVFoundation
import AVKit
import CryptoKit
import ImageIO
import MediaPlayer
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import os

/// 当前播放版本的章节起点，时间单位为毫秒。
struct PlaybackChapter: Decodable, Sendable, Equatable {
  let startMs: Int
  let title: String
  /// 服务端代理的同源章节缩略图地址；旧服务端或未生成章节图时为空。
  let imageUrl: URL?
  /// V3 的拖动采样标记，旧清单缺失时按标题兼容。
  var previewOnly: Bool?
}

/// 保留原生拖动与辅助功能的章节进度条；章节按钮具有独立的点击区域。
@MainActor
private final class ChapterPositionSlider: UISlider {
  var chapters: [PlaybackChapter] = [] {
    didSet {
      guard chapters != oldValue else { return }
      for button in chapterButtons { button.removeFromSuperview() }
      chapterButtons = chapters.enumerated().map { index, chapter in
        let button = UIButton(type: .custom)
        button.isEnabled = isEnabled
        button.setImage(
          UIImage(
            systemName: "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 6)),
          for: .normal)
        button.accessibilityLabel =
          chapter.title.isEmpty ? L10n.format("章节 %d", index + 1) : chapter.title
        button.accessibilityIdentifier = "playback-chapter-\(chapter.startMs)"
        button.accessibilityValue =
          "\(chapter.startMs / 60000):\(String(format: "%02d", chapter.startMs / 1000 % 60))"
        button.addAction(
          UIAction { [weak self] _ in self?.onChapterSelected?(chapter) }, for: .touchUpInside)
        superview?.addSubview(button)
        return button
      }
      setNeedsLayout()
    }
  }
  var timelineOffsetMs = 0 { didSet { if timelineOffsetMs != oldValue { setNeedsLayout() } } }
  var durationMs = 0 { didSet { if durationMs != oldValue { setNeedsLayout() } } }
  /// 仅在跨越章节边界时刷新标记，避免每次心跳都触发整条时间轴布局。
  override var value: Float {
    didSet {
      if chapterIndex(at: oldValue) != chapterIndex(at: value) { setNeedsLayout() }
    }
  }
  /// 解码器就绪后立即启用章节按钮，即使进度和布局还未改变。
  override var isEnabled: Bool {
    didSet {
      guard isEnabled != oldValue else { return }
      for button in chapterButtons { button.isEnabled = isEnabled }
    }
  }
  var onChapterSelected: ((PlaybackChapter) -> Void)?
  private var chapterButtons: [UIButton] = []

  /// 四舍五入消除原生浮点滑块在章节起点处的小数误差。
  private func chapterIndex(at progress: Float) -> Int? {
    guard durationMs > 0 else { return nil }
    let current = Int((Double(progress) * Double(durationMs)).rounded())
    return chapters.lastIndex { $0.startMs + timelineOffsetMs <= current }
  }

  /// 标记作为滑块的同级按钮，保留原生滑块与章节各自的辅助功能焦点。
  override func didMoveToSuperview() {
    super.didMoveToSuperview()
    for button in chapterButtons { superview?.addSubview(button) }
  }

  /// 将章节起点对齐到原生轨道并突出当前章节，不影响未知时长和越界章节。
  override func layoutSubviews() {
    super.layoutSubviews()
    let track = trackRect(forBounds: bounds)
    let first = thumbRect(forBounds: bounds, trackRect: track, value: minimumValue).midX
    let last = thumbRect(forBounds: bounds, trackRect: track, value: maximumValue).midX
    let active = chapterIndex(at: value)
    for (index, button) in chapterButtons.enumerated() {
      let chapter = chapters[index]
      button.isHidden = durationMs <= 0 || chapter.startMs + timelineOffsetMs >= durationMs
      let fraction =
        durationMs > 0 ? CGFloat(chapter.startMs + timelineOffsetMs) / CGFloat(durationMs) : 0
      let frame = convert(
        CGRect(
          x: first + (last - first) * fraction - 12, y: bounds.midY - 12, width: 24, height: 24),
        to: superview)
      if button.frame != frame { button.frame = frame }
      let tint: UIColor = index == active ? .systemCyan : .white
      if button.tintColor != tint { button.tintColor = tint }
      let traits: UIAccessibilityTraits = index == active ? [.button, .selected] : .button
      if button.accessibilityTraits != traits { button.accessibilityTraits = traits }
    }
  }
}

/// 已由当前 MoviePilot 实例授权的媒体清单，不包含访问令牌；当条目为 `.strm` 时可选携带客户端直链地址。
struct MediaPlaybackManifest: Decodable, Sendable {
  let itemId: String
  let server: String?
  let serverType: String?
  let title: String
  let contentUrl: URL
  let strmUrl: URL?
  let customHeaders: [String: String]
  let mediaType: String?
  var artist: String?
  var album: String?
  let subtitles: [MediaPlaybackSubtitle]
  /// 保留原始清单中的缩略图时间点，仅供拖动预览使用。
  let chapters: [PlaybackChapter]
  /// 预先筛出真实章节，避免每次刷新播放进度时重新解析预览标题。
  let navigationChapters: [PlaybackChapter]
  let lyricsUrl: URL?
  let mediaSourceId: String?
  let playSessionId: String?
  var playbackLease: LocalPlaybackLease?
  let progressSyncMode: String?
  let resumePositionMs: Int?
  let durationMs: Int?
  let danmakuEnabled: Bool
  let seriesName: String?
  let seasonNumber: Int?
  let episodeNumber: Int?
  let year: Int?
  let tmdbId: String?
  let fileName: String?
  let fileSize: Int?
  let playbackRoutes: [PlaybackRouteCandidate]
  var resolvedTarget: PreparedPlaybackTarget?
  var fallbackRoutes: [PlaybackRouteCandidate]
  /// 可选原始文件名提示（如 `track.flac`），用于在无后缀 `/mediaserver/stream?itemid=file.xxx` URL 下精准选核。
  var fileNameHint: String?
  /// 只由本机蓝光选择入口赋值，服务端响应不能请求光盘设备。
  var bluRayPlaylistID: UInt32?

  private enum CodingKeys: String, CodingKey {
    case itemId
    case server
    case serverType
    case title
    case contentUrl
    case strmUrl
    case mediaType
    case artist
    case album
    case subtitles
    case chapters
    case lyricsUrl
    case mediaSourceId
    case playSessionId, playbackLease
    case progressSyncMode
    case resumePositionMs
    case durationMs
    case danmakuEnabled
    case seriesName
    case seasonNumber
    case episodeNumber
    case year
    case tmdbId
    case fileName
    case fileSize
    case playbackRoutes
  }

  /// 创建播放清单；缺少章节的旧服务端继续使用空时间轴。
  init(
    itemId: String,
    server: String?,
    serverType: String? = nil,
    title: String,
    contentUrl: URL,
    strmUrl: URL? = nil,
    customHeaders: [String: String] = [:],
    mediaType: String?,
    artist: String?,
    album: String?,
    subtitles: [MediaPlaybackSubtitle],
    chapters: [PlaybackChapter] = [],
    lyricsUrl: URL?,
    mediaSourceId: String? = nil,
    playSessionId: String? = nil,
    progressSyncMode: String? = nil,
    resumePositionMs: Int? = nil,
    durationMs: Int? = nil,
    danmakuEnabled: Bool = false,
    seriesName: String? = nil,
    seasonNumber: Int? = nil,
    episodeNumber: Int? = nil,
    year: Int? = nil,
    tmdbId: String? = nil,
    fileName: String? = nil,
    fileSize: Int? = nil,
    playbackRoutes: [PlaybackRouteCandidate] = [],
    resolvedTarget: PreparedPlaybackTarget? = nil,
    fallbackRoutes: [PlaybackRouteCandidate] = [],
    fileNameHint: String? = nil,
    bluRayPlaylistID: UInt32? = nil
  ) {
    self.itemId = itemId
    self.server = server
    self.serverType = serverType
    self.title = title
    self.contentUrl = contentUrl
    self.strmUrl = strmUrl
    self.customHeaders = customHeaders
    self.mediaType = mediaType
    self.artist = artist
    self.album = album
    self.subtitles = subtitles
    self.chapters = chapters
    self.navigationChapters = Self.navigationChapters(chapters, serverType: serverType)
    self.lyricsUrl = lyricsUrl
    self.mediaSourceId = mediaSourceId
    self.playSessionId = playSessionId
    self.progressSyncMode = progressSyncMode
    self.resumePositionMs = resumePositionMs
    self.durationMs = durationMs
    self.danmakuEnabled = danmakuEnabled
    self.seriesName = seriesName
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.year = year
    self.tmdbId = tmdbId
    self.fileName = fileName
    self.fileSize = fileSize
    self.playbackRoutes = playbackRoutes
    self.resolvedTarget = resolvedTarget
    self.fallbackRoutes = fallbackRoutes
    self.fileNameHint = fileNameHint
    self.bluRayPlaylistID = bluRayPlaylistID
  }

  /// 解码兼容旧服务端的播放清单。
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    itemId = try container.decode(String.self, forKey: .itemId)
    server = try container.decodeIfPresent(String.self, forKey: .server)
    serverType = try container.decodeIfPresent(String.self, forKey: .serverType)
    title = try container.decode(String.self, forKey: .title)
    contentUrl = try container.decode(URL.self, forKey: .contentUrl)
    let rawStrm = try container.decodeIfPresent(String.self, forKey: .strmUrl)
    let pointer = rawStrm.flatMap { PlayableMediaFormat.parseStrmContent($0) }
    strmUrl = pointer?.url
    customHeaders = pointer?.headers ?? [:]
    mediaType = try container.decodeIfPresent(String.self, forKey: .mediaType)
    artist = try container.decodeIfPresent(String.self, forKey: .artist)
    album = try container.decodeIfPresent(String.self, forKey: .album)
    subtitles =
      try container.decodeIfPresent([MediaPlaybackSubtitle].self, forKey: .subtitles) ?? []
    chapters = (try container.decodeIfPresent([PlaybackChapter].self, forKey: .chapters) ?? [])
      .filter { $0.startMs >= 0 }.sorted { $0.startMs < $1.startMs }
    navigationChapters = Self.navigationChapters(chapters, serverType: serverType)
    lyricsUrl = try container.decodeIfPresent(URL.self, forKey: .lyricsUrl)
    mediaSourceId = try container.decodeIfPresent(String.self, forKey: .mediaSourceId)
    playSessionId = try container.decodeIfPresent(String.self, forKey: .playSessionId)
    playbackLease = try container.decodeIfPresent(LocalPlaybackLease.self, forKey: .playbackLease)
    progressSyncMode = try container.decodeIfPresent(String.self, forKey: .progressSyncMode)
    resumePositionMs = try container.decodeIfPresent(Int.self, forKey: .resumePositionMs)
    durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
    danmakuEnabled = try container.decodeIfPresent(Bool.self, forKey: .danmakuEnabled) ?? false
    seriesName = try container.decodeIfPresent(String.self, forKey: .seriesName)
    seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
    episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber)
    year = try container.decodeIfPresent(Int.self, forKey: .year)
    tmdbId = try container.decodeIfPresent(String.self, forKey: .tmdbId)
    fileName = try container.decodeIfPresent(String.self, forKey: .fileName)
    fileSize = try container.decodeIfPresent(Int.self, forKey: .fileSize)
    playbackRoutes =
      try container.decodeIfPresent([PlaybackRouteCandidate].self, forKey: .playbackRoutes) ?? []
    resolvedTarget = nil
    fallbackRoutes = []
    fileNameHint = fileName
  }

  /// 自有库的预览点不参与跳章、切集、片头片尾识别及进度条标记。
  private static func navigationChapters(_ entries: [PlaybackChapter], serverType: String?)
    -> [PlaybackChapter]
  {
    entries.filter {
      !PlaybackChapterPolicy.isPreview(
        serverType: serverType, startMs: $0.startMs, title: $0.title, previewOnly: $0.previewOnly)
    }
  }

  /// 获取拖动位置之前最近的章节图或自动预览图，解码器能取帧时无需调用。
  func previewImageURL(at positionMs: Int) -> URL? {
    chapters.last { $0.startMs <= positionMs }?.imageUrl
  }

  /// 代理地址可能没有后缀，使用已校验的目标路径或文件名判断原盘。
  var isISOImage: Bool {
    [strmUrl, contentUrl].contains { $0?.pathExtension.lowercased() == "iso" }
      || playbackRoutes.contains { route in
        route.kind == .strmDirect && URL(string: route.url)?.pathExtension.lowercased() == "iso"
      }
      || [fileName, fileNameHint].contains { $0?.lowercased().hasSuffix(".iso") == true }
  }

  /// 只有无法从文件名判断格式的 STRM 才需要探测卷标。
  var isStreamPointer: Bool {
    strmUrl != nil || playbackRoutes.contains { $0.kind == .strmDirect }
      || [fileName, fileNameHint].contains { $0?.lowercased().hasSuffix(".strm") == true }
  }

  /// STRM 中的附加请求头只属于该直链，代理或其他媒体服务器使用各自的凭据。
  func streamHeaders(for url: URL) -> [String: String] {
    if let strmUrl, url != strmUrl { return [:] }
    return customHeaders
  }

  /// 按用户的 STRM 偏好选择实际线路。
  func preferredPlaybackURL(strmDirectEnabled: Bool) -> URL {
    if strmDirectEnabled, let strmUrl {
      return strmUrl
    }
    return contentUrl
  }

  /// 当前是否处于优先 STRM 直链且存在同源代理流可供失败自动回退。
  func canFallbackToProxy(strmDirectEnabled: Bool) -> Bool {
    guard strmDirectEnabled, let strmUrl else { return false }
    return strmUrl != contentUrl
  }

  /// 将反代环境生成的 `http://.../api/v1/mediaserver/...` 地址统一对齐到当前已验证的实例地址（保留外部直连流原样）。
  func rebased(for address: ServerAddress) -> MediaPlaybackManifest {
    let rebasedContent = address.rebasingInstanceAPIURL(contentUrl)
    let rebasedSubtitles = subtitles.map {
      MediaPlaybackSubtitle(
        subtitleId: $0.subtitleId,
        title: $0.title,
        language: $0.language,
        url: address.rebasingInstanceAPIURL($0.url)
      )
    }
    let rebasedChapters = chapters.map { chapter in
      PlaybackChapter(
        startMs: chapter.startMs,
        title: chapter.title,
        imageUrl: chapter.imageUrl.map { address.rebasingInstanceAPIURL($0) },
        previewOnly: chapter.previewOnly)
    }
    let rebasedLyrics = lyricsUrl.map { address.rebasingInstanceAPIURL($0) }
    let rebasedRoutes = playbackRoutes.map { route -> PlaybackRouteCandidate in
      guard route.kind == .mpProxy, let rawURL = URL(string: route.url) else { return route }
      return PlaybackRouteCandidate(
        kind: route.kind,
        url: address.rebasingInstanceAPIURL(rawURL).absoluteString,
        probeUrl: route.probeUrl,
        headers: route.headers,
        priority: route.priority,
        requiresSameOriginAuth: route.requiresSameOriginAuth
      )
    }
    return MediaPlaybackManifest(
      itemId: itemId,
      server: server,
      serverType: serverType,
      title: title,
      contentUrl: rebasedContent,
      strmUrl: strmUrl,
      customHeaders: customHeaders,
      mediaType: mediaType,
      artist: artist,
      album: album,
      subtitles: rebasedSubtitles,
      chapters: rebasedChapters,
      lyricsUrl: rebasedLyrics,
      mediaSourceId: mediaSourceId,
      playSessionId: playSessionId,
      progressSyncMode: progressSyncMode,
      resumePositionMs: resumePositionMs,
      durationMs: durationMs,
      danmakuEnabled: danmakuEnabled,
      seriesName: seriesName,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      year: year,
      tmdbId: tmdbId,
      fileName: fileName,
      fileSize: fileSize,
      playbackRoutes: rebasedRoutes,
      resolvedTarget: resolvedTarget,
      fallbackRoutes: fallbackRoutes,
      fileNameHint: fileNameHint
    )
  }
}

/// 播放清单中的外挂字幕，来源为服务端流或用户授权的蓝光字幕文件。
struct MediaPlaybackSubtitle: Decodable, Sendable {
  let subtitleId: String
  let title: String
  let language: String?
  let url: URL
}

/// 播放队列中的单集或单曲信息（兼容视频连续剧分集与音乐专辑曲目）。
struct MediaPlaybackQueueItem: Decodable, Sendable {
  let itemId: String
  let title: String
  let server: String?
  let artworkURL: String?
  let artist: String?
  let album: String?
  let subtitle: String?
  let mediaSourceId: String?
  let partGroupID: String?
  let durationMs: Int?

  /// 创建分集、曲目或分卷队列项；分卷元数据仅用于累计时间轴。
  init(
    itemId: String,
    title: String,
    server: String? = nil,
    artworkURL: String? = nil,
    artist: String? = nil,
    album: String? = nil,
    subtitle: String? = nil,
    mediaSourceId: String? = nil,
    partGroupID: String? = nil,
    durationMs: Int? = nil
  ) {
    self.itemId = itemId
    self.title = title
    self.server = server
    self.artworkURL = artworkURL
    self.artist = artist
    self.album = album
    self.subtitle = subtitle
    self.mediaSourceId = mediaSourceId
    self.partGroupID = partGroupID
    self.durationMs = durationMs
  }

  /// 展开一个作品自己的分卷，媒体源和段内进度不从首段借用。
  static func parts(detail: MediaServerItemDetailDTO, title: String, artworkURL: String?) -> [Self]
  {
    MediaServerMultipart.playableParts(detail.parts).enumerated().map { offset, part in
      Self(
        itemId: part.itemId, title: title, server: detail.server, artworkURL: artworkURL,
        subtitle: L10n.format("第 %d 段 · %@", offset + 1, part.name ?? title),
        mediaSourceId: part.mediaSourceId,
        partGroupID: detail.id, durationMs: part.durationMs)
    }
  }
}

/// LRC 中带播放起始秒数的歌词行。
private struct MediaPlaybackLyricCue: Sendable {
  let time: Double
  let text: String
}

/// 流媒体服务端点和媒体 URL 均限定到当前实例来源。
@MainActor
final class MediaPlaybackClient {
  private let address: ServerAddress
  private let accessToken: String
  /// 离线终态仅能由同一实例、同一账号的客户端补报。
  let progressStorageKey: String
  private let accountID: Int
  private let session: URLSession
  private var resourceCookie: HTTPCookie?
  private var selectedServer: String?
  private var selectedMediaSourceID: String?

  /// 登录实例与账号决定同步范围。未登录的本地文件播放不写入用户配置。
  func makeTrackMemory() -> PlaybackTrackMemory? {
    guard accountID > 0, !accessToken.isEmpty else { return nil }
    let url = endpoint(["api", "v1", "user", "config", PlaybackTrackPreference.key])
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    return PlaybackTrackMemory(scope: progressStorageKey, request: request, session: session)
  }

  /// 以短生命周期、无 Cookie 的网络会话访问当前实例播放接口。
  init(address: ServerAddress, accessToken: String, accountID: Int) {
    self.address = address
    self.accessToken = accessToken
    self.accountID = accountID
    progressStorageKey = PlaybackQueueScope.storageKey(address: address, accountID: accountID)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 120
    session = URLSession(configuration: configuration)
  }

  /// 每次用本次登录的身份构造请求，队列不保存授权头。
  var localProgress: LocalPlaybackOutbox? {
    guard !accessToken.isEmpty else { return nil }
    var request = URLRequest(url: endpoint(["api", "v1", "mediaserver", "progress"]))
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    return LocalPlaybackOutbox(
      address: address, accountID: accountID, request: request, session: session)
  }

  /// 创建与当前实例严格同源的弹幕代理仓库客户端。
  func makeDanmakuRepository() -> DanmakuRepository {
    DanmakuRepository(address: address, accessToken: accessToken)
  }

  /// 读取分卷发现详情；旧接口或请求失败时不影响现有单文件起播。
  func loadDetail(itemId: String, server: String?) async -> MediaServerItemDetailDTO? {
    var query = [URLQueryItem(name: "itemid", value: itemId)]
    if let server { query.append(URLQueryItem(name: "server", value: server)) }
    var request = URLRequest(
      url: endpoint(["api", "v1", "mediaserver", "detail"], queryItems: query))
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    guard let (data, response) = try? await session.data(for: request),
      (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4_194_304
    else { return nil }
    let envelope = try? JSONDecoder().decode(
      MediaPlaybackEnvelope<MediaServerItemDetailDTO>.self, from: data)
    return envelope?.success == true ? envelope?.data : nil
  }

  /// 使用当前实例访问令牌读取已入库条目、流地址和外挂字幕清单，支持指定多版本媒体源。
  func loadManifest(itemId: String, server: String? = nil, mediaSourceId: String? = nil)
    async throws -> MediaPlaybackManifest
  {
    if server == LocalPlaybackOutbox.server || server == nil {
      await localProgress?.flush(itemID: itemId)
      try Task.checkCancellation()
    }
    selectedServer = server
    var queryItems = [URLQueryItem(name: "itemid", value: itemId)]
    if let server { queryItems.append(URLQueryItem(name: "server", value: server)) }
    if let mediaSourceId, !mediaSourceId.isEmpty {
      queryItems.append(URLQueryItem(name: "media_source_id", value: mediaSourceId))
    }
    queryItems.append(URLQueryItem(name: "playback_control", value: "1"))
    let opened = ContinuousClock.now
    let url = endpoint(
      ["api", "v1", "mediaserver", "stream-info"],
      queryItems: queryItems)
    var request = URLRequest(url: url)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let clientHeaders = await MainActor.run { PlaybackProgressReporter.shared.clientHeaders() }
    for (headerName, headerValue) in clientHeaders {
      request.setValue(headerValue, forHTTPHeaderField: headerName)
    }
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse else {
      throw MediaPlaybackError.unavailable
    }
    if response.statusCode == 401
      || (response.statusCode == 403 && APIClient.isTokenInvalidForbiddenBody(data))
    {
      throw MediaPlaybackError.unauthorized
    }
    guard response.statusCode == 200,
      let cookieHeader = response.value(forHTTPHeaderField: "Set-Cookie"),
      let cookie = HTTPCookie.cookies(
        withResponseHeaderFields: ["Set-Cookie": cookieHeader], for: url
      ).first,
      data.count <= 1_048_576
    else { throw MediaPlaybackError.unavailable }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard
      let envelope = try? decoder.decode(
        MediaPlaybackEnvelope<MediaPlaybackManifest>.self, from: data),
      envelope.success, let rawManifest = envelope.data
    else { throw MediaPlaybackError.unavailable }
    var manifest = rawManifest.rebased(for: address)
    manifest.playbackLease = rawManifest.playbackLease
    manifest.playbackLease?.issued = opened
    guard
      manifest.itemId == itemId,
      manifest.mediaType == nil || manifest.mediaType == "video" || manifest.mediaType == "audio",
      isTrustedMediaURL(
        manifest.contentUrl, itemId: itemId, server: server, mediaSourceId: mediaSourceId)
    else { throw MediaPlaybackError.unavailable }
    selectedServer = manifest.server ?? server
    selectedMediaSourceID = manifest.mediaSourceId ?? mediaSourceId
    resourceCookie = cookie
    guard
      manifest.subtitles.allSatisfy({
        isTrustedSubtitleURL($0.url, itemId: itemId, server: server)
      })
    else {
      throw MediaPlaybackError.unavailable
    }
    if let lyricsURL = manifest.lyricsUrl,
      !isTrustedLyricsURL(lyricsURL, itemId: itemId, server: server)
    {
      throw MediaPlaybackError.unavailable
    }
    return await resolvePlaybackRoutes(for: manifest)
  }

  /// 只使用签发清单时的实例凭据和同源控制路径。
  func control(_ id: String, position: @escaping () -> Int, terminate: @escaping (String?) -> Void)
    -> LocalPlaybackControl
  {
    let url = endpoint(["api", "v1", "mediaserver", "playback", id])
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 13)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    return LocalPlaybackControl(
      request: request, session: session, position: position, terminate: terminate)
  }

  /// 使用流清单返回的同源资源 Cookie 拉取章节缩略图，避免把访问令牌写入图片 URL。
  func loadChapterImage(_ url: URL) async -> UIImage? {
    guard address.contains(url) else { return nil }
    var request = URLRequest(url: url)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("image/*", forHTTPHeaderField: "Accept")
    if let cookie = resourceCookie {
      let baseCookie = "\(cookie.name)=\(cookie.value)"
      let merged =
        CloudflareAccessCredentialRegistry.shared.mergedCookieHeader(
          existing: baseCookie, for: address) ?? baseCookie
      request.setValue(merged, forHTTPHeaderField: "Cookie")
    }
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    guard let (data, response) = try? await session.data(for: request),
      let http = response as? HTTPURLResponse,
      http.statusCode == 200,
      data.count > 16,
      data.count <= 2 * 1024 * 1024,
      let image = UIImage(data: data)
    else { return nil }
    return image
  }

  /// 将当前播放位置、会话生命周期及轨道上下文异步回传给媒体服务器，返回 HTTP 2xx 是否成功。
  @discardableResult
  func reportProgress(
    itemId: String,
    server: String?,
    mediaSourceId: String?,
    positionMs: Int,
    durationMs: Int?,
    isPaused: Bool,
    state: String,
    eventName: String? = nil,
    playSessionId: String? = nil,
    clientId: String? = nil,
    deviceName: String? = nil,
    platform: String? = "iOS",
    appVersion: String? = nil,
    playMethod: String = "DirectPlay",
    playbackTimeMs: Int? = nil,
    audioStreamIndex: Int? = nil,
    subtitleStreamIndex: Int? = nil,
    seq: Int? = nil
  ) async -> Bool {
    guard let server, !server.isEmpty, !itemId.isEmpty, !itemId.hasPrefix("file."),
      !itemId.hasPrefix("file:")
    else { return false }
    let url = endpoint(["api", "v1", "mediaserver", "progress"])
    var payload: [String: Any] = [
      "item_id": itemId,
      "server": server,
      "position_ms": max(0, positionMs),
      "is_paused": isPaused,
      "state": state,
      "play_method": playMethod,
    ]
    if let mediaSourceId, !mediaSourceId.isEmpty { payload["media_source_id"] = mediaSourceId }
    if let durationMs, durationMs > 0 { payload["duration_ms"] = durationMs }
    if let eventName, !eventName.isEmpty { payload["event_name"] = eventName }
    if let playSessionId, !playSessionId.isEmpty { payload["play_session_id"] = playSessionId }
    if let clientId, !clientId.isEmpty { payload["client_id"] = clientId }
    if let deviceName, !deviceName.isEmpty { payload["device_name"] = deviceName }
    if let platform, !platform.isEmpty { payload["platform"] = platform }
    if let appVersion, !appVersion.isEmpty { payload["app_version"] = appVersion }
    if let playbackTimeMs, playbackTimeMs >= 0 { payload["playback_time_ms"] = playbackTimeMs }
    if let audioStreamIndex, audioStreamIndex >= 0 {
      payload["audio_stream_index"] = audioStreamIndex
    }
    if let subtitleStreamIndex { payload["subtitle_stream_index"] = subtitleStreamIndex }
    if let seq, seq >= 0 { payload["seq"] = seq }
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return false }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    request.httpBody = body
    guard let (_, response) = try? await session.data(for: request),
      let http = response as? HTTPURLResponse
    else { return false }
    return (200..<300).contains(http.statusCode)
  }

  /// 下载所选外挂字幕到 App 临时目录（兼容实时字体子集化慢响应、64MB 上限与真实格式嗅探），避免把账号令牌放进播放器 URL。
  func download(_ subtitle: MediaPlaybackSubtitle, itemId: String) async throws -> URL {
    guard isTrustedSubtitleURL(subtitle.url, itemId: itemId, server: selectedServer) else {
      throw MediaPlaybackError.unavailable
    }
    var request = URLRequest(url: subtitle.url)
    request.timeoutInterval = 90
    request.setValue(nil, forHTTPHeaderField: "Range")
    request.setValue(nil, forHTTPHeaderField: "If-Range")
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)

    let maxSubtitleBytes = 64 * 1024 * 1024
    let (data, contentType) = try await Self.fetchBoundedSubtitlePayload(
      session: session,
      request: request,
      maxBytes: maxSubtitleBytes
    )
    let idExt = (subtitle.subtitleId as NSString).pathExtension.lowercased()
    let urlExt = subtitle.url.pathExtension.lowercased()
    let ext = Self.sniffSubtitleExtension(
      data: data,
      contentType: contentType,
      idExt: idExt,
      urlExt: urlExt
    )
    let fileURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("moviepilot-\(UUID().uuidString)")
      .appendingPathExtension(ext)
    try data.write(to: fileURL, options: .atomic)
    return fileURL
  }

  /// 在后台并发执行器中以原生分块回调流式读取有界外挂字幕响应（兼容分块未知长度 `-1` 与最高 64MB 内嵌子集化字体，避免逐字节协程切换与阻塞主线程）。
  nonisolated private static func fetchBoundedSubtitlePayload(
    session: URLSession,
    request: URLRequest,
    maxBytes: Int
  ) async throws -> (data: Data, contentType: String?) {
    do {
      let fetched = try await BoundedHTTPTransfer.fetch(
        session: session,
        request: request,
        refuseRedirects: false
      ) { http in
        guard http.statusCode == 200 else {
          return .reject(MediaPlaybackError.subtitleUnavailable)
        }
        let expectedLength = http.expectedContentLength
        guard
          expectedLength == NSURLSessionTransferSizeUnknown
            || (expectedLength >= 0 && expectedLength <= Int64(maxBytes))
        else {
          return .reject(MediaPlaybackError.subtitleUnavailable)
        }
        return .allow(maxBytes: maxBytes)
      }
      guard !fetched.data.isEmpty else {
        throw MediaPlaybackError.subtitleUnavailable
      }
      return (fetched.data, fetched.response.value(forHTTPHeaderField: "Content-Type"))
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw MediaPlaybackError.subtitleUnavailable
    }
  }

  /// 综合 `Content-Type` 与前 4KB UTF-8/UTF-16 文本头嗅探外挂字幕真实扩展名（解决无后缀 URL 与 SRT 实时转带内嵌字体 ASS）。
  nonisolated static func sniffSubtitleExtension(
    data: Data,
    contentType: String?,
    idExt: String,
    urlExt: String
  ) -> String {
    let headerSample = decodeSubtitleHeaderSample(data.prefix(4_096))
      .trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF} \t\r\n"))
      .lowercased()
    if headerSample.contains("[script info]")
      || headerSample.contains("[v4+ styles]")
      || headerSample.contains("[v4 styles]")
      || headerSample.contains("scripttype:")
    {
      return "ass"
    }
    if headerSample.hasPrefix("webvtt") {
      return "vtt"
    }

    if let rawMime = contentType?.split(separator: ";", maxSplits: 1).first?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    {
      switch rawMime {
      case "text/x-ssa", "text/x-ass", "application/x-ssa", "application/x-ass":
        return "ass"
      case "text/vtt":
        return "vtt"
      case "application/x-subrip", "text/srt":
        return "srt"
      default:
        break
      }
    }

    let allowedExts: Set<String> = ["srt", "ass", "ssa", "vtt", "smi", "sub"]
    if allowedExts.contains(idExt) {
      return idExt
    }
    if allowedExts.contains(urlExt) {
      return urlExt
    }
    return "srt"
  }

  /// 解码外挂字幕前部采样字节（兼容 UTF-8 BOM、UTF-16 LE/BE 及截断边界安全的 UTF-8 解码）。
  nonisolated private static func decodeSubtitleHeaderSample(_ prefix: Data) -> String {
    guard !prefix.isEmpty else { return "" }
    let bytes = [UInt8](prefix)
    if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
      return String(decoding: bytes.dropFirst(3), as: UTF8.self)
    }
    if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
      let evenCount = (bytes.count - 2) & ~1
      if evenCount > 0,
        let decoded = String(
          data: Data(bytes[2..<(2 + evenCount)]),
          encoding: .utf16LittleEndian
        )
      {
        return decoded
      }
    }
    if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
      let evenCount = (bytes.count - 2) & ~1
      if evenCount > 0,
        let decoded = String(
          data: Data(bytes[2..<(2 + evenCount)]),
          encoding: .utf16BigEndian
        )
      {
        return decoded
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  /// 下载当前音频的同源 LRC 文本，并限制大小和字符集以控制内存使用。
  func downloadLyrics(_ url: URL, itemId: String) async throws -> String {
    guard isTrustedLyricsURL(url, itemId: itemId, server: selectedServer) else {
      throw MediaPlaybackError.lyricsUnavailable
    }
    var request = URLRequest(url: url)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse, response.statusCode == 200,
      !data.isEmpty, data.count <= 2 * 1024 * 1024
    else { throw MediaPlaybackError.lyricsUnavailable }
    if let text = String(data: data, encoding: .utf8) { return text }
    if let text = String(data: data, encoding: .utf16) { return text }
    throw MediaPlaybackError.lyricsUnavailable
  }

  /// 仅从当前实例图片代理读取限长封面，并缩小解码以适配原生 Now Playing 视图。
  func downloadArtwork(_ url: URL) async throws -> UIImage {
    guard isTrustedArtworkURL(url) else { throw MediaPlaybackError.artworkUnavailable }
    var request = URLRequest(url: url)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("image/avif,image/webp,image/png,image/jpeg", forHTTPHeaderField: "Accept")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse, response.statusCode == 200,
      let responseURL = response.url, isTrustedArtworkURL(responseURL),
      response.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("image/") == true,
      !data.isEmpty, data.count <= 8 * 1024 * 1024,
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      width <= 16_384, height <= 16_384, width * height <= 80_000_000,
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 960,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { throw MediaPlaybackError.artworkUnavailable }
    return UIImage(cgImage: image)
  }

  /// 通过受控有界 HTTP Range 拉取音频头/尾片段（供内嵌封面与歌词解析器使用，同源附加实例凭据，跨源严格剥离）。
  func fetchByteRange(
    _ url: URL,
    start: Int64,
    endInclusive: Int64,
    customHeaders: [String: String] = [:]
  ) async -> (data: Data, totalSize: Int64?, isPartial: Bool)? {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
      return nil
    }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.setValue("bytes=\(start)-\(endInclusive)", forHTTPHeaderField: "Range")
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    if address.contains(url) {
      request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
      if let cookie = resourceCookie {
        let baseCookie = "\(cookie.name)=\(cookie.value)"
        let merged =
          CloudflareAccessCredentialRegistry.shared.mergedCookieHeader(
            existing: baseCookie, for: address) ?? baseCookie
        request.setValue(merged, forHTTPHeaderField: "Cookie")
      }
      CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    } else {
      for (k, v) in customHeaders {
        let lower = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !lower.isEmpty, !v.isEmpty, lower != "range", lower != "accept-encoding" {
          request.setValue(v, forHTTPHeaderField: k)
        }
      }
    }
    guard let (data, response) = try? await session.data(for: request),
      let http = response as? HTTPURLResponse,
      http.statusCode == 206 || http.statusCode == 200,
      !data.isEmpty
    else { return nil }
    let isPartial = http.statusCode == 206
    let maxAllowed = Int(max(endInclusive - start + 1, 0)) + 4096
    let bounded = data.count > maxAllowed ? data.prefix(maxAllowed) : data
    var totalSize: Int64?
    if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
      let slash = contentRange.lastIndex(of: "/")
    {
      let tail = contentRange[contentRange.index(after: slash)...]
        .trimmingCharacters(in: .whitespacesAndNewlines)
      totalSize = Int64(tail)
    } else if !isPartial, let lenStr = http.value(forHTTPHeaderField: "Content-Length") {
      totalSize = Int64(lenStr.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return (Data(bounded), totalSize, isPartial)
  }

  /// 通过音乐曲目元数据匹配媒体服务器音频流与 LRC 歌词。
  func loadMusicManifest(title: String, artist: String?, album: String?) async throws
    -> MediaPlaybackManifest
  {
    let opened = ContinuousClock.now
    let url = endpoint(
      ["api", "v1", "mediaserver", "stream-info", "music"],
      queryItems: [URLQueryItem(name: "playback_control", value: "1")])
    var payload: [String: String] = ["title": title]
    if let artist, !artist.isEmpty { payload["artist"] = artist }
    if let album, !album.isEmpty { payload["album"] = album }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    let clientHeaders = await MainActor.run { PlaybackProgressReporter.shared.clientHeaders() }
    for (headerName, headerValue) in clientHeaders {
      request.setValue(headerValue, forHTTPHeaderField: headerName)
    }
    request.httpBody = try JSONEncoder().encode(payload)
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse else {
      throw MediaPlaybackError.unavailable
    }
    if response.statusCode == 401
      || (response.statusCode == 403 && APIClient.isTokenInvalidForbiddenBody(data))
    {
      throw MediaPlaybackError.unauthorized
    }
    guard response.statusCode == 200,
      let cookieHeader = response.value(forHTTPHeaderField: "Set-Cookie"),
      let cookie = HTTPCookie.cookies(
        withResponseHeaderFields: ["Set-Cookie": cookieHeader], for: url
      ).first,
      data.count <= 1_048_576
    else { throw MediaPlaybackError.unavailable }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard
      let envelope = try? decoder.decode(
        MediaPlaybackEnvelope<MediaPlaybackManifest>.self, from: data),
      envelope.success, let rawManifest = envelope.data
    else { throw MediaPlaybackError.unavailable }
    var manifest = rawManifest.rebased(for: address)
    manifest.playbackLease = rawManifest.playbackLease
    manifest.playbackLease?.issued = opened
    guard
      isTrustedMediaURL(manifest.contentUrl, itemId: manifest.itemId, server: manifest.server)
    else { throw MediaPlaybackError.unavailable }
    selectedServer = manifest.server
    selectedMediaSourceID = manifest.mediaSourceId
    resourceCookie = cookie
    return await resolvePlaybackRoutes(for: manifest)
  }

  /// 对后端下发的 `playback_routes` 做安全白名单过滤、并发探测与首跳预检，产出主路由和有序回退队列。
  private func resolvePlaybackRoutes(for manifest: MediaPlaybackManifest) async
    -> MediaPlaybackManifest
  {
    var candidates: [PlaybackRouteCandidate] = []
    for route in manifest.playbackRoutes {
      guard PlaybackRoutePlanner.isSafeHttpURL(route.url) else { continue }
      if route.kind == .mpProxy {
        if route.url == manifest.contentUrl.absoluteString {
          candidates.append(route)
        }
        continue
      }
      if route.kind == .strmDirect, route.url == manifest.strmUrl?.absoluteString,
        !manifest.customHeaders.isEmpty
      {
        candidates.append(
          PlaybackRouteCandidate(
            kind: route.kind, url: route.url, probeUrl: route.probeUrl,
            headers: manifest.customHeaders.merging(route.headers) { _, explicit in explicit },
            priority: route.priority, requiresSameOriginAuth: route.requiresSameOriginAuth))
      } else {
        candidates.append(route)
      }
    }
    if let strmUrl = manifest.strmUrl,
      !candidates.contains(where: { $0.kind == .strmDirect })
    {
      candidates.append(
        PlaybackRouteCandidate(
          kind: .strmDirect,
          url: strmUrl.absoluteString,
          headers: manifest.customHeaders,
          priority: 10
        ))
    }
    if !candidates.contains(where: { $0.kind == .mpProxy }) {
      candidates.append(
        PlaybackRouteCandidate(
          kind: .mpProxy,
          url: manifest.contentUrl.absoluteString,
          priority: 100,
          requiresSameOriginAuth: true
        ))
    }

    let preferStrm =
      (UserDefaults.standard.object(forKey: "nativeV2.playback.strmDirectPlay") as? Bool) ?? true
    let preferDirect =
      (UserDefaults.standard.object(forKey: "nativeV2.playback.directPlay") as? Bool) ?? true

    guard
      let plan = await PlaybackRouteResolver.shared.resolve(
        server: manifest.server,
        routes: candidates,
        preferStrmDirect: preferStrm,
        preferServerDirect: preferDirect
      )
    else {
      return manifest
    }

    let ordered = [plan.active] + plan.fallbacks
    var resolved = manifest
    for (idx, candidate) in ordered.enumerated() {
      if let prepared = await PlaybackRouteResolver.shared.preparePlayableTarget(
        for: candidate, server: manifest.server)
      {
        resolved.resolvedTarget = prepared
        resolved.fallbackRoutes = Array(ordered.dropFirst(idx + 1))
        return resolved
      }
    }
    let proxyCandidate = PlaybackRouteCandidate(
      kind: .mpProxy,
      url: manifest.contentUrl.absoluteString,
      priority: 100,
      requiresSameOriginAuth: true
    )
    resolved.resolvedTarget = PreparedPlaybackTarget(
      route: proxyCandidate, url: manifest.contentUrl, headers: [:])
    resolved.fallbackRoutes = []
    return resolved
  }

  /// 为本地及支持渐进流式的远端存储（SMB / OpenList / 阿里云盘 / 115 等）音视频文件签发短期 HTTP Range 流票据（`POST /api/v1/mediaserver/stream-ticket`），实现边加载边播放。
  private func createStorageStreamTicket(
    storage: String, path: String, fileName: String, isAudio: Bool
  ) async throws -> String? {
    struct TicketData: Decodable {
      let itemId: String
    }
    let url = endpoint(["api", "v1", "mediaserver", "stream-ticket"])
    let ext = (fileName as NSString).pathExtension
    let payload: [String: Any] = [
      "file": [
        "storage": storage,
        "type": "file",
        "path": path,
        "name": fileName,
        "extension": ext,
      ],
      "media_type": isAudio ? "audio" : "video",
    ]
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { return nil }
    if http.statusCode == 401
      || (http.statusCode == 403 && APIClient.isTokenInvalidForbiddenBody(data))
    {
      throw MediaPlaybackError.unauthorized
    }
    guard http.statusCode == 200 else { return nil }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard
      let envelope = try? decoder.decode(MediaPlaybackEnvelope<TicketData>.self, from: data),
      envelope.success,
      let itemId = envelope.data?.itemId,
      !itemId.isEmpty
    else { return nil }
    return itemId
  }

  /// 加载本地或云盘存储音视频播放清单：
  /// - 所有非 `.strm` 音视频文件严格通过 `stream-ticket` + `stream-info` 获取 HTTP Range 流地址与同名 LRC 歌词，边加载边播放，
  ///   严禁回退 `POST /api/v1/storage/download` 下载整部媒体文件（避免在服务端 `TEMP_PATH` 与本机临时目录产生大体积副本）；
  /// - 仅远端 `.strm` 轻量文本指针文件（`<= 64 KB`）在无流票据时读取直链。
  func loadStorageFileManifest(
    storage: String, path: String, fileName: String, isAudio: Bool
  ) async throws -> MediaPlaybackManifest {
    let normalizedStorage = storage.trimmingCharacters(in: .whitespacesAndNewlines)
    let extForTicket =
      (fileName as NSString).pathExtension.isEmpty
      ? (path as NSString).pathExtension
      : (fileName as NSString).pathExtension
    let isStrm = PlayableMediaFormat.isStrmExtension(extForTicket)
    let shouldTryStreamTicket =
      !normalizedStorage.isEmpty
      && (normalizedStorage.lowercased() == "local" || !isStrm)
    if shouldTryStreamTicket {
      if let ticketId = try await createStorageStreamTicket(
        storage: normalizedStorage, path: path, fileName: fileName, isAudio: isAudio)
      {
        do {
          var streamed = try await loadManifest(itemId: ticketId, server: nil)
          streamed.fileNameHint = fileName
          return streamed
        } catch MediaPlaybackError.unauthorized {
          throw MediaPlaybackError.unauthorized
        } catch {
          if !isStrm {
            throw MediaPlaybackError.streamingUnsupported
          }
        }
      } else if !isStrm {
        throw MediaPlaybackError.streamingUnsupported
      }
    } else if !isStrm {
      throw MediaPlaybackError.streamingUnsupported
    }

    let url = endpoint(["api", "v1", "storage", "download"])
    let ext = (fileName as NSString).pathExtension
    let payload: [String: String] = [
      "storage": storage,
      "type": "file",
      "path": path,
      "name": fileName,
      "extension": ext,
    ]
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: address)
    request.httpBody = try JSONEncoder().encode(payload)
    let strmData: Data
    do {
      let fetched = try await BoundedHTTPTransfer.fetch(
        session: session,
        request: request,
        refuseRedirects: false
      ) { http in
        if http.statusCode == 401 {
          return .reject(MediaPlaybackError.unauthorized)
        }
        if http.statusCode == 403 {
          return .allowPrefix(maxBytes: 4_096)
        }
        guard http.statusCode == 200 else {
          return .reject(MediaPlaybackError.unavailable)
        }
        if http.expectedContentLength > 65_536 {
          return .reject(MediaPlaybackError.unavailable)
        }
        return .allow(maxBytes: 65_536)
      }
      if fetched.response.statusCode == 403 {
        if APIClient.isTokenInvalidForbiddenBody(fetched.data) {
          throw MediaPlaybackError.unauthorized
        }
        throw MediaPlaybackError.unavailable
      }
      strmData = fetched.data
    } catch let error as MediaPlaybackError {
      throw error
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw MediaPlaybackError.unavailable
    }
    guard let spec = PlayableMediaFormat.parseStrmData(strmData, fallbackFileName: fileName) else {
      throw MediaPlaybackError.unavailable
    }
    let cleanTitle = (fileName as NSString).deletingPathExtension
    return MediaPlaybackManifest(
      itemId: "file:\(storage):\(path)",
      server: nil,
      title: cleanTitle.isEmpty ? fileName : cleanTitle,
      contentUrl: spec.url,
      strmUrl: spec.url,
      customHeaders: spec.headers,
      mediaType: spec.kind.rawValue,
      artist: nil,
      album: nil,
      subtitles: [],
      lyricsUrl: nil
    )
  }

  /// 为同源播放流提供实例认证头，外部来源仅使用各自的请求头。
  func makeEngineSource(
    url: URL,
    customHeaders: [String: String] = [:],
    manifest: MediaPlaybackManifest? = nil
  ) throws -> EngineMediaSource {
    if url.isFileURL {
      return EngineMediaSource(
        url: url, bluRayPlaylistID: manifest?.bluRayPlaylistID,
        bluRayDurationMs: manifest?.bluRayPlaylistID == nil ? nil : manifest?.durationMs)
    }
    guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
      throw MediaPlaybackError.unavailable
    }
    guard address.contains(url) else {
      return EngineMediaSource(
        url: url, headers: customHeaders, isoImage: manifest?.isISOImage == true,
        probeDisc: manifest?.isStreamPointer == true)
    }
    guard let cookie = resourceCookie else {
      throw MediaPlaybackError.unavailable
    }
    let baseCookie = "\(cookie.name)=\(cookie.value)"
    var headers: [String: String] = [
      "Cookie": CloudflareAccessCredentialRegistry.shared.mergedCookieHeader(
        existing: baseCookie, for: address) ?? baseCookie,
      "Authorization": "Bearer \(accessToken)",
    ]
    if let token = CloudflareAccessCredentialRegistry.shared.accessToken(for: address) {
      headers["cf-access-token"] = token
    }
    for (key, value) in customHeaders
    where !headers.keys.contains(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) {
      headers[key] = value
    }
    return EngineMediaSource(
      url: url, headers: headers, isoImage: manifest?.isISOImage == true,
      probeDisc: manifest?.isStreamPointer == true)
  }

  /// 返回当前实例下指定路径片段对应的 API URL。
  private func endpoint(_ components: [String], queryItems: [URLQueryItem] = []) -> URL {
    let url = components.reduce(address.url) { $0.appending(path: $1) }
    return url.appending(queryItems: queryItems)
  }

  /// 校验媒体地址同源且精确对应所选条目的流接口。
  private func isTrustedMediaURL(
    _ url: URL, itemId: String, server: String?, mediaSourceId: String? = nil
  ) -> Bool {
    guard address.contains(url), url.user == nil, url.password == nil, url.fragment == nil,
      url.path == endpoint(["api", "v1", "mediaserver", "stream"]).path
    else { return false }
    return PlaybackResourceQuery.matches(
      url, itemID: itemId, server: server, mediaSourceID: mediaSourceId, subtitle: false)
  }

  /// 校验字幕地址同源且位于当前条目的字幕接口路径下。
  private func isTrustedSubtitleURL(_ url: URL, itemId: String, server: String?) -> Bool {
    guard address.contains(url), url.user == nil, url.password == nil, url.fragment == nil,
      url.path == endpoint(["api", "v1", "mediaserver", "stream-subtitle"]).path
    else { return false }
    return PlaybackResourceQuery.matches(
      url, itemID: itemId, server: server, mediaSourceID: selectedMediaSourceID, subtitle: true)
  }

  /// 校验歌词地址同源且只指向当前条目的 LRC 歌词路由。
  private func isTrustedLyricsURL(_ url: URL, itemId: String, server: String?) -> Bool {
    guard address.contains(url), url.user == nil, url.password == nil, url.fragment == nil,
      url.path == endpoint(["api", "v1", "mediaserver", "stream-lyrics"]).path,
      let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    else { return false }
    let allowedNames: Set<String> = ["itemid", "server"]
    guard queryItems.allSatisfy({ allowedNames.contains($0.name) }),
      Set(queryItems.map(\.name)).count == queryItems.count,
      queryItems.first(where: { $0.name == "itemid" })?.value == itemId,
      server == nil || queryItems.first(where: { $0.name == "server" })?.value == server
    else { return false }
    return true
  }

  /// 封面只能经当前实例图片代理或全局图片缓存端点；源站访问和 DNS 安全校验由后端负责。
  private func isTrustedArtworkURL(_ url: URL) -> Bool {
    guard address.contains(url), url.user == nil, url.password == nil, url.fragment == nil,
      let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
      Set(queryItems.map(\.name)).count == queryItems.count
    else { return false }
    if url.path == endpoint(["api", "v1", "system", "cache", "image"]).path {
      guard queryItems.count == 1,
        let sourceValue = queryItems.first(where: { $0.name == "url" })?.value,
        let source = URL(string: sourceValue),
        ["http", "https"].contains(source.scheme?.lowercased() ?? ""),
        source.host != nil, source.user == nil, source.password == nil, source.fragment == nil
      else { return false }
      return true
    }
    let allowedProxyPaths: Set<String> = [
      endpoint(["api", "v1", "system", "img", "0"]).path,
      endpoint(["api", "v1", "system", "img", "1"]).path,
    ]
    guard allowedProxyPaths.contains(url.path),
      (1...5).contains(queryItems.count),
      queryItems.allSatisfy({
        ["imgurl", "cache", "use_cookies", "maxWidth", "quality"].contains($0.name)
      }),
      let sourceValue = queryItems.first(where: { $0.name == "imgurl" })?.value,
      let source = URL(string: sourceValue),
      ["http", "https"].contains(source.scheme?.lowercased() ?? ""),
      source.host != nil, source.user == nil, source.password == nil, source.fragment == nil
    else { return false }
    return true
  }
}

/// 网络错误使用固定文案，不回显 URL、令牌、云盘地址或服务器响应正文。
enum MediaPlaybackError: LocalizedError {
  case unavailable
  case unauthorized
  case streamingUnsupported
  case subtitleUnavailable
  case lyricsUnavailable
  case artworkUnavailable

  /// 返回不包含认证信息和上游来源的操作提示。
  var errorDescription: String? {
    switch self {
    case .unavailable: L10n.text("无法读取播放信息，请确认影片仍在媒体库中并检查后台连接。")
    case .unauthorized: L10n.text("登录已过期，请重新登录。")
    case .streamingUnsupported:
      L10n.text("当前存储或后端版本暂不支持在线流式播放，请升级 MoviePilot 后端或检查存储配置。")
    case .subtitleUnavailable: L10n.text("字幕读取失败，请选择其他字幕或检查后台连接。")
    case .lyricsUnavailable: L10n.text("无法读取本地歌词。")
    case .artworkUnavailable: L10n.text("无法读取专辑封面。")
    }
  }
}

/// 托管来自系统文件菜单的安全作用域文件租约，确保播放器解码停止后且至多一次释放权限。
final class SecurityScopedResourceLease: @unchecked Sendable {
  private struct State {
    var active: Bool
  }

  private let url: URL
  private let state: OSAllocatedUnfairLock<State>

  /// 立即申请安全作用域访问权限；非安全作用域文件（如 Inbox 副本）也能安全构造为空租约。
  init(url: URL) {
    self.url = url
    let granted = url.isFileURL ? url.startAccessingSecurityScopedResource() : false
    self.state = OSAllocatedUnfairLock(initialState: State(active: granted))
  }

  /// 幂等释放安全作用域；可在后台解码停止完成后安全调用。
  func release() {
    let shouldStop = state.withLock { state -> Bool in
      guard state.active else { return false }
      state.active = false
      return true
    }
    if shouldStop {
      url.stopAccessingSecurityScopedResource()
    }
  }

  deinit {
    release()
  }
}

/// 在后台串行处理播放器的系统音频会话，避免旧播放器的异步释放打断新会话。
private final class MediaPlaybackAudioSessions: @unchecked Sendable {
  static let shared = MediaPlaybackAudioSessions()

  private let queue = DispatchQueue(
    label: "com.moviepilot.playback.audio-session", qos: .userInitiated)
  // 仅在 queue 中修改，系统激活与注销按同一顺序执行。
  private var owners: Set<UUID> = []

  /// 起播时先配置模式，中断恢复时沿用现有模式。系统完成后再回主线程。
  func activate(
    owner: UUID,
    mode: AVAudioSession.Mode? = nil,
    completion: @escaping @MainActor @Sendable (Bool) -> Void
  ) {
    queue.async {
      let session = AVAudioSession.sharedInstance()
      let activated: Bool
      do {
        // `.playback` 自带隔空播放支持，`.allowAirPlay` 仅适用于 `.playAndRecord`。
        if let mode { try session.setCategory(.playback, mode: mode, options: []) }
        try session.setActive(true)
        self.owners.insert(owner)
        activated = true
      } catch {
        activated = false
      }
      DispatchQueue.main.async { completion(activated) }
    }
  }

  /// 解码器已释放后注销其会话，只有最后一个播放器关闭时才停用系统会话。
  func release(owner: UUID) {
    queue.async {
      guard self.owners.remove(owner) != nil, self.owners.isEmpty else { return }
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }
}

/// 以原生 UIKit 控件呈现视频与音乐，管理片源、播放队列和系统播控。
@MainActor
final class MediaPlaybackViewController: UIViewController, UIGestureRecognizerDelegate,
  UIDocumentPickerDelegate
{
  /// 非实例绑定播放（本地音视频文件与外部直链流）的固定本地进度命名空间。
  static let externalPlaybackNamespace = UUID(
    uuidString: "A7B56C10-5E6F-4C8B-9F72-3F2189D7C001")!
  /// 专用串行后台释放队列，彻底避免底层解码器停止与渲染线程在主线程互相死锁。
  private static let teardownQueue = DispatchQueue(
    label: "com.moviepilot.playback.teardown", qos: .userInitiated)

  private var manifest: MediaPlaybackManifest
  private let client: MediaPlaybackClient?
  private let instanceId: UUID
  private var itemId: String
  private var displayTitle: String
  private var artworkURL: URL?
  private let initialArtwork: UIImage?
  private let deleteContentFileOnClose: Bool
  private let securityScopeLease: SecurityScopedResourceLease?
  private let subtitleLeases: [SecurityScopedResourceLease]
  /// 当前播放是否绑定 MoviePilot 服务会话；本地文件与外部直链不随服务切换或登出而中断。
  let isSessionBound: Bool
  private var queue: [MediaPlaybackQueueItem]
  private var queueIndex: Int
  private var infoHost: UIHostingController<PlaybackInfoView>?
  private var infoSampling: Task<Void, Never>?
  private var infoTimeout: Task<Void, Never>?
  private var splashScheduled = false
  private var infoOptions: PlaybackInfoOptions {
    PlaybackInfoOptions(UserDefaults.standard.string(forKey: PlaybackInfoOptions.storageKey) ?? "")
  }
  private var engine: AetherPlaybackEngine?
  private weak var backgroundVideoEngine: AetherPlaybackEngine?
  private var currentLoadedSource: EngineMediaSource?
  private var currentEngineFailed = false

  // MARK: - Video Surfaces & Overlays
  private let videoView = UIView()
  private let danmakuOverlay = DanmakuOverlayView()
  private let topScrimView = UIView()
  private let bottomScrimView = UIView()
  private let topScrimLayer = CAGradientLayer()
  private let bottomScrimLayer = CAGradientLayer()
  private let seekHudLabel = UILabel()
  private let danmakuPrefs = DanmakuPreferencesStore.shared
  private var danmakuRepository: DanmakuRepository?
  private var danmakuTask: Task<Void, Never>?
  private var danmakuRawJSON: String?
  private var danmakuShiftMs: Int = 0
  private var danmakuMatch: DanmakuMatchResponseDTO?
  private var danmakuMatchedCount: Int = 0
  /// 章节缩略图内存缓存，避免重复打开面板时重复请求同源图片。
  private let chapterImageCache = NSCache<NSURL, UIImage>()

  // MARK: - Music Surfaces & Stages
  private let musicAmbientGradient = CAGradientLayer()
  private let musicBackdropImageView = UIImageView()
  private let musicBackdropBlur = UIVisualEffectView(
    effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
  private let musicBackdropShade = UIView()
  private let musicGrabber = UIView()
  private let musicStage = UIView()
  private let musicCoverStage = UIView()
  private let musicArtworkShadowView = UIView()
  private let musicArtwork = UIImageView()
  private let musicArtworkPlaceholder = UIImageView(image: UIImage(systemName: "music.note"))
  private let musicTitleLabel = UILabel()
  private let musicArtistLabel = UILabel()
  private let musicAlbumLabel = UILabel()
  private let musicLyricPreviewButton = UIButton(type: .system)

  private let musicLyricsStage = UIView()
  private let musicMiniHeader = UIButton(type: .custom)
  private let musicMiniArtwork = UIImageView()
  private let musicMiniTitleLabel = UILabel()
  private let musicMiniSubtitleLabel = UILabel()
  private let lyricsContainer = UIView()
  private let lyricsFadeMask = CAGradientLayer()
  private let lyricsScroll = UIScrollView()
  private let lyricsStack = UIStackView()

  // MARK: - Shared Controls
  private let controls = UIView()
  private let transport = UIStackView()
  private let topBar = UIStackView()
  private let videoControlsStack = UIStackView()
  private let videoToolsSpacer = UIView()
  private let orientationButton = UIButton(type: .system)
  private let aspectButton = UIButton(type: .system)
  private let audioTrackButton = UIButton(type: .system)
  private let subtitleTrackButton = UIButton(type: .system)
  private let pictureInPictureButton = UIButton(type: .system)
  /// 播放器初始化完成前隐藏的顶部辅助操作。
  private var videoTopActionsStack: UIStackView?
  /// 仅在横屏时外露的顶部快捷按钮容器（竖屏统一折叠进右上角更多菜单）。
  private var videoLandscapeOnlyTopControls: [UIView] = []
  private weak var videoAirPlayPicker: AVRoutePickerView?
  /// 首帧尚未就绪或正在切核时只展示返回、标题与加载动画。
  private var videoReadyForControls = false
  /// 视频进入播放态但迟迟未出首帧时的时钟起点，用于 1.8 秒后触发软解兜底。
  private var playingWithoutFrameBaselineMs: Int?
  private var videoControlsLeadingConstraint: NSLayoutConstraint?
  private var videoLayoutIsCompact: Bool?
  private var videoTopBarIsLandscape: Bool?
  private var manualOrientation: UIInterfaceOrientationMask?
  private var lockedOrientation: UIInterfaceOrientationMask?
  /// 记录进入播放器前的窗口方向，退出时恢复主界面原来的方向。
  private var entryInterfaceOrientation: UIInterfaceOrientation = .portrait
  /// 保留播放器所在场景，即使关闭动画先让控制器脱离窗口也能请求恢复方向。
  private weak var playbackWindowScene: UIWindowScene?
  /// 标记本次播放是否使用过手动横竖屏切换。
  private var didRequestManualOrientation = false
  /// 标记是否已执行过视频开播自动横屏。
  private var didApplyInitialVideoOrientation = false
  private let elapsedLabel = UILabel()
  private let durationLabel = UILabel()
  private let loading = UIActivityIndicatorView(style: .large)
  private let titleLabel = UILabel()
  private let playButton = UIButton(type: .system)
  private let skipBackButton = UIButton(type: .system)
  private let skipForwardButton = UIButton(type: .system)

  // Video toolbar & utility buttons
  private let videoMoreButton = UIButton(type: .system)
  private let lockTopButton = UIButton(type: .system)
  private let episodeListButton = UIButton(type: .system)
  private let prevEpisodeButton = UIButton(type: .system)
  private let nextEpisodeButton = UIButton(type: .system)
  private weak var playbackMenuButton: UIButton?

  // Auto-play-next glass countdown card (video episode queue)
  private let upNextOverlay = UIVisualEffectView(
    effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
  private let upNextHeaderLabel = UILabel()
  private let upNextTitleLabel = UILabel()
  private let upNextCountdownLabel = UILabel()
  private let upNextPlayButton = UIButton(type: .system)
  private let upNextCancelButton = UIButton(type: .system)
  private var upNextTask: Task<Void, Never>?
  private var upNextDismissedForCurrentItem = false

  // Track preference & progress reporting state
  private var trackMemory: PlaybackTrackMemory?
  private var edition: PlaybackEdition?
  private var pickedAudio = false
  private var pickedSubtitle = false
  private var discSelection = PlaybackDiscSelection()
  private var playingExtra: Bool { discSelection.isExtra }
  private var previewTask: Task<Void, Never>?
  private let previewImage = UIImageView()
  private let skipButton = UIButton(type: .system)
  private var skipWindow: PlaybackSkipWindow?
  private var pendingTrackSelection: MediaPlaybackTrackSelection?
  private var appliedAudioSelection = false
  private var appliedSubtitleSelection = false
  private var appliedDefaultRate = false
  private var activeExternalSubtitleID: String?
  private var lastObservedPositionMs = 0
  private var lastObservedDurationMs = 0
  private var hasPlayedCurrentItem = false
  private var userPausedPlayback = false
  private var didFallbackFromStrmDirect = false
  private var quality: EmbyQuality = .original
  private var qualityTask: Task<Void, Never>?
  private var qualityProxy: LoopbackAuthProxy?
  private var directSource: EngineMediaSource?
  private var qualityNotice: String?
  private var qualityGeneration = 0
  private var activeRoute: PlaybackRouteCandidate?
  private var remainingFallbackRoutes: [PlaybackRouteCandidate] = []
  private var routeFallbackTask: Task<Void, Never>?
  private var syncState = PlaybackSyncState()

  // Music utility bar buttons
  private let lyricsToggleButton = UIButton(type: .system)
  private let musicQueueButton = UIButton(type: .system)
  private let shuffleButton = UIButton(type: .system)
  private let repeatModeButton = UIButton(type: .system)

  /// 音乐全屏播放器的循环模式。
  private enum AudioRepeatMode: Int {
    case off = 0
    case all = 1
    case one = 2

    /// 依次在顺序播放、列表循环与单曲循环之间切换。
    var next: AudioRepeatMode {
      switch self {
      case .off: .all
      case .all: .one
      case .one: .off
      }
    }

    /// 对应系统图标名称。
    var symbolName: String {
      switch self {
      case .off, .all: "repeat"
      case .one: "repeat.1"
      }
    }

    /// 本地化模式名称。
    var localizedTitle: String {
      switch self {
      case .off: L10n.text("顺序播放")
      case .all: L10n.text("列表循环")
      case .one: L10n.text("单曲循环")
      }
    }
  }

  /// 视频全屏滑动手势的方向锁定模式。
  private enum VideoPanGestureMode {
    case none
    case seek
    case brightness
    case volume
  }

  private var audioRepeatMode: AudioRepeatMode =
    AudioRepeatMode(rawValue: UserDefaults.standard.integer(forKey: "nativeV2.audio.repeatMode"))
    ?? .off
  private var isAudioShuffleEnabled: Bool = UserDefaults.standard.bool(
    forKey: "nativeV2.audio.shuffle")
  private var audioShuffleHistory: [Int] = []

  // Video pan gesture & system volume/brightness control
  private var videoPanGesture: UIPanGestureRecognizer?
  private var videoPanMode: VideoPanGestureMode = .none
  private var videoPanStartLocation: CGPoint = .zero
  private var videoPanStartPositionMs = 0
  private var videoPanPreviewTargetMs: Int?
  private var videoPanStartBrightness: CGFloat = 0.5
  private var videoPanStartVolume: Float = 0.5
  private lazy var hiddenVolumeView: MPVolumeView = {
    let volumeView = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
    volumeView.alpha = 0.01
    volumeView.isUserInteractionEnabled = false
    return volumeView
  }()

  // Non-blocking resume capsule banner
  private let resumeBannerView = UIVisualEffectView(
    effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
  private let resumeBannerLabel = UILabel()
  private let resumeBannerRestartButton = UIButton(type: .system)
  private var resumeBannerTask: Task<Void, Never>?

  // Dynamic subtitle scale & locally imported subtitles
  private var currentSubtitleScale: Double = max(
    0.75, min(1.5, PlaybackEnginePreferences.subtitleScale))
  private var importedLocalSubtitles: [MediaPlaybackSubtitle] = []

  private let positionSlider = ChapterPositionSlider()

  // MARK: - Responsive Audio & Video Layout Constraints
  /// 音乐舞台响应式布局的缓存签名，避免相同窗口尺寸重复更新约束。
  private struct AudioLayoutSignature: Equatable {
    let isCompactLandscape: Bool
    let showsLyrics: Bool
  }

  private let audioLeftColumnGuide = UILayoutGuide()
  private let audioRightColumnGuide = UILayoutGuide()
  private var audioPortraitConstraints: [NSLayoutConstraint] = []
  private var audioCompactLandscapeBaseConstraints: [NSLayoutConstraint] = []
  private var audioCompactLandscapeCoverConstraints: [NSLayoutConstraint] = []
  private var audioCompactLandscapeLyricsConstraints: [NSLayoutConstraint] = []
  private var audioTopBarTopConstraint: NSLayoutConstraint?
  private var positionSliderHeightConstraint: NSLayoutConstraint?
  private var audioControlsRootStack: UIStackView?
  private var audioMetadataStack: UIStackView?
  private var artworkContainerTopConstraint: NSLayoutConstraint?
  private var artworkContainerBottomConstraint: NSLayoutConstraint?
  private var metadataBottomConstraint: NSLayoutConstraint?
  private var audioPlaySizeConstraints: [NSLayoutConstraint] = []
  private var audioSkipSizeConstraints: [NSLayoutConstraint] = []
  private var audioUtilitySizeConstraints: [NSLayoutConstraint] = []
  private var lyricsStackTopConstraint: NSLayoutConstraint?
  private var lyricsStackBottomConstraint: NSLayoutConstraint?
  private var activeAudioLayoutSignature: AudioLayoutSignature?

  // MARK: - State
  private var pictureInPictureAvailable = false
  private var isLocked = false
  private var isLongPressBoosting = false
  private var isAspectFill = UserDefaults.standard.bool(forKey: "nativeV2.playback.aspectFill")
  private var isMinimizedAudio = false
  private var showRemainingTime = false
  private var showsFullLyrics = false
  private let audioSessionOwner = UUID()
  private var pendingAudioResume: UUID?
  private var idleTimerClaimedByPlayback = false
  private var currentPlaybackRate: Float = {
    let saved = UserDefaults.standard.double(forKey: "nativeV2.playback.defaultRate")
    return saved > 0 ? Float(saved) : 1.0
  }()
  private var lastKnownProgress: Double = 0
  private var currentMiniArtworkImage: UIImage?
  var onAudioMiniStateChanged: ((NativeMiniMusicState) -> Void)?
  var isAudioMiniMode: Bool { isAudioPlayback && isMinimizedAudio }
  private let onMinimize: (MediaPlaybackViewController) -> Void
  private let onExpand: (MediaPlaybackViewController, @escaping (Bool) -> Void) -> Void
  private let onClosePlayback: (MediaPlaybackViewController) -> Void
  private var updateTimer: Timer?
  private var hideControlsTask: Task<Void, Never>?
  /// 解锁图标独立计时，避免暂停播放时的控制栏刷新取消其隐藏任务。
  private var hideLockedButtonTask: Task<Void, Never>?
  private var seekHudTask: Task<Void, Never>?
  private var subtitleTask: Task<Void, Never>?
  private var lyricsTask: Task<Void, Never>?
  private var artworkTask: Task<Void, Never>?
  private var embeddedMetadataTask: Task<Void, Never>?
  private var availableMediaSources: [MediaServerSourceDTO] = []
  private var mediaSourcesLoadTask: Task<Void, Never>?
  private var sourceSwitchTask: Task<Void, Never>?
  private var sourceSwitchGeneration = 0
  private var trackSwitchTask: Task<Void, Never>?
  private var nowPlayingArtwork: MPMediaItemArtwork?
  private var subtitleFiles: [URL] = []
  private var activeSubtitleFile: URL?
  private var downloadedSubtitleCache: [String: URL] = [:]
  private var loadingExternalSubtitleID: String?
  private var failedExternalSubtitleIDs: Set<String> = []
  private var lyricCues: [MediaPlaybackLyricCue] = []
  private var hasPlainLyrics = false
  private var lyricButtons: [UIButton] = []
  private var activeLyricIndex: Int?
  private var savedProgress: Int?
  /// 从继续观看入口进入时直接恢复有效续播点。
  private let resumeAutomatically: Bool
  /// 从「从头播放」入口进入时强制以 `00:00:00` 起播，不恢复断点也不弹出续播提示条。
  private let startFromBeginning: Bool
  /// 当前条目首次加载及起播失败换路由时共同使用的断点。
  private var initialPlaybackPositionMs = 0
  private var resumeDecisionPending = false
  private var interruption = PlaybackInterruptionState()
  private var resumePromptShown = false
  private var isScrubbing = false
  private var controlsVisible = true
  private var playbackDidAppear = false
  private var closed = false
  private var lastArtworkScalePlaying: Bool?

  /// 系统画中画按当前活动引擎自动绑定 `AVPlayerLayer` 或采样缓冲层；只有进入成功后才让调度器最小化全屏容器。
  private lazy var pictureInPicture = MediaPictureInPictureController(
    onStart: { [weak self] in
      guard let self, !self.closed else { return }
      self.danmakuOverlay.setPictureInPictureActive(true)
      self.hideControlsTask?.cancel()
      self.onMinimize(self)
    },
    onRestore: { [weak self] completion in
      guard let self, !self.closed else {
        completion(false)
        return
      }
      self.danmakuOverlay.setPictureInPictureActive(false)
      self.onExpand(self, completion)
    },
    onSetPlaying: { [weak self] playing in
      guard let self, !self.closed else { return }
      _ = playing ? self.remotePlay() : self.remotePause()
    },
    onStop: { [weak self] restored in
      guard let self, !self.closed else { return }
      self.danmakuOverlay.setPictureInPictureActive(false)
      if restored { self.showControls() } else { self.closeFromShell() }
    },
    onAvailability: { [weak self] available in
      self?.updatePictureInPictureAvailability(available)
    },
    onFailure: { [weak self] in
      self?.showError(L10n.text("暂时无法开启画中画，请等待视频开始播放后重试。"))
    })

  /// 供全局音乐策略关闭时识别并停止服务绑定的音频播放器。
  var isMusicPlayback: Bool { isAudioPlayback }

  /// 清单显式声明音频时展示音乐播放器；兼容旧服务响应仍按视频处理。
  private var isAudioPlayback: Bool { manifest.mediaType == "audio" }

  /// 建立单条目、队列或独立本地/外部流播放器，进度按服务实例和媒体条目隔离在本机保存。
  init(
    manifest: MediaPlaybackManifest,
    client: MediaPlaybackClient?,
    instanceId: UUID,
    itemId: String,
    displayTitle: String,
    artworkURL: URL? = nil,
    initialArtwork: UIImage? = nil,
    queue: [MediaPlaybackQueueItem] = [],
    queueIndex: Int = 0,
    initialTrackSelection: MediaPlaybackTrackSelection? = nil,
    resumeAutomatically: Bool = false,
    startFromBeginning: Bool = false,
    deleteContentFileOnClose: Bool = false,
    securityScopeLease: SecurityScopedResourceLease? = nil,
    subtitleLeases: [SecurityScopedResourceLease] = [],
    onMinimize: @escaping (MediaPlaybackViewController) -> Void,
    onExpand: @escaping (MediaPlaybackViewController, @escaping (Bool) -> Void) -> Void,
    onClosePlayback: @escaping (MediaPlaybackViewController) -> Void
  ) {
    self.manifest = manifest
    self.client = client
    self.isSessionBound = client != nil
    self.instanceId = instanceId
    self.itemId = itemId
    self.displayTitle = displayTitle
    self.syncState = PlaybackSyncState(
      playSessionId: manifest.playSessionId ?? UUID().uuidString.lowercased()
    )
    self.artworkURL = artworkURL
    self.initialArtwork = initialArtwork
    self.deleteContentFileOnClose = deleteContentFileOnClose
    self.securityScopeLease = securityScopeLease
    self.subtitleLeases = subtitleLeases
    self.queue = queue
    self.queueIndex = queue.indices.contains(queueIndex) ? queueIndex : 0
    self.pendingTrackSelection = initialTrackSelection
    self.edition = initialTrackSelection?.edition
    self.resumeAutomatically = resumeAutomatically
    self.startFromBeginning = startFromBeginning
    self.onMinimize = onMinimize
    self.onExpand = onExpand
    self.onClosePlayback = onClosePlayback
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
  }

  /// 播放器只由原生控制器创建，不支持 storyboard 解码。
  required init?(coder: NSCoder) {
    fatalError("Use init(manifest:client:instanceId:itemId:displayTitle:)")
  }

  /// 先显示可关闭的原生界面，并在后台激活系统音频会话。
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    showRemainingTime = isAudioPlayback
    configureViews()
    observeAudioSession()
    let owner = audioSessionOwner
    MediaPlaybackAudioSessions.shared.activate(
      owner: owner, mode: isAudioPlayback ? .default : .moviePlayback
    ) { [weak self] activated in
      guard let self, !self.closed else {
        MediaPlaybackAudioSessions.shared.release(owner: owner)
        return
      }
      if !activated {
        self.showError(L10n.text("无法启动系统音频会话，请检查设备声音设置。"))
      }
      self.startPlayback()
    }
  }

  private var playbackControl: LocalPlaybackControl?

  /// 初次播放与切集使用相同的撤销路径，同时关闭画中画、解码器和路由重试。
  private func bindPlaybackControl() -> Bool {
    playbackControl?.close()
    playbackControl = nil
    guard let lease = manifest.playbackLease else { return true }
    guard let client, let id = manifest.playSessionId, !id.isEmpty else {
      closeFromShell()
      return false
    }
    let control = client.control(
      id,
      position: { [weak self] in
        self?.engine?.currentTimeMs ?? 0
      }, terminate: { [weak self] _ in self?.closeFromShell() })
    playbackControl = control
    return control.start(lease)
  }

  /// 音频会话初次激活返回后，在主线程创建播放内核与控件。
  private func startPlayback() {
    guard !closed, bindPlaybackControl() else { return }
    if !isAudioPlayback, let memory = client?.makeTrackMemory() {
      trackMemory = memory
      if let selection = pendingTrackSelection {
        if selection.manualAudio {
          memory.remember(
            .init(code: selection.audioLanguage, label: selection.audioDisplayTitle ?? ""),
            audio: true)
        }
        if selection.manualSubtitle {
          memory.remember(
            selection.subtitleDisabled
              ? nil
              : .init(
                code: selection.subtitleLanguage, label: selection.subtitleDisplayTitle ?? "",
                forced: selection.subtitleForced),
            audio: false)
        }
      }
      Task { [weak self] in
        let original = memory.preference
        await memory.refresh()
        guard let self, !self.closed, self.trackMemory === memory, original != memory.preference
        else { return }
        if !self.pickedAudio && self.pendingTrackSelection?.manualAudio != true {
          self.appliedAudioSelection = false
        }
        if !self.pickedSubtitle && self.pendingTrackSelection?.manualSubtitle != true {
          self.appliedSubtitleSelection = false
        }
        self.applyTrackPreferencesIfReady()
      }
    }
    let pausedWhileOpening = userPausedPlayback
    let configured = configurePlayer()
    userPausedPlayback = pausedWhileOpening
    guard configured else { return }
    configureRemoteCommands()
    configureAppLifecycleObservers()
    if let client {
      PlaybackProgressReporter.shared.flushPendingStops(using: client)
    }
    updateTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshPlaybackState() }
    }
    if !interruption.isInterrupted && !userPausedPlayback && pendingAudioResume == nil {
      engine?.play()
      if !isAudioPlayback { updateIdleTimerDisabled(true) }
    }
    if isAudioPlayback {
      if #available(iOS 17.0, *) {
        registerForTraitChanges([UITraitVerticalSizeClass.self, UITraitHorizontalSizeClass.self]) {
          (self: Self, _) in
          self.updateAudioLayoutForViewportIfNeeded(animated: false)
        }
      }
      if let initialArtwork {
        applyResolvedArtwork(initialArtwork, animated: false)
      }
      loadLyrics()
      loadArtwork()
      loadEmbeddedAudioMetadata()
    } else {
      danmakuRepository = client?.makeDanmakuRepository()
      danmakuOverlay.applyPreferences(danmakuPrefs)
      updateDanmakuControlsVisibility()
      loadDanmakuForCurrentItem()
      refreshAvailableMediaSources()
    }
  }

  /// 旋转只改变画布。等 UIKit 完成转场，再核对原会话和用户最新的播放意图。
  override func viewWillTransition(
    to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator
  ) {
    super.viewWillTransition(to: size, with: coordinator)
    guard !isAudioPlayback, !closed, !pictureInPicture.keepsPlaybackAlive,
      let engine, engine.wantsPlayback
    else { return }
    coordinator.animate(alongsideTransition: nil) { [weak self, weak engine] _ in
      guard let self, let engine else { return }
      self.reconcileVisibleVideo(engine)
    }
  }

  /// 只修复当前前台画面。会话授权、用户暂停和系统中断都优先于恢复播放。
  private func reconcileVisibleVideo(_ video: AetherPlaybackEngine) {
    guard !closed, engine === video, !isBeingDismissed, !pictureInPicture.keepsPlaybackAlive,
      viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive,
      playbackControl?.validate() != false
    else { return }
    if video.needsVideoRestore {
      playingWithoutFrameBaselineMs = nil
      loading.startAnimating()
      video.restoreVideoIfNeeded()
    } else if !userPausedPlayback, !resumeDecisionPending, !interruption.isInterrupted,
      pendingAudioResume == nil
    {
      video.resumeVideoAfterTransition()
    }
  }

  /// 横竖屏与窗口尺寸变化时在布局前切换紧凑横屏双栏或竖屏单栏音频约束，避免任何瞬态约束冲突。
  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    if isAudioPlayback {
      updateAudioLayoutForViewportIfNeeded(animated: false)
    } else {
      updateVideoControlsLayout()
    }
  }

  /// 同步渐变遮罩、背景渐变、歌词羽化蒙版与横屏锁屏按钮可见性。
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    if isAudioPlayback {
      musicAmbientGradient.frame = view.bounds
      lyricsFadeMask.frame = lyricsContainer.bounds
    } else {
      topScrimLayer.frame = topScrimView.bounds
      bottomScrimLayer.frame = bottomScrimView.bounds
      if isAspectFill { applyAspectMode() }
      updateLockButtonVisibilityForOrientation()
    }
  }

  /// 恢复全屏后重新启用视频控制栏自动隐藏；手机端进入视频默认切至横屏（无视系统方向锁），需要竖屏可点转向切回。
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if playbackWindowScene == nil, let scene = view.window?.windowScene {
      playbackWindowScene = scene
      entryInterfaceOrientation = scene.interfaceOrientation
    }
    playbackDidAppear = true
    applyInitialVideoLandscapeIfNeeded()
    if !isAudioPlayback {
      updateIdleTimerDisabled(engine?.isPlaying == true)
    }
    offerResumeIfNeeded(duration: max(lastObservedDurationMs, engine?.durationMs ?? 0))
    scheduleControlsHide()
  }

  /// 视频播放期间禁止系统自动锁屏；暂停、退出或进入小窗后恢复系统默认息屏策略。
  private func updateIdleTimerDisabled(_ disabled: Bool) {
    let target = !isAudioPlayback && !closed && disabled
    guard target != idleTimerClaimedByPlayback else { return }
    idleTimerClaimedByPlayback = target
    UIApplication.shared.isIdleTimerDisabled = target
  }

  /// 手机端视频开播默认横屏（即使系统开启方向锁定也可直接进入横屏，退出时自动恢复进入前方向）。
  private func applyInitialVideoLandscapeIfNeeded() {
    guard !isAudioPlayback, !didApplyInitialVideoOrientation, !isLocked else { return }
    didApplyInitialVideoOrientation = true
    guard UIDevice.current.userInterfaceIdiom != .pad,
      let scene = view.window?.windowScene
    else { return }
    let current = scene.interfaceOrientation
    guard current != .landscapeLeft && current != .landscapeRight else { return }
    let target: UIInterfaceOrientationMask =
      UIDevice.current.orientation == .landscapeRight ? .landscapeLeft : .landscapeRight
    didRequestManualOrientation = true
    manualOrientation = target
    setNeedsUpdateOfSupportedInterfaceOrientations()
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { [weak self] _ in
      guard let self else { return }
      self.manualOrientation = nil
      self.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
  }

  /// 视频防误触锁屏时固定当前方向，解锁后恢复手动选择或设备默认方向策略。
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    if isLocked && !isAudioPlayback {
      return lockedOrientation ?? .portrait
    }
    if let manualOrientation, !isAudioPlayback { return manualOrientation }
    return UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
  }

  /// 沉浸播放页始终使用浅色状态栏图标。
  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

  /// 全屏视频隐藏控制栏时一并隐藏状态栏，获得真正影院沉浸感。
  override var prefersStatusBarHidden: Bool { !isAudioPlayback && !controlsVisible }

  /// 全屏视频播放时自动弱化底部 Home 指示条。
  override var prefersHomeIndicatorAutoHidden: Bool { !isAudioPlayback }

  #if compiler(>=6.4)
    /// 全屏影院视频播放在 iPhone Duo 上显式关闭系统竖向侧栏，保持完整宽银幕画面与水平底部控制坞；音乐播放保持系统自动策略。
    @available(iOS 27.1, *)
    override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
      isAudioPlayback ? .automatic : .disabled
    }
  #endif

  /// 只有退出层级才结束会话，旋转或被临时全屏界面覆盖时窗口也可能短暂为空。
  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    updateIdleTimerDisabled(false)
    guard !closed, !pictureInPicture.keepsPlaybackAlive, !isMinimizedAudio,
      isMovingFromParent || isBeingDismissed
        || (view.window == nil && presentingViewController == nil)
    else { return }
    closeFromShell(animated: false)
  }

  // MARK: - View Hierarchy Setup

  /// 创建视频画布或音乐沉浸舞台、顶栏、底部控制坞与交互手势。
  private func configureViews() {
    if isAudioPlayback {
      configureMusicBackdrop()
    } else {
      configureVideoSurfaceAndScrims()
    }

    loading.translatesAutoresizingMaskIntoConstraints = false
    loading.color = .white
    loading.hidesWhenStopped = true
    view.addSubview(loading)
    if isAudioPlayback {
      NSLayoutConstraint.activate([
        loading.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        loading.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 62),
      ])
      loading.style = .medium
    } else {
      NSLayoutConstraint.activate([
        loading.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        loading.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      ])
    }
    loading.startAnimating()

    configureTopBar()
    configureControls()
    updateVideoLoadingChrome()

    if isAudioPlayback {
      configureMusicStage(below: topBar)
      view.bringSubviewToFront(controls)
      view.bringSubviewToFront(topBar)
      updateAudioLayoutForViewportIfNeeded(animated: false)
      let swipeDown = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeDown))
      swipeDown.direction = .down
      swipeDown.delegate = self
      view.addGestureRecognizer(swipeDown)
    } else {
      configureVideoGesturesAndHud()
    }
    configureResumeBanner()
  }

  /// 视频渲染层及上下边缘柔和渐暗遮罩（保障亮画面下的控制可读性）。
  private func configureVideoSurfaceAndScrims() {
    videoView.translatesAutoresizingMaskIntoConstraints = false
    videoView.backgroundColor = .black
    videoView.isUserInteractionEnabled = false
    videoView.accessibilityLabel = L10n.text("视频画面")
    videoView.isAccessibilityElement = true
    view.addSubview(videoView)

    danmakuOverlay.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(danmakuOverlay)

    topScrimView.translatesAutoresizingMaskIntoConstraints = false
    topScrimView.isUserInteractionEnabled = false
    topScrimLayer.colors = [
      UIColor.black.withAlphaComponent(0.72).cgColor,
      UIColor.black.withAlphaComponent(0.24).cgColor,
      UIColor.clear.cgColor,
    ]
    topScrimLayer.locations = [0, 0.65, 1]
    topScrimView.layer.addSublayer(topScrimLayer)
    view.addSubview(topScrimView)

    bottomScrimView.translatesAutoresizingMaskIntoConstraints = false
    bottomScrimView.isUserInteractionEnabled = false
    bottomScrimLayer.colors = [
      UIColor.clear.cgColor,
      UIColor.black.withAlphaComponent(0.32).cgColor,
      UIColor.black.withAlphaComponent(0.80).cgColor,
    ]
    bottomScrimLayer.locations = [0, 0.42, 1]
    bottomScrimView.layer.addSublayer(bottomScrimLayer)
    view.addSubview(bottomScrimView)

    NSLayoutConstraint.activate([
      videoView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      videoView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      videoView.topAnchor.constraint(equalTo: view.topAnchor),
      videoView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

      danmakuOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      danmakuOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      danmakuOverlay.topAnchor.constraint(equalTo: view.topAnchor),
      danmakuOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

      topScrimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      topScrimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      topScrimView.topAnchor.constraint(equalTo: view.topAnchor),
      topScrimView.heightAnchor.constraint(equalToConstant: 132),

      bottomScrimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      bottomScrimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      bottomScrimView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      bottomScrimView.heightAnchor.constraint(equalToConstant: 124),
    ])
  }

  /// 顶栏：返回键、片名/正在播放标题，以及视频画中画/锁屏/更多菜单或音乐队列菜单。
  private func configureTopBar() {
    if isAudioPlayback {
      musicGrabber.translatesAutoresizingMaskIntoConstraints = false
      musicGrabber.backgroundColor = UIColor.white.withAlphaComponent(0.28)
      musicGrabber.layer.cornerRadius = 2.5
      view.addSubview(musicGrabber)
      NSLayoutConstraint.activate([
        musicGrabber.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        musicGrabber.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
        musicGrabber.widthAnchor.constraint(equalToConstant: 38),
        musicGrabber.heightAnchor.constraint(equalToConstant: 5),
      ])
    }

    titleLabel.textColor = .white
    titleLabel.font =
      isAudioPlayback
      ? .systemFont(ofSize: 13, weight: .semibold)
      : .systemFont(ofSize: 17, weight: .semibold)
    titleLabel.numberOfLines = 1
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.textAlignment = isAudioPlayback ? .center : .left
    titleLabel.text =
      isAudioPlayback
      ? ((manifest.album?.isEmpty == false ? manifest.album : nil) ?? L10n.text("正在播放"))
      : displayTitle
    titleLabel.alpha = isAudioPlayback ? 0.78 : 1.0
    titleLabel.layer.shadowColor = UIColor.black.cgColor
    titleLabel.layer.shadowOpacity = isAudioPlayback ? 0 : 0.55
    titleLabel.layer.shadowRadius = 4
    titleLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
    titleLabel.accessibilityIdentifier = "playback-title"

    let closeButton = UIButton(type: .system)
    if isAudioPlayback {
      configureMusicCircleButton(
        closeButton, symbol: "chevron.down", accessibility: L10n.text("收起到迷你播放条"), diameter: 40,
        pointSize: 16, primary: false)
      closeButton.accessibilityIdentifier = "music-playback-close"
      closeButton.addAction(
        UIAction { [weak self] _ in self?.minimizeAudioPlayback() }, for: .touchUpInside)
    } else {
      configureVideoIconDockButton(
        closeButton, symbol: "chevron.left", accessibility: L10n.text("关闭播放器"))
      closeButton.accessibilityIdentifier = "video-playback-close"
      closeButton.addAction(
        UIAction { [weak self] _ in self?.dismissPlayback() }, for: .touchUpInside)
    }

    topBar.axis = .horizontal
    topBar.alignment = .center
    topBar.distribution = .fill
    topBar.spacing = 10
    topBar.translatesAutoresizingMaskIntoConstraints = false

    topBar.addArrangedSubview(fixedSquareControl(closeButton, diameter: isAudioPlayback ? 40 : 42))
    titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
    topBar.addArrangedSubview(titleLabel)

    if isAudioPlayback {
      let moreButton = UIButton(type: .system)
      configureMusicCircleButton(
        moreButton, symbol: "ellipsis", accessibility: L10n.text("更多播放选项"), diameter: 40,
        pointSize: 16, primary: false)
      moreButton.accessibilityIdentifier = "music-playback-more"
      moreButton.showsMenuAsPrimaryAction = true
      playbackMenuButton = moreButton
      moreButton.menu = makeMusicMenu()
      topBar.addArrangedSubview(fixedSquareControl(moreButton, diameter: 40))
    } else {
      let topButtonDiameter: CGFloat = 44
      let topIconPointSize: CGFloat = 17
      configureVideoIconDockButton(
        aspectButton, symbol: aspectSymbolName(), accessibility: L10n.text("铺满屏幕"),
        pointSize: topIconPointSize, weight: .regular)
      aspectButton.accessibilityIdentifier = "video-playback-aspect"
      aspectButton.addAction(
        UIAction { [weak self] _ in self?.toggleAspectMode() }, for: .touchUpInside)
      updateAspectButton()

      let airPlayTopControl = makeVideoAirPlayControl(diameter: topButtonDiameter)
      // 保留隐藏的原生 AVRoutePickerView 在视图层级中，供「更多」菜单触发隔空播放。
      airPlayTopControl.isHidden = true
      airPlayTopControl.alpha = 0
      airPlayTopControl.isUserInteractionEnabled = false
      view.addSubview(airPlayTopControl)

      configureVideoIconDockButton(
        pictureInPictureButton, symbol: "pip.enter", accessibility: L10n.text("小窗播放"),
        pointSize: topIconPointSize, weight: .regular)
      pictureInPictureButton.accessibilityIdentifier = "video-playback-pip"
      pictureInPictureButton.isEnabled = pictureInPictureAvailable
      pictureInPictureButton.addAction(
        UIAction { [weak self] _ in self?.minimizePlayback() }, for: .touchUpInside)

      configureVideoIconDockButton(
        subtitleTrackButton, symbol: "captions.bubble", accessibility: L10n.text("字幕"),
        pointSize: topIconPointSize, weight: .regular)
      subtitleTrackButton.accessibilityIdentifier = "video-playback-subtitles"
      subtitleTrackButton.showsMenuAsPrimaryAction = true
      subtitleTrackButton.menu = makeVideoSubtitleMenu()

      configureVideoIconDockButton(
        audioTrackButton, symbol: "waveform", accessibility: L10n.text("音轨"),
        pointSize: topIconPointSize, weight: .regular)
      audioTrackButton.accessibilityIdentifier = "video-playback-audio"
      audioTrackButton.showsMenuAsPrimaryAction = true
      audioTrackButton.menu = makeVideoAudioMenu()

      configureVideoIconDockButton(
        videoMoreButton, symbol: "ellipsis", accessibility: L10n.text("更多播放选项"),
        pointSize: topIconPointSize, weight: .regular)
      videoMoreButton.accessibilityIdentifier = "video-playback-more"
      videoMoreButton.showsMenuAsPrimaryAction = true
      playbackMenuButton = videoMoreButton
      videoMoreButton.menu = makePlaybackMenu()

      let pipTopContainer = fixedSquareControl(pictureInPictureButton, diameter: topButtonDiameter)
      let subtitleTopContainer = fixedSquareControl(
        subtitleTrackButton, diameter: topButtonDiameter)
      let audioTopContainer = fixedSquareControl(audioTrackButton, diameter: topButtonDiameter)
      videoLandscapeOnlyTopControls = [pipTopContainer, subtitleTopContainer, audioTopContainer]

      let topActionsStack = UIStackView(arrangedSubviews: [
        pipTopContainer,
        subtitleTopContainer,
        audioTopContainer,
        fixedSquareControl(videoMoreButton, diameter: topButtonDiameter),
      ])
      topActionsStack.axis = .horizontal
      topActionsStack.alignment = .center
      topActionsStack.spacing = 8
      topActionsStack.setContentHuggingPriority(.required, for: .horizontal)
      topActionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
      videoTopActionsStack = topActionsStack
      topBar.addArrangedSubview(topActionsStack)
    }

    view.addSubview(topBar)
    let topBarTop = topBar.topAnchor.constraint(
      equalTo: view.safeAreaLayoutGuide.topAnchor, constant: isAudioPlayback ? 18 : 10)
    if isAudioPlayback {
      audioTopBarTopConstraint = topBarTop
    }
    NSLayoutConstraint.activate([
      topBar.leadingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 18),
      topBar.trailingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),
      topBarTop,
    ])
  }

  /// 视频播放器双点快进/快退手势、单点显隐控制栏与独立解锁图标。
  private func configureVideoGesturesAndHud() {
    previewImage.translatesAutoresizingMaskIntoConstraints = false
    previewImage.contentMode = .scaleAspectFit
    previewImage.isHidden = true
    previewImage.layer.cornerRadius = 12
    previewImage.clipsToBounds = true
    view.addSubview(previewImage)
    skipButton.configuration = .filled()
    skipButton.configuration?.baseBackgroundColor = UIColor.black.withAlphaComponent(0.70)
    skipButton.configuration?.baseForegroundColor = .white
    skipButton.configuration?.cornerStyle = .capsule
    skipButton.translatesAutoresizingMaskIntoConstraints = false
    skipButton.isHidden = true
    skipButton.addAction(
      UIAction { [weak self] _ in
        guard let self, let window = self.skipWindow else { return }
        self.engine?.seek(toMs: window.endMs)
        self.skipButton.isHidden = true
      }, for: .touchUpInside)
    view.addSubview(skipButton)
    NSLayoutConstraint.activate([
      previewImage.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      previewImage.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      previewImage.widthAnchor.constraint(equalToConstant: 212),
      previewImage.heightAnchor.constraint(equalToConstant: 120),
      skipButton.trailingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -22),
      skipButton.bottomAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -108),
    ])
    seekHudLabel.translatesAutoresizingMaskIntoConstraints = false
    seekHudLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    seekHudLabel.textColor = .white
    seekHudLabel.textAlignment = .center
    seekHudLabel.backgroundColor = UIColor.black.withAlphaComponent(0.62)
    seekHudLabel.layer.cornerRadius = 18
    seekHudLabel.layer.cornerCurve = .continuous
    seekHudLabel.layer.borderWidth = 0.7
    seekHudLabel.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
    seekHudLabel.clipsToBounds = true
    seekHudLabel.alpha = 0
    seekHudLabel.isUserInteractionEnabled = false
    view.addSubview(seekHudLabel)
    NSLayoutConstraint.activate([
      seekHudLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      seekHudLabel.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 22),
      seekHudLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 112),
      seekHudLabel.heightAnchor.constraint(equalToConstant: 36),
    ])

    // 锁定图标独立于主控制栏，锁定后仍可原位解锁。
    configureVideoIconDockButton(
      lockTopButton, symbol: "lock.open", accessibility: L10n.text("锁定屏幕"), pointSize: 16,
      weight: .light)
    lockTopButton.accessibilityIdentifier = "video-playback-lock"
    lockTopButton.accessibilityValue = L10n.text("未锁定")
    lockTopButton.configurationUpdateHandler = { [weak self] button in
      guard let self, var config = button.configuration else { return }
      config.image = UIImage(systemName: self.isLocked ? "lock.fill" : "lock.open")
      config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
        pointSize: 16, weight: .light)
      config.baseForegroundColor = .white
      button.configuration = config
    }
    lockTopButton.translatesAutoresizingMaskIntoConstraints = false
    lockTopButton.isHidden = true
    lockTopButton.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        self.setLocked(!self.isLocked)
      }, for: .touchUpInside)
    view.addSubview(lockTopButton)
    NSLayoutConstraint.activate([
      lockTopButton.leadingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 18),
      lockTopButton.bottomAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
      lockTopButton.widthAnchor.constraint(equalToConstant: 44),
      lockTopButton.heightAnchor.constraint(equalToConstant: 44),
    ])

    let doubleTap = UITapGestureRecognizer(
      target: self, action: #selector(handleVideoDoubleTap(_:)))
    doubleTap.numberOfTapsRequired = 2
    doubleTap.delegate = self
    view.addGestureRecognizer(doubleTap)

    let singleTap = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
    singleTap.numberOfTapsRequired = 1
    singleTap.delegate = self
    singleTap.cancelsTouchesInView = false
    singleTap.require(toFail: doubleTap)
    view.addGestureRecognizer(singleTap)

    let longPress = UILongPressGestureRecognizer(
      target: self, action: #selector(handleVideoLongPress(_:)))
    longPress.minimumPressDuration = 0.45
    longPress.delegate = self
    view.addGestureRecognizer(longPress)

    let pan = UIPanGestureRecognizer(target: self, action: #selector(handleVideoPan(_:)))
    pan.maximumNumberOfTouches = 1
    pan.delegate = self
    view.addGestureRecognizer(pan)
    videoPanGesture = pan

    if hiddenVolumeView.superview == nil {
      view.addSubview(hiddenVolumeView)
    }
  }

  /// 配置顶部非阻塞续播提示胶囊（6 秒自动淡出，提供 >=44pt 触控热区的「从头开始」按钮）。
  private func configureResumeBanner() {
    resumeBannerView.translatesAutoresizingMaskIntoConstraints = false
    resumeBannerView.layer.cornerRadius = 22
    resumeBannerView.layer.cornerCurve = .continuous
    resumeBannerView.clipsToBounds = true
    resumeBannerView.layer.borderWidth = 0.7
    resumeBannerView.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
    resumeBannerView.alpha = 0
    resumeBannerView.isHidden = true
    resumeBannerView.accessibilityIdentifier = "playback-resume-banner"

    resumeBannerLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
    resumeBannerLabel.textColor = .white
    resumeBannerLabel.numberOfLines = 1
    resumeBannerLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

    var restartConfig = UIButton.Configuration.filled()
    restartConfig.cornerStyle = .capsule
    restartConfig.baseBackgroundColor = UIColor.white.withAlphaComponent(0.18)
    restartConfig.baseForegroundColor = .white
    restartConfig.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
    var titleAttrs = AttributeContainer()
    titleAttrs.font = .systemFont(ofSize: 13, weight: .semibold)
    restartConfig.attributedTitle = AttributedString(L10n.text("从头开始"), attributes: titleAttrs)
    resumeBannerRestartButton.configuration = restartConfig
    resumeBannerRestartButton.accessibilityLabel = L10n.text("从头开始")
    resumeBannerRestartButton.accessibilityIdentifier = "playback-resume-restart"
    resumeBannerRestartButton.translatesAutoresizingMaskIntoConstraints = false
    resumeBannerRestartButton.addAction(
      UIAction { [weak self] _ in self?.restartFromBeginningFromBanner() },
      for: .touchUpInside)

    let row = UIStackView(arrangedSubviews: [resumeBannerLabel, resumeBannerRestartButton])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 10
    row.translatesAutoresizingMaskIntoConstraints = false
    resumeBannerView.contentView.addSubview(row)
    view.addSubview(resumeBannerView)

    NSLayoutConstraint.activate([
      resumeBannerView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      resumeBannerView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 12),
      resumeBannerView.leadingAnchor.constraint(
        greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
      resumeBannerView.trailingAnchor.constraint(
        lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      resumeBannerView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
      row.leadingAnchor.constraint(
        equalTo: resumeBannerView.contentView.leadingAnchor, constant: 14),
      row.trailingAnchor.constraint(
        equalTo: resumeBannerView.contentView.trailingAnchor, constant: -6),
      row.topAnchor.constraint(equalTo: resumeBannerView.contentView.topAnchor, constant: 0),
      row.bottomAnchor.constraint(equalTo: resumeBannerView.contentView.bottomAnchor, constant: 0),
      resumeBannerRestartButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
  }

  /// 底部选集按钮的原生 iOS 实时弹出菜单。
  private func makeVideoQueueMenu() -> UIMenu {
    let dynamicElement = UIDeferredMenuElement.uncached { [weak self] completion in
      guard let self else {
        completion([])
        return
      }
      let items: [UIMenuElement] = self.queue.prefix(50).enumerated().map { index, item in
        let title: String
        if let sub = item.subtitle, !sub.isEmpty {
          title = "\(sub) · \(item.title)"
        } else {
          title = "\(index + 1). \(item.title)"
        }
        return UIAction(
          title: title,
          state: index == self.queueIndex ? .on : .off
        ) { [weak self] _ in
          self?.switchTrack(at: index)
        }
      }
      completion(items)
    }
    return UIMenu(
      title: L10n.text(multipartQueueIndices.isEmpty ? "选集" : "选段"), children: [dynamicElement])
  }

  /// 底部字幕按钮的原生 iOS 实时弹出菜单（内嵌、外挂、本地导入与字号实时缩放）。
  private func makeVideoSubtitleMenu() -> UIMenu {
    let dynamicElement = UIDeferredMenuElement.uncached { [weak self] completion in
      guard let self else {
        completion([])
        return
      }
      completion(self.buildSubtitleMenuElements())
    }
    return UIMenu(title: L10n.text("字幕"), children: [dynamicElement])
  }

  /// 构建字幕轨道列表、实时字号缩放（A- / 100% / A+）与本地字幕导入菜单项。
  private func buildSubtitleMenuElements() -> [UIMenuElement] {
    let textTracks = engine?.subtitleTracks ?? []
    var items: [UIMenuElement] = []

    if manifest.subtitles.isEmpty && textTracks.isEmpty && importedLocalSubtitles.isEmpty {
      items.append(
        UIAction(
          title: L10n.text("无可用字幕"),
          attributes: .disabled
        ) { _ in })
    } else {
      let anySelected =
        textTracks.contains(where: \.isSelected) || activeExternalSubtitleID != nil
      items.append(
        UIAction(
          title: L10n.text("关闭字幕"),
          state: anySelected ? .off : .on
        ) { [weak self] _ in
          guard let self else { return }
          self.cancelPendingExternalSubtitleLoad()
          self.activeExternalSubtitleID = nil
          self.pickedSubtitle = true
          self.appliedSubtitleSelection = true
          self.trackMemory?.remember(nil, audio: false)
          #if !AETHER_ENGINE_LEGACY
            self.engine?.selectSecondary(nil)
          #endif
          self.engine?.deselectAllSubtitles()
          self.videoMoreButton.menu = self.makePlaybackMenu()
          self.subtitleTrackButton.menu = self.makeVideoSubtitleMenu()
          self.reportPlaybackEvent(.trackChange)
          self.showControls()
        })
      for track in textTracks {
        let name = track.label.isEmpty ? L10n.text("字幕") : track.label
        let selected = track.isSelected && activeExternalSubtitleID == nil
        items.append(
          UIAction(
            title: L10n.format("内嵌 · %@", name),
            state: selected ? .on : .off
          ) { [weak self] _ in
            guard let self else { return }
            self.cancelPendingExternalSubtitleLoad()
            self.activeExternalSubtitleID = nil
            self.appliedSubtitleSelection = true
            self.pickedSubtitle = true
            self.trackMemory?.remember(track.semantic, audio: false)
            #if !AETHER_ENGINE_LEGACY
              if self.engine?.secondarySubtitleID == track.id { self.engine?.selectSecondary(nil) }
            #endif
            self.engine?.selectSubtitleTrack(id: track.id)
            self.videoMoreButton.menu = self.makePlaybackMenu()
            self.subtitleTrackButton.menu = self.makeVideoSubtitleMenu()
            self.reportPlaybackEvent(.trackChange)
            self.showControls()
          })
      }
      for subtitle in manifest.subtitles {
        let selected = activeExternalSubtitleID == subtitle.subtitleId
        let isLoading = loadingExternalSubtitleID == subtitle.subtitleId
        let isFailed = !isLoading && failedExternalSubtitleIDs.contains(subtitle.subtitleId)
        let statusHint: String? =
          isLoading
          ? L10n.text("正在加载外挂字幕…")
          : (isFailed ? L10n.text("加载失败，点击重试") : nil)
        items.append(
          UIAction(
            title: "\(subtitle.language ?? L10n.text("外挂")) · \(subtitle.title)",
            subtitle: statusHint,
            state: selected ? .on : .off
          ) { [weak self] _ in
            self?.loadSubtitle(subtitle, isAutoSelection: false)
          })
      }
      for localSub in importedLocalSubtitles {
        let selected = activeExternalSubtitleID == localSub.subtitleId
        items.append(
          UIAction(
            title: L10n.format("本地 · %@", localSub.title),
            state: selected ? .on : .off
          ) { [weak self] _ in
            self?.attachDownloadedSubtitleFile(localSub.url, for: localSub)
          })
      }
    }

    let scalePercent = Int((currentSubtitleScale * 100).rounded())
    let decreaseAction = UIAction(
      title: "A-",
      attributes: currentSubtitleScale <= 0.76 ? .disabled : []
    ) { [weak self] _ in
      guard let self else { return }
      self.adjustSubtitleScale(to: self.currentSubtitleScale - 0.1)
    }
    let resetAction = UIAction(
      title: "\(scalePercent)%",
      state: abs(currentSubtitleScale - 1.0) < 0.01 ? .on : .off
    ) { [weak self] _ in
      self?.adjustSubtitleScale(to: 1.0)
    }
    let increaseAction = UIAction(
      title: "A+",
      attributes: currentSubtitleScale >= 1.49 ? .disabled : []
    ) { [weak self] _ in
      guard let self else { return }
      self.adjustSubtitleScale(to: self.currentSubtitleScale + 0.1)
    }
    let scaleMenu: UIMenu
    if #available(iOS 16.0, *) {
      scaleMenu = UIMenu(
        title: L10n.format("字幕字号（%d%%）", scalePercent),
        options: .displayInline,
        preferredElementSize: .small,
        children: [decreaseAction, resetAction, increaseAction])
    } else {
      scaleMenu = UIMenu(
        title: L10n.format("字幕字号（%d%%）", scalePercent),
        options: .displayInline,
        children: [decreaseAction, resetAction, increaseAction])
    }
    items.append(scaleMenu)

    let importAction = UIAction(
      title: L10n.text("+ 导入本地字幕"),
      image: UIImage(systemName: "doc.badge.plus")
    ) { [weak self] _ in
      self?.presentLocalSubtitlePicker()
    }
    items.append(UIMenu(title: "", options: .displayInline, children: [importAction]))
    return items
  }

  /// 实时调整字幕字号倍率并持久化到本地偏好。
  private func adjustSubtitleScale(to rawScale: Double) {
    let clamped = max(0.75, min(1.5, rawScale))
    let rounded = (clamped * 20).rounded() / 20
    currentSubtitleScale = rounded
    UserDefaults.standard.set(rounded, forKey: "nativeV2.playback.subtitleScale")
    engine?.setSubtitleScale(rounded)
    subtitleTrackButton.menu = makeVideoSubtitleMenu()
    videoMoreButton.menu = makePlaybackMenu()
    let percent = Int((rounded * 100).rounded())
    presentSeekHud(L10n.format("字幕字号 %d%%", percent), holdMilliseconds: 1_100)
    showControls()
  }

  /// 弹出系统文件选择器导入本地字幕（支持 .srt/.ass/.ssa/.vtt/.sup）。
  private func presentLocalSubtitlePicker() {
    let extensions = ["srt", "ass", "ssa", "vtt", "sup"]
    var contentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
    if !contentTypes.contains(.plainText) { contentTypes.append(.plainText) }
    if !contentTypes.contains(.data) { contentTypes.append(.data) }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    present(picker, animated: true)
  }

  /// 接收用户选择的本地字幕文件并立即挂载至当前播放会话。
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let pickedURL = urls.first else { return }
    let ext = pickedURL.pathExtension.lowercased()
    let supported: Set<String> = ["srt", "ass", "ssa", "vtt", "sup"]
    guard supported.contains(ext) else {
      presentSeekHud(L10n.text("仅支持 .srt / .ass / .ssa / .vtt / .sup 字幕"), holdMilliseconds: 2_000)
      return
    }
    let fileName = pickedURL.lastPathComponent
    let destURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("moviepilot-local-sub-\(UUID().uuidString).\(ext)")
    do {
      if FileManager.default.fileExists(atPath: destURL.path) {
        try FileManager.default.removeItem(at: destURL)
      }
      try FileManager.default.copyItem(at: pickedURL, to: destURL)
      subtitleFiles.append(destURL)
      let localId = "local-\(UUID().uuidString)"
      let localSub = MediaPlaybackSubtitle(
        subtitleId: localId,
        title: fileName,
        language: L10n.text("本地"),
        url: destURL
      )
      importedLocalSubtitles.append(localSub)
      appliedSubtitleSelection = true
      pickedSubtitle = true
      cancelPendingExternalSubtitleLoad()
      attachDownloadedSubtitleFile(destURL, for: localSub)
      subtitleTrackButton.menu = makeVideoSubtitleMenu()
    } catch {
      presentSeekHud(L10n.text("导入本地字幕失败，请重试"), holdMilliseconds: 2_000)
    }
  }

  /// 取消本地字幕选择后恢复控制栏显示。
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if !isAudioPlayback && !isLocked { showControls() }
  }

  /// 底部音轨按钮的原生 iOS 实时弹出菜单。
  private func makeVideoAudioMenu() -> UIMenu {
    let dynamicElement = UIDeferredMenuElement.uncached { [weak self] completion in
      guard let self else {
        completion([])
        return
      }
      let audioTracks = self.engine?.audioTracks ?? []
      if audioTracks.isEmpty {
        completion([
          UIAction(
            title: L10n.text("默认音轨"),
            subtitle: L10n.text("当前视频仅包含一条音轨"),
            attributes: .disabled,
            state: .on
          ) { _ in }
        ])
        return
      }
      let items: [UIMenuElement] = audioTracks.map { track in
        let name = track.label.isEmpty ? L10n.text("音轨") : track.label
        return UIAction(
          title: name,
          state: track.isSelected ? .on : .off
        ) { [weak self] _ in
          self?.appliedAudioSelection = true
          self?.pickedAudio = true
          self?.trackMemory?.remember(track.semantic, audio: true)
          self?.engine?.selectAudioTrack(id: track.id)
          self?.videoMoreButton.menu = self?.makePlaybackMenu()
          self?.reportPlaybackEvent(.trackChange)
          self?.showControls()
        }
      }
      completion(items)
    }
    return UIMenu(title: L10n.text("音轨"), children: [dynamicElement])
  }

  /// 使用当前授权线路重新载入标题，重试和软解回退也要沿用该标题与断点。
  private func selectDiscTitle(_ id: Int) {
    var selection = discSelection
    guard !closed, trackSwitchTask == nil, let engine, engine.isReady,
      let current = engine.selectedDiscTitleID, UInt32(exactly: id) != nil,
      engine.discTitles.contains(where: { $0.id == id }), let source = currentLoadedSource,
      let position = selection.select(
        id, from: current, positionMs: engine.currentTimeMs, durationMs: engine.durationMs)
    else { return }
    reportPlaybackEvent(manifest.server == LocalPlaybackOutbox.server ? .pause : .stop)
    discSelection = selection
    dismissResumeBanner()
    cancelUpNextCountdown(markDismissed: false)
    previewTask?.cancel()
    previewImage.isHidden = true
    cleanupTemporarySubtitles()
    activeExternalSubtitleID = nil
    pendingTrackSelection = nil
    pickedAudio = false
    pickedSubtitle = false
    appliedSubtitleSelection = false
    appliedAudioSelection = false
    hasPlayedCurrentItem = false
    lastObservedPositionMs = position
    initialPlaybackPositionMs = position
    lastObservedDurationMs = 0
    do {
      try activateEngine(source: source, startPositionMs: position, autoPlay: !userPausedPlayback)
    } catch {
      finalizePlaybackLoadFailure()
    }
  }

  /// 将章节、音轨、弹幕和内核等次要功能折叠至右上角实时菜单。
  private func makePlaybackMenu() -> UIMenu {
    let dynamicElement = UIDeferredMenuElement.uncached { [weak self] completion in
      guard let self else {
        completion([])
        return
      }
      completion(self.buildVideoMoreMenuElements())
    }
    return UIMenu(children: [dynamicElement])
  }

  /// 构建原生更多菜单；小窗、画面填充和方向另有独立外露入口。
  private func buildVideoMoreMenuElements() -> [UIMenuElement] {
    let textTracks = engine?.subtitleTracks ?? []
    let audioTracks = engine?.audioTracks ?? []

    let subtitleElement: UIMenuElement = UIMenu(
      title: L10n.text("字幕"),
      image: UIImage(systemName: "captions.bubble"),
      children: buildSubtitleMenuElements())

    let audioElement: UIMenuElement
    if audioTracks.count <= 1 {
      let currentName =
        audioTracks.first.map { $0.label.isEmpty ? L10n.text("默认音轨") : $0.label }
        ?? L10n.text("默认音轨")
      audioElement = UIAction(
        title: L10n.text("音轨"),
        subtitle: currentName,
        image: UIImage(systemName: "waveform"),
        attributes: .disabled
      ) { _ in }
    } else {
      let audioItems = audioTracks.map { track in
        let name = track.label.isEmpty ? L10n.text("音轨") : track.label
        return UIAction(title: name, state: track.isSelected ? .on : .off) { [weak self] _ in
          self?.appliedAudioSelection = true
          self?.pickedAudio = true
          self?.trackMemory?.remember(track.semantic, audio: true)
          self?.engine?.selectAudioTrack(id: track.id)
          self?.reportPlaybackEvent(.trackChange)
          self?.showControls()
        }
      }
      audioElement = UIMenu(
        title: L10n.text("音轨"),
        image: UIImage(systemName: "waveform"),
        children: audioItems)
    }

    let speedMenu = makeSpeedSubmenu()
    var elements: [UIMenuElement] = []

    // 画面填充与隔空播放统一收进更多菜单；小窗播放在竖屏宽度有限时折叠进更多菜单。
    var quickActions: [UIMenuElement] = [
      UIAction(
        title: isAspectFill ? L10n.text("适应屏幕") : L10n.text("铺满屏幕"),
        subtitle: isAspectFill ? L10n.text("当前：铺满裁剪") : L10n.text("当前：自适应"),
        image: UIImage(systemName: aspectSymbolName())
      ) { [weak self] _ in
        self?.toggleAspectMode()
      }
    ]
    if !isVideoLandscape, pictureInPictureAvailable {
      quickActions.append(
        UIAction(
          title: L10n.text("小窗播放"),
          image: UIImage(systemName: "pip.enter")
        ) { [weak self] _ in
          self?.minimizePlayback()
        }
      )
    }
    quickActions.append(
      UIAction(
        title: L10n.text("投屏与隔空播放"),
        image: UIImage(systemName: "airplayvideo")
      ) { [weak self] _ in
        self?.triggerVideoAirPlayPicker()
      }
    )
    elements.append(UIMenu(title: "", options: .displayInline, children: quickActions))

    if infoOptions.enabled("menu") {
      elements.append(
        UIAction(title: L10n.text("播放信息"), image: UIImage(systemName: "info.circle")) {
          [weak self] _ in
          self?.showPlaybackInfo(splash: false)
        })
    }
    elements.append(makeSyncMenu(audio: false))
    #if !AETHER_ENGINE_LEGACY
      elements.append(makeSyncMenu(audio: true))
      if let engine, !engine.subtitleTracks.isEmpty {
        var second: [UIMenuElement] = [
          UIAction(
            title: L10n.text("关闭"), state: engine.secondarySubtitleID == nil ? .on : .off
          ) {
            [weak engine] _ in
            engine?.selectSecondary(nil)
          }
        ]
        for track in engine.subtitleTracks where !track.isSelected {
          second.append(
            UIAction(title: track.label, state: engine.secondarySubtitleID == track.id ? .on : .off)
            {
              [weak engine] _ in engine?.selectSecondary(track.id)
            })
        }
        if second.count > 1 {
          elements.append(
            UIMenu(
              title: L10n.text("第二字幕"),
              image: UIImage(systemName: "captions.bubble.fill"),
              children: second))
        }
      }
    #endif
    if let engine, engine.discTitles.count > 1 {
      let choices = engine.discTitles.map { title in
        let label = discSelection.titleLabel(id: title.id, name: title.name)
        let duration = Int(exactly: (title.durationSeconds * 1000).rounded()) ?? 0
        return UIAction(
          title: "\(label) · \(Self.format(milliseconds: max(0, duration)))",
          state: engine.selectedDiscTitleID == title.id ? .on : .off
        ) { [weak self, weak engine] _ in
          guard let self, self.engine === engine else { return }
          self.selectDiscTitle(title.id)
        }
      }
      elements.append(
        UIMenu(
          title: L10n.text("原盘标题"), image: UIImage(systemName: "opticaldisc"),
          children: choices))
    }
    elements.append(speedMenu)
    elements.append(contentsOf: [subtitleElement, audioElement])
    if manifest.danmakuEnabled {
      let danmakuMenu = UIMenu(
        title: L10n.text("弹幕"),
        subtitle: danmakuMenuSubtitle(),
        image: UIImage(systemName: danmakuPrefs.enabled ? "text.bubble.fill" : "text.bubble"),
        children: [
          UIAction(
            title: danmakuPrefs.enabled ? L10n.text("关闭弹幕") : L10n.text("开启弹幕"),
            image: UIImage(systemName: danmakuPrefs.enabled ? "eye.slash" : "eye")
          ) { [weak self] _ in
            self?.toggleDanmakuQuickly()
          },
          UIAction(
            title: L10n.text("弹幕设置"),
            image: UIImage(systemName: "slider.horizontal.3")
          ) { [weak self] _ in
            self?.presentDanmakuSettingsSheet()
          },
          UIAction(
            title: L10n.text("更换匹配"),
            image: UIImage(systemName: "magnifyingglass")
          ) { [weak self] _ in
            self?.presentDanmakuManualMatchSheet()
          },
        ]
      )
      elements.append(danmakuMenu)
    }
    if let mediaSourceMenu = makeMediaSourceMenu() {
      elements.insert(mediaSourceMenu, at: 0)
    }
    if directSession != nil {
      elements.insert(makeQualityMenu(), at: 0)
    }
    if let routeInfo = makePlaybackRouteMenuElement() {
      elements.append(routeInfo)
    }
    let chapters = validVideoChapters()
    if !chapters.isEmpty {
      if chapters.contains(where: { $0.imageUrl != nil }) {
        let currentMs = engine?.currentTimeMs ?? lastObservedPositionMs
        let currentIndex = chapters.lastIndex { $0.startMs <= currentMs }
        let subtitle: String? = currentIndex.map { index in
          let chapter = chapters[index]
          let name = chapter.title.isEmpty ? L10n.format("章节 %d", index + 1) : chapter.title
          return "\(name) · \(index + 1)/\(chapters.count)"
        }
        elements.insert(
          UIAction(
            title: L10n.text("章节"), subtitle: subtitle,
            image: UIImage(systemName: "list.bullet.rectangle")
          ) { [weak self] _ in self?.presentChapterSheet() }, at: 0)
      } else {
        let items = chapters.enumerated().map { index, chapter in
          UIAction(
            title: chapter.title.isEmpty ? L10n.format("章节 %d", index + 1) : chapter.title,
            subtitle: Self.format(milliseconds: chapter.startMs)
          ) { [weak self] _ in self?.seekToChapter(chapter) }
        }
        elements.insert(
          UIMenu(
            title: L10n.text("章节"), image: UIImage(systemName: "list.bullet.rectangle"),
            children: items), at: 0)
      }
    }
    if queue.count > 1 {
      elements.append(
        UIMenu(
          title: L10n.text("选集"), image: UIImage(systemName: "list.bullet"),
          children: [
            UIAction(title: L10n.text("上一集"), attributes: queueIndex > 0 ? [] : .disabled) {
              [weak self] _ in self?.playPreviousTrack()
            },
            UIAction(
              title: L10n.text("下一集"), attributes: queueIndex + 1 < queue.count ? [] : .disabled
            ) { [weak self] _ in self?.playNextTrack() },
          ]))
    }
    return elements
  }

  /// 当前条目是否为分卷播放，分卷队列不展示跨段版本切换。
  private var isCurrentItemMultipart: Bool {
    queue.indices.contains(queueIndex) && queue[queueIndex].partGroupID != nil
  }

  /// 异步读取当前视频条目的全部可选版本（多视频流），避免阻塞起播。
  private func refreshAvailableMediaSources() {
    mediaSourcesLoadTask?.cancel()
    mediaSourcesLoadTask = nil
    availableMediaSources = []
    guard isSessionBound, !isAudioPlayback, !isCurrentItemMultipart,
      let client, !itemId.isEmpty, manifest.server != nil
    else { return }
    let targetItemID = itemId
    let targetServer = manifest.server
    mediaSourcesLoadTask = Task { [weak self] in
      let detail = await client.loadDetail(itemId: targetItemID, server: targetServer)
      guard !Task.isCancelled, let self, !self.closed, self.itemId == targetItemID else { return }
      let sources = (detail?.mediaSources ?? []).filter { !$0.id.isEmpty }
      self.availableMediaSources = sources
      self.videoMoreButton.menu = self.makePlaybackMenu()
    }
  }

  /// 格式化多视频流标签，HLS 转码档位优先保留服务端名称，重名项附带来源名称区分。
  private func formattedMediaSourceTitles(_ sources: [MediaServerSourceDTO]) -> [String: String] {
    let baseLabels = sources.map { source -> String in
      if source.container?.lowercased() == "hls", let name = source.name, !name.isEmpty {
        return name
      }
      var parts: [String] = []
      if let video = source.videoStreams.first {
        if let height = video.height, height > 0 {
          let width = video.width ?? 0
          let longEdge = max(width, height)
          let shortEdge = width > 0 ? min(width, height) : height
          if longEdge >= 3800 || shortEdge >= 2000 {
            parts.append("4K")
          } else if longEdge >= 2500 || shortEdge >= 1350 {
            parts.append("1440P")
          } else if longEdge >= 1900 || shortEdge >= 1000 {
            parts.append("1080P")
          } else if longEdge >= 1200 || shortEdge >= 700 {
            parts.append("720P")
          } else {
            parts.append("\(height)P")
          }
        }
        if let codec = video.codec, !codec.isEmpty {
          parts.append(codec.uppercased())
        }
      }
      if let container = source.container, !container.isEmpty {
        parts.append(container.uppercased())
      }
      if let size = source.size, size > 0 {
        parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
      }
      return parts.isEmpty ? (source.name ?? source.id) : parts.joined(separator: " · ")
    }
    var counts: [String: Int] = [:]
    for label in baseLabels { counts[label, default: 0] += 1 }
    var result: [String: String] = [:]
    for (source, label) in zip(sources, baseLabels) {
      if (counts[label] ?? 0) > 1, let name = source.name, !name.isEmpty, name != label {
        result[source.id] = "\(name) · \(label)"
      } else {
        result[source.id] = label
      }
    }
    return result
  }

  /// 对齐 Web 播放器版本切换，多视频流时在更多菜单中提供可选版本列表。
  private func makeMediaSourceMenu() -> UIMenu? {
    guard !isCurrentItemMultipart, client != nil, availableMediaSources.count > 1 else {
      return nil
    }
    let labels = formattedMediaSourceTitles(availableMediaSources)
    let currentID = manifest.mediaSourceId
    let items = availableMediaSources.map { source in
      let selected = source.id == currentID
      return UIAction(
        title: labels[source.id] ?? source.name ?? source.id,
        attributes: (sourceSwitchTask == nil && qualityTask == nil && trackSwitchTask == nil)
          ? [] : .disabled,
        state: selected ? .on : .off
      ) { [weak self] _ in
        self?.selectMediaSource(source)
      }
    }
    return UIMenu(
      title: L10n.text("播放版本"),
      subtitle: currentID.flatMap { labels[$0] },
      image: UIImage(systemName: "square.stack"),
      children: items)
  }

  /// 在同一条目内切换视频流/版本，失败时保留当前播放不中断。
  private func selectMediaSource(_ source: MediaServerSourceDTO) {
    guard !closed, !isAudioPlayback, !isCurrentItemMultipart,
      sourceSwitchTask == nil, qualityTask == nil, trackSwitchTask == nil,
      !source.id.isEmpty, source.id != manifest.mediaSourceId || currentEngineFailed,
      let client
    else { return }
    endLongPressBoost()
    cancelQualityChange()
    sourceSwitchGeneration += 1
    let generation = sourceSwitchGeneration
    let targetItemID = itemId
    let targetServer = manifest.server
    let currentPos = max(engine?.currentTimeMs ?? 0, lastObservedPositionMs)
    let currentDur = max(engine?.durationMs ?? 0, lastObservedDurationMs)
    let autoPlay = !userPausedPlayback
    presentSeekHud(L10n.text("正在切换版本…"))
    sourceSwitchTask = Task { [weak self] in
      guard let self else { return }
      defer {
        if self.sourceSwitchGeneration == generation {
          self.sourceSwitchTask = nil
          self.videoMoreButton.menu = self.makePlaybackMenu()
        }
      }
      do {
        let nextManifest = try await client.loadManifest(
          itemId: targetItemID, server: targetServer, mediaSourceId: source.id)
        guard !Task.isCancelled, !self.closed,
          self.sourceSwitchGeneration == generation,
          self.itemId == targetItemID,
          nextManifest.itemId == targetItemID,
          (nextManifest.mediaSourceId ?? "").isEmpty || nextManifest.mediaSourceId == source.id
        else { return }
        let nextSource: EngineMediaSource
        if let target = nextManifest.resolvedTarget {
          nextSource = try client.makeEngineSource(
            url: target.url, customHeaders: target.headers, manifest: nextManifest)
          self.activeRoute = target.route
          self.remainingFallbackRoutes = nextManifest.fallbackRoutes
        } else {
          let nextURL = nextManifest.preferredPlaybackURL(
            strmDirectEnabled: self.isStrmDirectEnabled)
          nextSource = try client.makeEngineSource(
            url: nextURL, customHeaders: nextManifest.streamHeaders(for: nextURL),
            manifest: nextManifest)
          self.activeRoute = nil
          self.remainingFallbackRoutes = []
        }
        let sameCut: Bool
        if let nextDur = source.durationMs, nextDur > 0, currentDur > 0 {
          sameCut = abs(nextDur - currentDur) <= 30_000
        } else {
          sameCut = true
        }
        let targetPos = sameCut ? currentPos : max(0, nextManifest.resumePositionMs ?? 0)
        self.stopQualityStream()
        self.quality = .original
        self.qualityNotice = nil
        self.directSource = nextSource
        self.routeFallbackTask?.cancel()
        self.routeFallbackTask = nil
        self.didFallbackFromStrmDirect = false
        self.reportPlaybackEvent(
          self.manifest.server == LocalPlaybackOutbox.server ? .pause : .stop)
        self.cleanupTemporarySubtitles()
        self.manifest = nextManifest
        self.edition = PlaybackEdition(
          itemID: targetItemID, server: nextManifest.server, source: source)
        guard self.bindPlaybackControl() else { return }
        self.updateRouteBadge()
        self.appliedAudioSelection = false
        self.appliedSubtitleSelection = false
        self.appliedDefaultRate = false
        self.pickedAudio = false
        self.pickedSubtitle = false
        self.hasPlayedCurrentItem = false
        self.initialPlaybackPositionMs = targetPos
        self.lastObservedPositionMs = targetPos
        self.lastObservedDurationMs = 0
        self.syncState = PlaybackSyncState(
          playSessionId: nextManifest.playSessionId ?? UUID().uuidString.lowercased()
        )
        try self.activateEngine(source: nextSource, startPositionMs: targetPos, autoPlay: autoPlay)
        self.showControls()
      } catch {
        guard !Task.isCancelled, !self.closed, self.sourceSwitchGeneration == generation else {
          return
        }
        self.presentSeekHud(L10n.text("所选版本不可用"), holdMilliseconds: 1500)
      }
    }
  }

  /// 从实际预检后的原画来源识别直连。外部重定向和后台中转不提供转码选项。
  private var directSession: EmbyDirectSession? {
    guard !playingExtra, let activeRoute, let original = directSource ?? currentLoadedSource,
      client != nil, manifest.server?.isEmpty == false
    else { return nil }
    return EmbyDirectSession(
      route: activeRoute, preparedURL: original.url, serverType: manifest.serverType,
      isAudio: isAudioPlayback, sourceID: manifest.mediaSourceId, sessionID: manifest.playSessionId)
  }

  /// 每次打开菜单重新读取解码尺寸，避免把画质上限当成实际分辨率。
  private func makeQualityMenu() -> UIMenu {
    let items: [UIMenuElement] = EmbyQuality.allCases.map { level in
      UIAction(
        title: L10n.text(level.label), attributes: qualityTask == nil ? [] : .disabled,
        state: level == quality ? .on : .off
      ) { [weak self] _ in self?.changeQuality(level) }
    }
    let status = UIDeferredMenuElement.uncached { [weak self] completion in
      Task { @MainActor [weak self] in
        guard let self, let engine = self.engine else {
          completion([])
          return
        }
        let info = engine.samplePlaybackInfo()
        guard self.engine === engine else {
          completion([])
          return
        }
        var rows: [UIMenuElement] = [
          UIAction(
            title: L10n.format("实际解码 · %@", info[.resolution] ?? L10n.text("等待画面")),
            attributes: .disabled
          ) { _ in }
        ]
        if let message = self.qualityNotice {
          rows.append(UIAction(title: message, attributes: .disabled) { _ in })
        }
        completion(rows)
      }
    }
    return UIMenu(
      title: L10n.format("Emby 画质 · %@", quality.label), image: UIImage(systemName: "tv"),
      children: items + [status])
  }

  /// 关闭本机代理并结束对应的上游转码。迟到的清理结果不影响其他播放会话。
  private func stopQualityStream() {
    guard let proxy = qualityProxy else { return }
    qualityProxy = nil
    proxy.close()
    guard let directSession else { return }
    let deviceID = PlaybackProgressReporter.shared.clientID
    let generation = qualityGeneration
    Task { [weak self] in
      let success = await PlaybackRouteResolver.shared.stopEncoding(
        directSession, deviceID: deviceID)
      if !success, let self, !self.closed, self.qualityGeneration == generation {
        self.qualityNotice = L10n.text("旧转码清理未确认")
      }
    }
  }

  /// 撤销尚未完成的换流，切集、退出和切核时均不得接纳旧清单。
  private func cancelQualityChange() {
    qualityGeneration += 1
    qualityTask?.cancel()
    qualityTask = nil
  }

  /// 重新获取会话时沿用同一影片版本，更新失败保留当前可播放的内核和进度。
  private func changeQuality(_ level: EmbyQuality) {
    guard level != quality, qualityTask == nil, trackSwitchTask == nil, !closed,
      let previous = directSession, let current = directSource ?? currentLoadedSource,
      let client, let server = manifest.server
    else { return }
    qualityNotice = nil
    if level == .original {
      restoreOriginal(message: L10n.text("画质 · 原画"))
      return
    }
    qualityGeneration += 1
    let generation = qualityGeneration
    let deviceID = PlaybackProgressReporter.shared.clientID
    presentSeekHud(L10n.format("正在切换至 %@", level.label))
    qualityTask = Task { [weak self] in
      guard let self else { return }
      defer {
        if self.qualityGeneration == generation {
          self.qualityTask = nil
          self.videoMoreButton.menu = self.makePlaybackMenu()
        }
      }
      do {
        var session = previous
        var source = current
        var refreshed: MediaPlaybackManifest?
        if self.directSource != nil {
          let next = try await client.loadManifest(
            itemId: self.itemId, server: server, mediaSourceId: previous.sourceID)
          guard !Task.isCancelled, self.qualityGeneration == generation else { return }
          guard next.server == server, let target = next.resolvedTarget,
            let fresh = EmbyDirectSession(
              route: target.route, preparedURL: target.url, serverType: next.serverType,
              isAudio: next.mediaType == "audio", sourceID: next.mediaSourceId,
              sessionID: next.playSessionId),
            fresh.canReplace(previous)
          else { throw MediaPlaybackError.unavailable }
          source = try client.makeEngineSource(
            url: target.url, customHeaders: target.headers, manifest: next)
          refreshed = next
          session = fresh
        }
        guard let url = session.playlist(level, deviceID: deviceID) else {
          throw MediaPlaybackError.unavailable
        }
        let proxy = try LoopbackAuthProxy(target: url, headers: session.headers)
        let localURL = try await Task.detached { try proxy.start() }.value
        guard !Task.isCancelled, self.qualityGeneration == generation, !self.closed,
          self.directSession?.sessionID == previous.sessionID
        else {
          proxy.close()
          return
        }
        self.stopQualityStream()
        if let refreshed {
          self.reportPlaybackEvent(.stop)
          self.manifest = refreshed
          guard self.bindPlaybackControl() else {
            proxy.close()
            return
          }
          self.activeRoute = session.route
          self.remainingFallbackRoutes = refreshed.fallbackRoutes
          self.syncState = PlaybackSyncState(playSessionId: session.sessionID)
        }
        self.directSource = source
        self.qualityProxy = proxy
        self.quality = level
        try self.activateQualitySource(EngineMediaSource(url: localURL))
        self.presentSeekHud(L10n.format("画质 · %@", level.label))
      } catch {
        guard !Task.isCancelled, self.qualityGeneration == generation else { return }
        if self.quality == level {
          self.restoreOriginal(message: L10n.text("转码加载失败，已切回原画"))
        } else {
          self.qualityNotice = L10n.text("未获取到新的 Emby 播放会话，保留当前画质")
          self.presentSeekHud(self.qualityNotice ?? "")
        }
      }
    }
  }

  /// 切换画质时保留当前播放位置、暂停意图和外挂字幕。
  private func activateQualitySource(_ source: EngineMediaSource) throws {
    let live = engine?.currentTimeMs ?? 0
    let position = live > 0 ? live : lastObservedPositionMs
    let autoPlay = !userPausedPlayback
    appliedDefaultRate = false
    initialPlaybackPositionMs = position
    lastObservedPositionMs = position
    try activateEngine(source: source, startPositionMs: position, autoPlay: autoPlay)
    updateRouteBadge()
    showControls()
  }

  /// 转码失败或手动选原画时恢复原始直连会话。
  private func restoreOriginal(message: String) {
    guard let directSource, quality != .original else { return }
    cancelQualityChange()
    stopQualityStream()
    quality = .original
    do {
      try activateQualitySource(directSource)
      presentSeekHud(message)
    } catch {
      finalizePlaybackLoadFailure()
    }
  }

  /// 构造右上角弹出菜单中的当前播放方式说明（直流播放 / 非直流播放与具体链路），不占用顶部标题栏空间。
  private func makePlaybackRouteMenuElement() -> UIMenuElement? {
    guard manifest.server != nil, let kind = activeRoute?.kind else { return nil }
    let isDirect = kind != .mpProxy
    let modeText = isDirect ? L10n.text("直流播放") : L10n.text("非直流播放")
    let routeText = L10n.text(kind.labelKey)
    return UIAction(
      title: L10n.text("播放方式"),
      subtitle: quality == .original ? "\(modeText) · \(routeText)" : L10n.text("Emby 转码 · HLS"),
      image: UIImage(systemName: isDirect ? "bolt.horizontal.circle" : "arrow.triangle.branch"),
      attributes: .disabled
    ) { _ in }
  }

  /// 统一构造视频与音频共享的播放速度二级下拉菜单。
  private func makeSpeedSubmenu() -> UIMenu {
    let maxRate = engine?.maxRate ?? 2.0
    let rates: [Float] =
      maxRate >= 3.0
      ? [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0] : [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    let items = rates.map { rate in
      let label = rate == 1.0 ? L10n.text("正常速度 (1.0x)") : "\(rate.formatted())x"
      return UIAction(
        title: label,
        state: abs(rate - currentPlaybackRate) < 0.01 ? .on : .off
      ) { [weak self] _ in
        self?.applyPlaybackRate(rate)
      }
    }
    return UIMenu(
      title: L10n.text("播放速度"),
      subtitle: "\(currentPlaybackRate.formatted())x",
      image: UIImage(systemName: "gauge.with.dots.needle.67percent"),
      children: items)
  }

  /// 应用选定的播放倍速并更新提示反馈。
  private func applyPlaybackRate(_ rate: Float) {
    currentPlaybackRate = rate
    engine?.rate = rate
    playButton.accessibilityValue = L10n.format("%@ 倍", rate.formatted())
    if !isAudioPlayback {
      presentSeekHud("\(rate.formatted())x")
      showControls()
    }
  }

  /// 音乐右上角菜单：播放队列、全屏歌词、倍速播放、内核切换与停止关闭。
  private func makeMusicMenu() -> UIMenu {
    let dynamicElement = UIDeferredMenuElement.uncached { [weak self] completion in
      guard let self else {
        completion([])
        return
      }
      let lyricsAction = UIAction(
        title: self.showsFullLyrics ? L10n.text("返回封面视图") : L10n.text("全屏歌词视图"),
        image: UIImage(systemName: self.showsFullLyrics ? "photo" : "quote.bubble")
      ) { [weak self] _ in self?.toggleLyricsMode() }
      let stopAction = UIAction(
        title: L10n.text("停止并关闭"), image: UIImage(systemName: "stop.circle"),
        attributes: .destructive
      ) { [weak self] _ in self?.dismissPlayback() }
      var children: [UIMenuElement] = [
        lyricsAction, self.makeSpeedSubmenu(),
      ]
      if let routeInfo = self.makePlaybackRouteMenuElement() {
        children.append(routeInfo)
      }
      children.append(stopAction)
      if self.queue.count > 1 {
        let queueAction = UIAction(
          title: L10n.text("播放队列"), image: UIImage(systemName: "list.bullet")
        ) { [weak self] _ in self?.showQueueMenu() }
        children.insert(queueAction, at: 0)
      }
      completion(children)
    }
    return UIMenu(children: [dynamicElement])
  }

  /// 画中画准备好后启用顶部小窗入口，不支持时保留禁用图标。
  private func updatePictureInPictureAvailability(_ available: Bool) {
    guard pictureInPictureAvailable != available else { return }
    pictureInPictureAvailable = available
    pictureInPictureButton.isEnabled = available
  }

  /// 将播放控制固定在正方形触控槽内，阻止玻璃按钮在水平布局里被拉宽。
  private func fixedSquareControl(
    _ control: UIView, diameter: CGFloat,
    storingSizeConstraintsIn bucket: inout [NSLayoutConstraint]
  ) -> UIView {
    let slot = UIView()
    slot.translatesAutoresizingMaskIntoConstraints = false
    slot.addSubview(control)
    control.translatesAutoresizingMaskIntoConstraints = false
    control.setContentHuggingPriority(.required, for: .horizontal)
    control.setContentCompressionResistancePriority(.required, for: .horizontal)
    let widthConstraint = slot.widthAnchor.constraint(equalToConstant: diameter)
    let heightConstraint = slot.heightAnchor.constraint(equalToConstant: diameter)
    bucket.append(contentsOf: [widthConstraint, heightConstraint])
    NSLayoutConstraint.activate([
      widthConstraint,
      heightConstraint,
      control.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
      control.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
      control.topAnchor.constraint(equalTo: slot.topAnchor),
      control.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
    ])
    return slot
  }

  /// 将播放控制固定在正方形触控槽内，阻止玻璃按钮在水平布局里被拉宽。
  private func fixedSquareControl(_ control: UIView, diameter: CGFloat) -> UIView {
    var unused: [NSLayoutConstraint] = []
    return fixedSquareControl(control, diameter: diameter, storingSizeConstraintsIn: &unused)
  }

  /// 配置音乐页的主播放圆键和玻璃辅助圆键，并可选记录尺寸约束以支持横竖屏平滑缩放。
  @discardableResult
  private func configureMusicCircleButton(
    _ button: UIButton, symbol: String, accessibility: String, diameter: CGFloat,
    pointSize: CGFloat, primary: Bool
  ) -> [NSLayoutConstraint] {
    button.translatesAutoresizingMaskIntoConstraints = false
    var configuration = UIButton.Configuration.filled()
    if !primary {
      if #available(iOS 26.0, *) {
        configuration = .glass()
      } else {
        configuration = .plain()
        button.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        button.layer.cornerRadius = diameter / 2
        button.layer.borderWidth = 0.7
        button.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
      }
    }
    configuration.cornerStyle = .capsule
    configuration.baseForegroundColor = primary ? .black : .white
    if primary { configuration.baseBackgroundColor = .white }
    configuration.image = UIImage(systemName: symbol)
    configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
      pointSize: pointSize, weight: .semibold)
    button.configuration = configuration
    button.accessibilityLabel = accessibility
    button.tintColor = primary ? .black : .white
    button.setContentHuggingPriority(.required, for: .horizontal)
    button.setContentCompressionResistancePriority(.required, for: .horizontal)
    let sizeConstraints = [
      button.widthAnchor.constraint(equalToConstant: diameter),
      button.heightAnchor.constraint(equalToConstant: diameter),
    ]
    NSLayoutConstraint.activate(sizeConstraints)
    return sizeConstraints
  }

  /// 正确更新 iOS 16–26 `UIButton.Configuration` 主播放键图标，避免旧版 `setImage` 丢失字重与着色。
  private func updatePlayButtonSymbol(isPlaying: Bool) {
    let symbol = isPlaying ? "pause.fill" : "play.fill"
    let label = isPlaying ? L10n.text("暂停") : L10n.text("播放")
    playButton.accessibilityLabel = label
    if var config = playButton.configuration {
      config.image = UIImage(systemName: symbol)
      playButton.configuration = config
    } else {
      playButton.setImage(
        UIImage(systemName: symbol)?.withConfiguration(
          UIImage.SymbolConfiguration(
            pointSize: 26, weight: isAudioPlayback ? .semibold : .medium)),
        for: .normal)
    }
  }

  /// 创建影院控制底栏或 Apple Music 质感播放控制区。
  private func configureControls() {
    controls.translatesAutoresizingMaskIntoConstraints = false
    controls.backgroundColor = .clear
    view.addSubview(controls)
    if !isAudioPlayback {
      NSLayoutConstraint.activate([
        makeVideoControlsLeadingConstraint(),
        controls.trailingAnchor.constraint(
          equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),
        controls.bottomAnchor.constraint(
          equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
      ])
    }

    positionSlider.minimumValue = 0
    positionSlider.maximumValue = 1
    positionSlider.accessibilityLabel = L10n.text("播放进度")
    positionSlider.accessibilityIdentifier = "playback-progress"
    positionSlider.minimumTrackTintColor = .white
    positionSlider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.28)
    positionSlider.setThumbImage(
      UIImage(systemName: "circle.fill")?.withConfiguration(
        UIImage.SymbolConfiguration(pointSize: isAudioPlayback ? 11 : 13, weight: .regular)),
      for: .normal)
    positionSlider.addTarget(self, action: #selector(beginScrubbing), for: .touchDown)
    positionSlider.addTarget(self, action: #selector(scrubbingChanged), for: .valueChanged)
    positionSlider.addTarget(
      self, action: #selector(endScrubbing), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    let sliderHeight = positionSlider.heightAnchor.constraint(equalToConstant: 26)
    sliderHeight.isActive = true
    positionSliderHeightConstraint = sliderHeight

    elapsedLabel.accessibilityIdentifier = "playback-elapsed"
    durationLabel.accessibilityIdentifier = "playback-duration"
    elapsedLabel.text = Self.format(milliseconds: 0)
    durationLabel.text = Self.format(milliseconds: 0)
    for label in [elapsedLabel, durationLabel] {
      label.textColor = UIColor.white.withAlphaComponent(0.84)
      label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
      label.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    durationLabel.isUserInteractionEnabled = true
    durationLabel.isAccessibilityElement = true
    durationLabel.accessibilityLabel = L10n.text("切换剩余时长")
    durationLabel.addGestureRecognizer(
      UITapGestureRecognizer(target: self, action: #selector(toggleRemainingTime)))

    if isAudioPlayback {
      configureAudioControlsLayout()
    } else {
      configureVideoControlsLayout()
    }
    refreshQueueControls(current: 0)
  }

  /// Apple Music 风格音频控制区：纤细进度条 + 下方双侧时间 + 三键主控 + 底部歌词/AirPlay/队列工具栏。
  private func configureAudioControlsLayout() {
    let timeRow = UIStackView(arrangedSubviews: [elapsedLabel, UIView(), durationLabel])
    timeRow.axis = .horizontal
    timeRow.alignment = .center

    let progressStack = UIStackView(arrangedSubviews: [positionSlider, timeRow])
    progressStack.axis = .vertical
    progressStack.spacing = 4
    progressStack.translatesAutoresizingMaskIntoConstraints = false

    audioSkipSizeConstraints.append(
      contentsOf: configureMusicCircleButton(
        skipBackButton, symbol: "backward.fill", accessibility: L10n.text("上一首"),
        diameter: 50, pointSize: 20, primary: false))
    skipBackButton.accessibilityIdentifier = "music-playback-back"
    audioPlaySizeConstraints.append(
      contentsOf: configureMusicCircleButton(
        playButton, symbol: "pause.fill", accessibility: L10n.text("暂停"),
        diameter: 70, pointSize: 26, primary: true))
    playButton.accessibilityIdentifier = "music-playback-toggle"
    audioSkipSizeConstraints.append(
      contentsOf: configureMusicCircleButton(
        skipForwardButton, symbol: "forward.fill", accessibility: L10n.text("下一首"),
        diameter: 50, pointSize: 20, primary: false))
    skipForwardButton.accessibilityIdentifier = "music-playback-forward"

    skipBackButton.addAction(
      UIAction { [weak self] _ in self?.playPreviousTrack() }, for: .touchUpInside)
    playButton.addAction(UIAction { [weak self] _ in self?.togglePlayback() }, for: .touchUpInside)
    skipForwardButton.addAction(
      UIAction { [weak self] _ in self?.playNextTrack() }, for: .touchUpInside)

    transport.axis = .horizontal
    transport.alignment = .center
    transport.distribution = .equalSpacing
    transport.spacing = 30
    transport.translatesAutoresizingMaskIntoConstraints = false
    transport.addArrangedSubview(
      fixedSquareControl(
        skipBackButton, diameter: 50, storingSizeConstraintsIn: &audioSkipSizeConstraints))
    transport.addArrangedSubview(
      fixedSquareControl(
        playButton, diameter: 70, storingSizeConstraintsIn: &audioPlaySizeConstraints))
    transport.addArrangedSubview(
      fixedSquareControl(
        skipForwardButton, diameter: 50, storingSizeConstraintsIn: &audioSkipSizeConstraints))

    // 底部实用按钮：随机播放、歌词视图切换、AirPlay 输出、循环模式与多曲播放队列（播放倍速统一收纳于右上角菜单）
    configureMusicUtilityButton(
      shuffleButton, symbol: "shuffle", accessibility: L10n.text("随机播放"))
    shuffleButton.accessibilityIdentifier = "music-playback-shuffle"
    shuffleButton.addAction(
      UIAction { [weak self] _ in self?.toggleAudioShuffle() }, for: .touchUpInside)

    configureMusicUtilityButton(
      lyricsToggleButton, symbol: "quote.bubble", accessibility: L10n.text("切换全屏歌词"))
    lyricsToggleButton.accessibilityIdentifier = "music-playback-lyrics-toggle"
    lyricsToggleButton.addAction(
      UIAction { [weak self] _ in self?.toggleLyricsMode() }, for: .touchUpInside)

    let routePicker = AVRoutePickerView()
    routePicker.activeTintColor = .white
    routePicker.tintColor = UIColor.white.withAlphaComponent(0.78)
    routePicker.accessibilityIdentifier = "music-playback-output"
    routePicker.accessibilityLabel = L10n.text("音频输出设备")

    configureMusicUtilityButton(
      repeatModeButton, symbol: audioRepeatMode.symbolName, accessibility: L10n.text("循环模式"))
    repeatModeButton.accessibilityIdentifier = "music-playback-repeat"
    repeatModeButton.addAction(
      UIAction { [weak self] _ in self?.cycleAudioRepeatMode() }, for: .touchUpInside)

    var utilityViews: [UIView] = [
      fixedSquareControl(
        shuffleButton, diameter: 42, storingSizeConstraintsIn: &audioUtilitySizeConstraints),
      UIView(),
      fixedSquareControl(
        lyricsToggleButton, diameter: 42, storingSizeConstraintsIn: &audioUtilitySizeConstraints),
      UIView(),
      fixedSquareControl(
        routePicker, diameter: 42, storingSizeConstraintsIn: &audioUtilitySizeConstraints),
      UIView(),
      fixedSquareControl(
        repeatModeButton, diameter: 42, storingSizeConstraintsIn: &audioUtilitySizeConstraints),
    ]
    if queue.count > 1 {
      configureMusicUtilityButton(
        musicQueueButton,
        symbol: "list.bullet",
        accessibility: L10n.text("播放队列"))
      musicQueueButton.addAction(
        UIAction { [weak self] _ in self?.showQueueMenu() }, for: .touchUpInside)
      utilityViews.append(UIView())
      utilityViews.append(
        fixedSquareControl(
          musicQueueButton, diameter: 42, storingSizeConstraintsIn: &audioUtilitySizeConstraints))
    }
    refreshAudioModeButtons()

    let utilityBar = UIStackView(arrangedSubviews: utilityViews)
    utilityBar.axis = .horizontal
    utilityBar.alignment = .center

    let rootStack = UIStackView(arrangedSubviews: [progressStack, transport, utilityBar])
    rootStack.axis = .vertical
    rootStack.alignment = .center
    rootStack.spacing = 20
    rootStack.translatesAutoresizingMaskIntoConstraints = false
    audioControlsRootStack = rootStack
    controls.addSubview(rootStack)
    NSLayoutConstraint.activate([
      rootStack.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
      rootStack.trailingAnchor.constraint(equalTo: controls.trailingAnchor),
      rootStack.topAnchor.constraint(equalTo: controls.topAnchor),
      rootStack.bottomAnchor.constraint(equalTo: controls.bottomAnchor),
      progressStack.widthAnchor.constraint(equalTo: controls.widthAnchor),
      utilityBar.widthAnchor.constraint(equalTo: controls.widthAnchor, multiplier: 0.90),
    ])
  }

  /// 视频控制布局：中央固定三键（快退 10s / 播放暂停 / 快进 10s），底部仅保留时间轴、切集、选集与方向切换。
  private func configureVideoControlsLayout() {
    configureVideoTransportButton(
      skipBackButton, symbol: "gobackward.10",
      accessibility: L10n.text("快退 10 秒"), diameter: 54, pointSize: 22)
    configureVideoTransportButton(
      playButton, symbol: "pause.fill", accessibility: L10n.text("暂停"), diameter: 68, pointSize: 26)
    configureVideoTransportButton(
      skipForwardButton, symbol: "goforward.10",
      accessibility: L10n.text("快进 10 秒"), diameter: 54, pointSize: 22)
    skipBackButton.addAction(
      UIAction { [weak self] _ in self?.skip(seconds: -10, showHud: true) }, for: .touchUpInside)
    playButton.addAction(UIAction { [weak self] _ in self?.togglePlayback() }, for: .touchUpInside)
    skipForwardButton.addAction(
      UIAction { [weak self] _ in self?.skip(seconds: 10, showHud: true) }, for: .touchUpInside)

    transport.axis = .horizontal
    transport.alignment = .center
    transport.distribution = .fill
    transport.spacing = 28
    transport.translatesAutoresizingMaskIntoConstraints = false
    transport.addArrangedSubview(fixedSquareControl(skipBackButton, diameter: 54))
    transport.addArrangedSubview(fixedSquareControl(playButton, diameter: 68))
    transport.addArrangedSubview(fixedSquareControl(skipForwardButton, diameter: 54))
    view.addSubview(transport)
    NSLayoutConstraint.activate([
      transport.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      transport.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])

    configureUpNextOverlay()

    configureVideoIconDockButton(
      prevEpisodeButton, symbol: "backward.end.fill", accessibility: L10n.text("上一集"),
      pointSize: 16, weight: .light)
    prevEpisodeButton.accessibilityIdentifier = "video-playback-prev-episode"
    prevEpisodeButton.addAction(
      UIAction { [weak self] _ in self?.playPreviousTrack() }, for: .touchUpInside)
    configureVideoIconDockButton(
      nextEpisodeButton, symbol: "forward.end.fill", accessibility: L10n.text("下一集"),
      pointSize: 16, weight: .light)
    nextEpisodeButton.accessibilityIdentifier = "video-playback-next-episode"
    nextEpisodeButton.addAction(
      UIAction { [weak self] _ in self?.playNextTrack() }, for: .touchUpInside)
    configureVideoIconDockButton(
      episodeListButton, symbol: "list.bullet", accessibility: L10n.text("选集"), pointSize: 16,
      weight: .light)
    episodeListButton.accessibilityIdentifier = "video-playback-episodes"
    episodeListButton.showsMenuAsPrimaryAction = true
    episodeListButton.menu = makeVideoQueueMenu()
    configureVideoIconDockButton(
      orientationButton, symbol: "rectangle.portrait.rotate",
      accessibility: L10n.text("切换横竖屏"), pointSize: 16, weight: .light)
    orientationButton.accessibilityIdentifier = "video-playback-orientation"
    orientationButton.addAction(
      UIAction { [weak self] _ in self?.toggleVideoOrientation() }, for: .touchUpInside)
    let hasQueue = queue.count > 1
    let prevEpisodeContainer = fixedSquareControl(prevEpisodeButton, diameter: 44)
    let nextEpisodeContainer = fixedSquareControl(nextEpisodeButton, diameter: 44)
    let episodeListContainer = fixedSquareControl(episodeListButton, diameter: 44)
    prevEpisodeContainer.isHidden = !hasQueue
    nextEpisodeContainer.isHidden = !hasQueue
    episodeListContainer.isHidden = !hasQueue
    let tools = UIStackView(
      arrangedSubviews: [
        videoToolsSpacer,
        prevEpisodeContainer,
        nextEpisodeContainer,
        episodeListContainer,
        fixedSquareControl(orientationButton, diameter: 44),
      ])
    tools.axis = .horizontal
    tools.alignment = .center
    tools.spacing = 6
    tools.setContentHuggingPriority(.required, for: .horizontal)
    tools.setContentCompressionResistancePriority(.required, for: .horizontal)
    videoToolsSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let timeline = UIStackView(arrangedSubviews: [elapsedLabel, positionSlider, durationLabel])
    timeline.axis = .horizontal
    timeline.alignment = .center
    timeline.spacing = 8
    timeline.heightAnchor.constraint(equalToConstant: 44).isActive = true
    timeline.setContentHuggingPriority(.defaultLow, for: .horizontal)
    positionSlider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    positionSlider.onChapterSelected = { [weak self] chapter in self?.seekToChapter(chapter) }
    videoControlsStack.axis = .vertical
    videoControlsStack.alignment = .fill
    videoControlsStack.spacing = 4
    videoControlsStack.translatesAutoresizingMaskIntoConstraints = false
    videoControlsStack.addArrangedSubview(timeline)
    videoControlsStack.addArrangedSubview(tools)
    controls.addSubview(videoControlsStack)
    NSLayoutConstraint.activate([
      videoControlsStack.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
      videoControlsStack.trailingAnchor.constraint(equalTo: controls.trailingAnchor),
      videoControlsStack.topAnchor.constraint(equalTo: controls.topAnchor),
      videoControlsStack.bottomAnchor.constraint(equalTo: controls.bottomAnchor),
    ])
    updateVideoControlsLayout()
  }

  /// 底部首行在横屏预留锁定按钮位置，竖屏恢复完整进度条宽度。
  private func makeVideoControlsLeadingConstraint() -> NSLayoutConstraint {
    let constraint = controls.leadingAnchor.constraint(
      equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 18)
    videoControlsLeadingConstraint = constraint
    return constraint
  }

  /// 竖屏按时间轴和两端对齐工具栏分成两行，同时将顶栏辅助按钮收起至更多菜单；横屏恢复全量顶栏按钮。
  private func updateVideoControlsLayout() {
    let width = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
    let isLandscape = view.bounds.width > view.bounds.height
    let isLoadingVideo = !videoReadyForControls && !currentEngineFailed
    if videoTopBarIsLandscape != isLandscape {
      videoTopBarIsLandscape = isLandscape
      for control in videoLandscapeOnlyTopControls {
        control.isHidden = isLoadingVideo || !isLandscape
      }
      videoMoreButton.menu = makePlaybackMenu()
    }
    let compact = !isLandscape || width < 600
    guard compact != videoLayoutIsCompact else { return }
    videoLayoutIsCompact = compact
    videoControlsStack.axis = compact ? .vertical : .horizontal
    videoControlsStack.alignment = compact ? .fill : .center
    videoToolsSpacer.isHidden = !compact
    videoControlsLeadingConstraint?.constant = compact ? 18 : 70
    orientationButton.accessibilityValue = compact ? L10n.text("竖屏") : L10n.text("横屏")
  }

  /// 手动请求固定方向，不依赖手机是否开启自动旋转，也不重建解码器。
  private func toggleVideoOrientation() {
    guard !isLocked, let scene = view.window?.windowScene else { return }
    let target: UIInterfaceOrientationMask =
      view.bounds.width > view.bounds.height ? .portrait : .landscapeRight
    let previous = manualOrientation
    didRequestManualOrientation = true
    manualOrientation = target
    setNeedsUpdateOfSupportedInterfaceOrientations()
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { [weak self] _ in
      guard let self else { return }
      self.manualOrientation = previous
      self.setNeedsUpdateOfSupportedInterfaceOrientations()
      self.presentSeekHud(L10n.text("当前窗口无法切换方向"))
    }
    showControls()
  }

  /// 跳转到章节并复用现有心跳上报，不改变当前播放或暂停状态。
  private func seekToChapter(_ chapter: PlaybackChapter, hudPrefix: String? = nil) {
    let duration = engine?.durationMs ?? 0
    guard engine?.isSeekable == true, chapter.startMs >= 0, duration > chapter.startMs else {
      return
    }
    engine?.seek(toMs: chapter.startMs)
    refreshPlaybackState()
    reportPlaybackEvent(.seek, positionOverrideMs: chapter.startMs)
    let label = chapter.title.isEmpty ? Self.format(milliseconds: chapter.startMs) : chapter.title
    presentSeekHud(hudPrefix.map { "\($0) · \(label)" } ?? label)
    showControls()
  }

  /// 统一字幕和音频的增量校准方式，数值保留在当前播放会话中，并配齐与同级菜单一致的系统图标。
  private func makeSyncMenu(audio: Bool) -> UIMenu {
    let label = audio ? "音频延迟" : "字幕延迟"
    let offset = audio ? engine?.audioDelayMs ?? 0 : engine?.subtitleDelayMs ?? 0
    let choices = [-500, -100, 0, 100, 500].map { delta in
      UIAction(title: delta == 0 ? "重置" : String(format: "%+d ms", delta)) { [weak self] _ in
        guard let self, let engine = self.engine else { return }
        engine.adjustDelay(audio: audio, delta: delta == 0 ? -offset : delta)
        let value = audio ? engine.audioDelayMs : engine.subtitleDelayMs
        self.presentSeekHud("\(label) \(value) ms", holdMilliseconds: 1100)
      }
    }
    let symbolName = audio ? "speaker.wave.2" : "captions.bubble"
    return UIMenu(
      title: "\(label) · \(offset) ms",
      image: UIImage(systemName: symbolName),
      children: choices)
  }

  /// 当前视频有效章节（按起始时间升序）。
  private func validVideoChapters() -> [PlaybackChapter] {
    let duration = max(engine?.durationMs ?? 0, lastObservedDurationMs)
    let chapters =
      manifest.navigationChapters.isEmpty || playingExtra
      ? engine?.discChapters ?? [] : manifest.navigationChapters
    return chapters.filter { $0.startMs >= 0 && (duration <= 0 || $0.startMs < duration) }
  }

  /// 横屏展示右侧窄玻璃抽屉，竖屏展示按内容收紧的半屏面板。
  private func presentChapterSheet() {
    guard !isAudioPlayback else { return }
    let chapters = validVideoChapters()
    guard !chapters.isEmpty else { return }
    let currentMs = max(0, engine?.currentTimeMs ?? lastObservedPositionMs)
    let loadImage: (URL) async -> UIImage? = { [weak self] url in
      guard let self, let client = self.client else { return nil }
      if let cached = self.chapterImageCache.object(forKey: url as NSURL) { return cached }
      guard let image = await client.loadChapterImage(url) else { return nil }
      self.chapterImageCache.setObject(image, forKey: url as NSURL)
      return image
    }
    let onSelect: (PlaybackChapter) -> Void = { [weak self] chapter in
      self?.seekToChapter(chapter)
    }
    if view.bounds.width > view.bounds.height {
      let drawer = PlaybackChapterDrawer(
        chapters: chapters,
        currentStartMs: currentMs,
        loadImage: loadImage,
        onSelect: onSelect
      )
      let host = UIHostingController(rootView: drawer)
      host.view.backgroundColor = .clear
      host.modalPresentationStyle = .overFullScreen
      host.modalTransitionStyle = .crossDissolve
      present(host, animated: true)
    } else {
      let sheet = PlaybackChapterSheetView(
        chapters: chapters,
        currentStartMs: currentMs,
        loadImage: loadImage,
        onSelect: onSelect
      )
      let host = UIHostingController(rootView: sheet)
      if let presentation = host.sheetPresentationController {
        let rows = min(chapters.count, 5)
        let contentHeight = min(max(140, 52 + CGFloat(rows) * 63), 420)
        presentation.detents = [
          .custom(identifier: .init("playback-chapter")) { _ in contentHeight }
        ]
        presentation.prefersGrabberVisible = true
        presentation.preferredCornerRadius = 24
      }
      present(host, animated: true)
    }
  }

  /// 计算中央左侧按钮的目标上一章节；无章节或已过第一章节前则回退到上一集。
  private func targetPreviousChapter(from currentMs: Int) -> PlaybackChapter? {
    let chapters = validVideoChapters()
    guard !chapters.isEmpty else { return nil }
    guard let currentIdx = chapters.lastIndex(where: { $0.startMs <= currentMs }) else {
      return nil
    }
    if currentMs - chapters[currentIdx].startMs > 3_000 {
      return chapters[currentIdx]
    }
    if currentIdx > 0 {
      return chapters[currentIdx - 1]
    }
    return nil
  }

  /// 计算中央右侧按钮的目标下一章节。
  private func targetNextChapter(from currentMs: Int) -> PlaybackChapter? {
    let chapters = validVideoChapters()
    guard !chapters.isEmpty else { return nil }
    return chapters.first(where: { $0.startMs > currentMs + 1_000 })
  }

  /// 中央左侧按钮：优先跳至上一章节，无可用章节时直接切到上一集。
  private func handleVideoPreviousAction() {
    let currentMs = engine?.currentTimeMs ?? lastObservedPositionMs
    if let chapter = targetPreviousChapter(from: currentMs) {
      seekToChapter(chapter, hudPrefix: L10n.text("上一章节"))
    } else if queueIndex > 0 {
      switchTrack(at: queueIndex - 1)
    }
  }

  /// 中央右侧按钮：优先跳至下一章节，无可用章节时直接切到下一集。
  private func handleVideoNextAction() {
    let currentMs = engine?.currentTimeMs ?? lastObservedPositionMs
    if let chapter = targetNextChapter(from: currentMs) {
      seekToChapter(chapter, hudPrefix: L10n.text("下一章节"))
    } else if queue.indices.contains(queueIndex + 1) {
      switchTrack(at: queueIndex + 1)
    }
  }

  /// 中央三键使用低对比圆底；其余视频按钮均为纯图标。
  private func configureVideoTransportButton(
    _ button: UIButton, symbol: String, accessibility: String, diameter: CGFloat, pointSize: CGFloat
  ) {
    configureVideoIconDockButton(button, symbol: symbol, accessibility: accessibility)
    var configuration = button.configuration ?? .plain()
    configuration.background.backgroundColor = UIColor.black.withAlphaComponent(0.28)
    configuration.background.cornerRadius = diameter / 2
    configuration.background.strokeColor = UIColor.white.withAlphaComponent(0.10)
    configuration.background.strokeWidth = 0.7
    configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
      pointSize: pointSize, weight: .medium)
    button.configuration = configuration
  }

  /// 透明视频工具按钮：顶部默认 18 点，底部采用 16 点细线图标并保留 44 点触控槽。
  private func configureVideoIconDockButton(
    _ button: UIButton, symbol: String, accessibility: String, pointSize: CGFloat = 18,
    weight: UIImage.SymbolWeight = .regular
  ) {
    var config = UIButton.Configuration.plain()
    config.baseForegroundColor = UIColor.white.withAlphaComponent(0.92)
    config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
    config.image = UIImage(systemName: symbol)
    config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
      pointSize: pointSize, weight: weight)
    button.configuration = config
    button.accessibilityLabel = accessibility
  }

  /// 音乐底部实用图标键（歌词/队列/倍速）。
  private func configureMusicUtilityButton(
    _ button: UIButton, symbol: String, accessibility: String
  ) {
    var config = UIButton.Configuration.plain()
    config.baseForegroundColor = UIColor.white.withAlphaComponent(0.76)
    config.image = UIImage(
      systemName: symbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium))
    button.configuration = config
    button.accessibilityLabel = accessibility
  }

  /// 为音乐播放页铺设深紫蓝大气基底、封面模糊氛围背景与柔和暗化层。
  private func configureMusicBackdrop() {
    musicAmbientGradient.colors = [
      UIColor(red: 0.16, green: 0.13, blue: 0.28, alpha: 1).cgColor,
      UIColor(red: 0.10, green: 0.11, blue: 0.20, alpha: 1).cgColor,
      UIColor(red: 0.05, green: 0.06, blue: 0.11, alpha: 1).cgColor,
    ]
    musicAmbientGradient.startPoint = CGPoint(x: 0.1, y: 0)
    musicAmbientGradient.endPoint = CGPoint(x: 0.9, y: 1)
    view.layer.addSublayer(musicAmbientGradient)

    musicBackdropImageView.translatesAutoresizingMaskIntoConstraints = false
    musicBackdropImageView.contentMode = .scaleAspectFill
    musicBackdropImageView.clipsToBounds = true
    musicBackdropImageView.alpha = 0
    musicBackdropImageView.accessibilityIdentifier = "music-playback-backdrop"
    view.addSubview(musicBackdropImageView)

    musicBackdropBlur.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(musicBackdropBlur)

    musicBackdropShade.translatesAutoresizingMaskIntoConstraints = false
    musicBackdropShade.backgroundColor = UIColor.black.withAlphaComponent(0.36)
    view.addSubview(musicBackdropShade)

    NSLayoutConstraint.activate([
      musicBackdropImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      musicBackdropImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      musicBackdropImageView.topAnchor.constraint(equalTo: view.topAnchor),
      musicBackdropImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      musicBackdropBlur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      musicBackdropBlur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      musicBackdropBlur.topAnchor.constraint(equalTo: view.topAnchor),
      musicBackdropBlur.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      musicBackdropShade.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      musicBackdropShade.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      musicBackdropShade.topAnchor.constraint(equalTo: view.topAnchor),
      musicBackdropShade.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
  }

  /// 双模式音乐主舞台：竖屏默认展示悬浮专辑大封面 + 曲目信息 + 单行动态歌词预览并支持切入全屏同步歌词舞台；手机紧凑横屏自动切换为左栏封面与曲目信息、右栏控制坞与滚动歌词的双栏布局。
  private func configureMusicStage(below topBar: UIView) {
    musicStage.translatesAutoresizingMaskIntoConstraints = false
    musicStage.accessibilityIdentifier = "music-playback-stage"
    view.addSubview(musicStage)
    view.addLayoutGuide(audioLeftColumnGuide)
    view.addLayoutGuide(audioRightColumnGuide)

    // MARK: 封面主舞台
    musicCoverStage.translatesAutoresizingMaskIntoConstraints = false
    musicStage.addSubview(musicCoverStage)

    musicArtworkShadowView.translatesAutoresizingMaskIntoConstraints = false
    musicArtworkShadowView.layer.shadowColor = UIColor.black.cgColor
    musicArtworkShadowView.layer.shadowOpacity = 0.52
    musicArtworkShadowView.layer.shadowRadius = 26
    musicArtworkShadowView.layer.shadowOffset = CGSize(width: 0, height: 14)

    musicArtwork.translatesAutoresizingMaskIntoConstraints = false
    musicArtwork.accessibilityIdentifier = "music-playback-artwork"
    musicArtwork.accessibilityLabel = L10n.text("专辑封面")
    musicArtwork.isAccessibilityElement = true
    musicArtwork.accessibilityValue = L10n.text("专辑封面加载中")
    musicArtwork.backgroundColor = UIColor.white.withAlphaComponent(0.11)
    musicArtwork.contentMode = .scaleAspectFill
    musicArtwork.clipsToBounds = true
    musicArtwork.layer.cornerRadius = 20
    musicArtwork.layer.cornerCurve = .continuous
    musicArtwork.layer.borderWidth = 0.7
    musicArtwork.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
    musicArtworkShadowView.addSubview(musicArtwork)

    musicArtworkPlaceholder.translatesAutoresizingMaskIntoConstraints = false
    musicArtworkPlaceholder.tintColor = UIColor.white.withAlphaComponent(0.68)
    musicArtworkPlaceholder.contentMode = .scaleAspectFit
    musicArtwork.addSubview(musicArtworkPlaceholder)

    musicTitleLabel.text = displayTitle
    musicTitleLabel.font = .systemFont(ofSize: 23, weight: .bold)
    musicTitleLabel.textColor = .white
    musicTitleLabel.textAlignment = .left
    musicTitleLabel.numberOfLines = 2
    musicTitleLabel.accessibilityIdentifier = "music-playback-title"

    let subtitleText = [manifest.artist, manifest.album]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " — ")
    musicArtistLabel.text = subtitleText.isEmpty ? L10n.text("未知艺人") : subtitleText
    musicArtistLabel.font = .systemFont(ofSize: 16, weight: .medium)
    musicArtistLabel.textColor = UIColor.white.withAlphaComponent(0.72)
    musicArtistLabel.textAlignment = .left
    musicArtistLabel.numberOfLines = 1

    musicAlbumLabel.isHidden = true

    var previewConfig = UIButton.Configuration.plain()
    previewConfig.baseForegroundColor = UIColor.white.withAlphaComponent(0.84)
    previewConfig.contentInsets = NSDirectionalEdgeInsets(
      top: 7, leading: 12, bottom: 7, trailing: 12)
    musicLyricPreviewButton.configuration = previewConfig
    musicLyricPreviewButton.backgroundColor = UIColor.white.withAlphaComponent(0.09)
    musicLyricPreviewButton.layer.cornerRadius = 12
    musicLyricPreviewButton.layer.cornerCurve = .continuous
    musicLyricPreviewButton.contentHorizontalAlignment = .leading
    musicLyricPreviewButton.accessibilityLabel = L10n.text("展开全屏歌词")
    musicLyricPreviewButton.isHidden = true
    musicLyricPreviewButton.addAction(
      UIAction { [weak self] _ in self?.toggleLyricsMode() }, for: .touchUpInside)

    let metadataStack = UIStackView(arrangedSubviews: [
      musicTitleLabel, musicArtistLabel, musicLyricPreviewButton,
    ])
    metadataStack.axis = .vertical
    metadataStack.alignment = .fill
    metadataStack.spacing = 6
    metadataStack.setCustomSpacing(12, after: musicArtistLabel)
    metadataStack.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
    metadataStack.translatesAutoresizingMaskIntoConstraints = false
    audioMetadataStack = metadataStack

    let artworkContainer = UIView()
    artworkContainer.translatesAutoresizingMaskIntoConstraints = false
    artworkContainer.addSubview(musicArtworkShadowView)

    musicCoverStage.addSubview(artworkContainer)
    musicCoverStage.addSubview(metadataStack)

    let preferredArtWidth = musicArtworkShadowView.widthAnchor.constraint(
      equalTo: artworkContainer.widthAnchor, multiplier: 0.92)
    preferredArtWidth.priority = .defaultHigh
    let squareAspect = musicArtworkShadowView.heightAnchor.constraint(
      equalTo: musicArtworkShadowView.widthAnchor)
    squareAspect.priority = UILayoutPriority(999)
    let artTop = artworkContainer.topAnchor.constraint(
      equalTo: musicCoverStage.topAnchor, constant: 6)
    let artBottom = artworkContainer.bottomAnchor.constraint(
      equalTo: metadataStack.topAnchor, constant: -20)
    artBottom.priority = UILayoutPriority(999)
    let metaBottom = metadataStack.bottomAnchor.constraint(
      equalTo: musicCoverStage.bottomAnchor, constant: -4)
    artworkContainerTopConstraint = artTop
    artworkContainerBottomConstraint = artBottom
    metadataBottomConstraint = metaBottom

    let placeholderWidth = musicArtworkPlaceholder.widthAnchor.constraint(equalToConstant: 64)
    placeholderWidth.priority = .defaultHigh
    let placeholderHeight = musicArtworkPlaceholder.heightAnchor.constraint(equalToConstant: 72)
    placeholderHeight.priority = .defaultHigh

    NSLayoutConstraint.activate([
      artworkContainer.leadingAnchor.constraint(equalTo: musicCoverStage.leadingAnchor),
      artworkContainer.trailingAnchor.constraint(equalTo: musicCoverStage.trailingAnchor),
      artworkContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
      artTop,
      artBottom,

      musicArtworkShadowView.centerXAnchor.constraint(equalTo: artworkContainer.centerXAnchor),
      musicArtworkShadowView.centerYAnchor.constraint(equalTo: artworkContainer.centerYAnchor),
      preferredArtWidth,
      musicArtworkShadowView.widthAnchor.constraint(lessThanOrEqualToConstant: 316),
      musicArtworkShadowView.widthAnchor.constraint(
        lessThanOrEqualTo: artworkContainer.widthAnchor),
      squareAspect,
      musicArtworkShadowView.heightAnchor.constraint(
        lessThanOrEqualTo: artworkContainer.heightAnchor),

      musicArtwork.leadingAnchor.constraint(equalTo: musicArtworkShadowView.leadingAnchor),
      musicArtwork.trailingAnchor.constraint(equalTo: musicArtworkShadowView.trailingAnchor),
      musicArtwork.topAnchor.constraint(equalTo: musicArtworkShadowView.topAnchor),
      musicArtwork.bottomAnchor.constraint(equalTo: musicArtworkShadowView.bottomAnchor),

      musicArtworkPlaceholder.centerXAnchor.constraint(equalTo: musicArtwork.centerXAnchor),
      musicArtworkPlaceholder.centerYAnchor.constraint(equalTo: musicArtwork.centerYAnchor),
      placeholderWidth,
      placeholderHeight,
      musicArtworkPlaceholder.widthAnchor.constraint(lessThanOrEqualTo: musicArtwork.widthAnchor),
      musicArtworkPlaceholder.heightAnchor.constraint(lessThanOrEqualTo: musicArtwork.heightAnchor),

      metadataStack.leadingAnchor.constraint(equalTo: musicCoverStage.leadingAnchor),
      metadataStack.trailingAnchor.constraint(equalTo: musicCoverStage.trailingAnchor),
      metaBottom,
    ])

    // MARK: 全屏歌词舞台（默认隐藏，点击歌词图标或单行预览平滑切换）
    musicLyricsStage.translatesAutoresizingMaskIntoConstraints = false
    musicLyricsStage.alpha = 0
    musicLyricsStage.isHidden = true
    musicStage.addSubview(musicLyricsStage)

    musicMiniArtwork.translatesAutoresizingMaskIntoConstraints = false
    musicMiniArtwork.backgroundColor = UIColor.white.withAlphaComponent(0.12)
    musicMiniArtwork.contentMode = .scaleAspectFill
    musicMiniArtwork.clipsToBounds = true
    musicMiniArtwork.layer.cornerRadius = 10
    musicMiniArtwork.layer.cornerCurve = .continuous

    musicMiniTitleLabel.text = displayTitle
    musicMiniTitleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
    musicMiniTitleLabel.textColor = .white
    musicMiniTitleLabel.numberOfLines = 1

    musicMiniSubtitleLabel.text = musicArtistLabel.text
    musicMiniSubtitleLabel.font = .systemFont(ofSize: 13, weight: .medium)
    musicMiniSubtitleLabel.textColor = UIColor.white.withAlphaComponent(0.68)
    musicMiniSubtitleLabel.numberOfLines = 1

    let miniTextStack = UIStackView(arrangedSubviews: [musicMiniTitleLabel, musicMiniSubtitleLabel])
    miniTextStack.axis = .vertical
    miniTextStack.spacing = 2
    miniTextStack.isUserInteractionEnabled = false

    let miniRow = UIStackView(arrangedSubviews: [musicMiniArtwork, miniTextStack])
    miniRow.axis = .horizontal
    miniRow.alignment = .center
    miniRow.spacing = 12
    miniRow.translatesAutoresizingMaskIntoConstraints = false
    miniRow.isUserInteractionEnabled = false

    musicMiniHeader.translatesAutoresizingMaskIntoConstraints = false
    musicMiniHeader.accessibilityLabel = L10n.text("返回封面视图")
    musicMiniHeader.addSubview(miniRow)
    musicMiniHeader.addAction(
      UIAction { [weak self] _ in self?.toggleLyricsMode() }, for: .touchUpInside)

    lyricsContainer.translatesAutoresizingMaskIntoConstraints = false
    lyricsFadeMask.colors = [
      UIColor.clear.cgColor,
      UIColor.white.cgColor,
      UIColor.white.cgColor,
      UIColor.clear.cgColor,
    ]
    lyricsFadeMask.locations = [0, 0.10, 0.88, 1]
    lyricsContainer.layer.mask = lyricsFadeMask

    lyricsScroll.translatesAutoresizingMaskIntoConstraints = false
    lyricsScroll.showsVerticalScrollIndicator = false
    lyricsScroll.accessibilityIdentifier = "music-playback-lyrics"
    lyricsStack.axis = .vertical
    lyricsStack.alignment = .fill
    lyricsStack.spacing = 16
    lyricsStack.translatesAutoresizingMaskIntoConstraints = false
    lyricsScroll.addSubview(lyricsStack)
    lyricsContainer.addSubview(lyricsScroll)

    musicLyricsStage.addSubview(musicMiniHeader)
    musicLyricsStage.addSubview(lyricsContainer)

    let stackTop = lyricsStack.topAnchor.constraint(
      equalTo: lyricsScroll.contentLayoutGuide.topAnchor, constant: 28)
    let stackBottom = lyricsStack.bottomAnchor.constraint(
      equalTo: lyricsScroll.contentLayoutGuide.bottomAnchor, constant: -48)
    lyricsStackTopConstraint = stackTop
    lyricsStackBottomConstraint = stackBottom

    NSLayoutConstraint.activate([
      musicMiniHeader.leadingAnchor.constraint(equalTo: musicLyricsStage.leadingAnchor),
      musicMiniHeader.trailingAnchor.constraint(equalTo: musicLyricsStage.trailingAnchor),
      musicMiniHeader.topAnchor.constraint(equalTo: musicLyricsStage.topAnchor, constant: 4),
      musicMiniArtwork.widthAnchor.constraint(equalToConstant: 48),
      musicMiniArtwork.heightAnchor.constraint(equalToConstant: 48),
      miniRow.leadingAnchor.constraint(equalTo: musicMiniHeader.leadingAnchor),
      miniRow.trailingAnchor.constraint(equalTo: musicMiniHeader.trailingAnchor),
      miniRow.topAnchor.constraint(equalTo: musicMiniHeader.topAnchor),
      miniRow.bottomAnchor.constraint(equalTo: musicMiniHeader.bottomAnchor),

      lyricsContainer.leadingAnchor.constraint(equalTo: musicLyricsStage.leadingAnchor),
      lyricsContainer.trailingAnchor.constraint(equalTo: musicLyricsStage.trailingAnchor),
      lyricsContainer.bottomAnchor.constraint(equalTo: musicLyricsStage.bottomAnchor),

      lyricsScroll.leadingAnchor.constraint(equalTo: lyricsContainer.leadingAnchor),
      lyricsScroll.trailingAnchor.constraint(equalTo: lyricsContainer.trailingAnchor),
      lyricsScroll.topAnchor.constraint(equalTo: lyricsContainer.topAnchor),
      lyricsScroll.bottomAnchor.constraint(equalTo: lyricsContainer.bottomAnchor),

      lyricsStack.leadingAnchor.constraint(equalTo: lyricsScroll.contentLayoutGuide.leadingAnchor),
      lyricsStack.trailingAnchor.constraint(
        equalTo: lyricsScroll.contentLayoutGuide.trailingAnchor),
      stackTop,
      stackBottom,
      lyricsStack.widthAnchor.constraint(equalTo: lyricsScroll.frameLayoutGuide.widthAnchor),
    ])

    // 竖屏 / 宽高度常规单栏约束集
    audioPortraitConstraints = [
      controls.leadingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 26),
      controls.trailingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -26),
      controls.bottomAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
      musicStage.leadingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 26),
      musicStage.trailingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -26),
      musicStage.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 12),
      musicStage.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -14),
      musicCoverStage.leadingAnchor.constraint(equalTo: musicStage.leadingAnchor),
      musicCoverStage.trailingAnchor.constraint(equalTo: musicStage.trailingAnchor),
      musicCoverStage.topAnchor.constraint(equalTo: musicStage.topAnchor),
      musicCoverStage.bottomAnchor.constraint(equalTo: musicStage.bottomAnchor),
      musicLyricsStage.leadingAnchor.constraint(equalTo: musicStage.leadingAnchor),
      musicLyricsStage.trailingAnchor.constraint(equalTo: musicStage.trailingAnchor),
      musicLyricsStage.topAnchor.constraint(equalTo: musicStage.topAnchor),
      musicLyricsStage.bottomAnchor.constraint(equalTo: musicStage.bottomAnchor),
      lyricsContainer.topAnchor.constraint(equalTo: musicMiniHeader.bottomAnchor, constant: 14),
    ]

    // 紧凑横屏双栏基础约束集（左栏约 38% 宽展示封面与元数据，右栏展示控制坞或歌词+控制坞）
    audioCompactLandscapeBaseConstraints = [
      musicStage.leadingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
      musicStage.trailingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
      musicStage.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
      musicStage.bottomAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
      audioLeftColumnGuide.leadingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
      audioLeftColumnGuide.widthAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.widthAnchor, multiplier: 0.38),
      audioLeftColumnGuide.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
      audioLeftColumnGuide.bottomAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
      audioRightColumnGuide.leadingAnchor.constraint(
        equalTo: audioLeftColumnGuide.trailingAnchor, constant: 28),
      audioRightColumnGuide.trailingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
      audioRightColumnGuide.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
      audioRightColumnGuide.bottomAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
      musicCoverStage.leadingAnchor.constraint(equalTo: audioLeftColumnGuide.leadingAnchor),
      musicCoverStage.trailingAnchor.constraint(equalTo: audioLeftColumnGuide.trailingAnchor),
      musicCoverStage.topAnchor.constraint(equalTo: audioLeftColumnGuide.topAnchor),
      musicCoverStage.bottomAnchor.constraint(equalTo: audioLeftColumnGuide.bottomAnchor),
      controls.leadingAnchor.constraint(equalTo: audioRightColumnGuide.leadingAnchor),
      controls.trailingAnchor.constraint(equalTo: audioRightColumnGuide.trailingAnchor),
      lyricsContainer.topAnchor.constraint(equalTo: musicLyricsStage.topAnchor),
    ]

    let rightControlsCenterY = controls.centerYAnchor.constraint(
      equalTo: audioRightColumnGuide.centerYAnchor)
    rightControlsCenterY.priority = .defaultHigh
    let hiddenLyricsHeight = musicLyricsStage.heightAnchor.constraint(
      equalTo: audioRightColumnGuide.heightAnchor, multiplier: 0.58)
    hiddenLyricsHeight.priority = .defaultHigh
    audioCompactLandscapeCoverConstraints = [
      rightControlsCenterY,
      controls.topAnchor.constraint(greaterThanOrEqualTo: audioRightColumnGuide.topAnchor),
      controls.bottomAnchor.constraint(lessThanOrEqualTo: audioRightColumnGuide.bottomAnchor),
      musicLyricsStage.leadingAnchor.constraint(equalTo: audioRightColumnGuide.leadingAnchor),
      musicLyricsStage.trailingAnchor.constraint(equalTo: audioRightColumnGuide.trailingAnchor),
      musicLyricsStage.topAnchor.constraint(equalTo: audioRightColumnGuide.topAnchor),
      hiddenLyricsHeight,
    ]

    let preferredLyricsHeight = musicLyricsStage.heightAnchor.constraint(
      equalTo: audioRightColumnGuide.heightAnchor, multiplier: 0.60)
    preferredLyricsHeight.priority = .defaultHigh
    audioCompactLandscapeLyricsConstraints = [
      musicLyricsStage.leadingAnchor.constraint(equalTo: audioRightColumnGuide.leadingAnchor),
      musicLyricsStage.trailingAnchor.constraint(equalTo: audioRightColumnGuide.trailingAnchor),
      musicLyricsStage.topAnchor.constraint(equalTo: audioRightColumnGuide.topAnchor),
      musicLyricsStage.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -10),
      preferredLyricsHeight,
      controls.bottomAnchor.constraint(equalTo: audioRightColumnGuide.bottomAnchor),
      controls.topAnchor.constraint(greaterThanOrEqualTo: audioRightColumnGuide.topAnchor),
    ]

    appendLyricPlaceholder(L10n.text("正在读取歌词…"))
  }

  /// 当前音频播放器是否应采用紧凑横屏双栏布局。
  private var shouldUseCompactAudioLandscapeLayout: Bool {
    guard isAudioPlayback else { return false }
    if view.bounds.width > 0 && view.bounds.height > 0 {
      return view.bounds.width > view.bounds.height
        && (view.bounds.height < 520 || traitCollection.verticalSizeClass == .compact)
    }
    return traitCollection.verticalSizeClass == .compact
  }

  /// 按当前视口与歌词展开状态无冲突切换竖屏单栏或紧凑横屏双栏 Auto Layout 约束集。
  private func updateAudioLayoutForViewportIfNeeded(animated: Bool) {
    guard isAudioPlayback, !audioPortraitConstraints.isEmpty else { return }
    let target = AudioLayoutSignature(
      isCompactLandscape: shouldUseCompactAudioLandscapeLayout,
      showsLyrics: showsFullLyrics
    )
    guard activeAudioLayoutSignature != target else { return }
    activeAudioLayoutSignature = target

    NSLayoutConstraint.deactivate(
      audioPortraitConstraints
        + audioCompactLandscapeBaseConstraints
        + audioCompactLandscapeCoverConstraints
        + audioCompactLandscapeLyricsConstraints
    )

    let isCompact = target.isCompactLandscape
    audioTopBarTopConstraint?.constant = isCompact ? 6 : 18
    positionSliderHeightConstraint?.constant = isCompact ? 20 : 26
    artworkContainerTopConstraint?.constant = isCompact ? 0 : 6
    artworkContainerBottomConstraint?.constant = isCompact ? -8 : -20
    metadataBottomConstraint?.constant = isCompact ? 0 : -4
    lyricsStackTopConstraint?.constant = isCompact ? 12 : 28
    lyricsStackBottomConstraint?.constant = isCompact ? -20 : -48
    lyricsStack.spacing = isCompact ? 12 : 16

    let playDiameter: CGFloat = isCompact ? (target.showsLyrics ? 50 : 58) : 70
    let skipDiameter: CGFloat = isCompact ? (target.showsLyrics ? 40 : 44) : 50
    let utilityDiameter: CGFloat = isCompact ? 34 : 42
    for constraint in audioPlaySizeConstraints { constraint.constant = playDiameter }
    for constraint in audioSkipSizeConstraints { constraint.constant = skipDiameter }
    for constraint in audioUtilitySizeConstraints { constraint.constant = utilityDiameter }
    if #unavailable(iOS 26.0) {
      skipBackButton.layer.cornerRadius = skipDiameter / 2
      skipForwardButton.layer.cornerRadius = skipDiameter / 2
    }
    audioControlsRootStack?.spacing = isCompact ? (target.showsLyrics ? 6 : 12) : 20
    audioMetadataStack?.spacing = isCompact ? 4 : 6
    audioMetadataStack?.setCustomSpacing(isCompact ? 8 : 12, after: musicArtistLabel)

    musicGrabber.isHidden = isCompact
    musicMiniHeader.isHidden = isCompact
    musicTitleLabel.font = .systemFont(ofSize: isCompact ? 17 : 23, weight: .bold)
    musicTitleLabel.numberOfLines = isCompact ? 1 : 2
    musicTitleLabel.textAlignment = isCompact ? .center : .left
    musicArtistLabel.font = .systemFont(ofSize: isCompact ? 13.5 : 16, weight: .medium)
    musicArtistLabel.textAlignment = isCompact ? .center : .left
    musicLyricPreviewButton.isHidden = lyricCues.isEmpty || (isCompact && target.showsLyrics)

    if isCompact {
      if target.showsLyrics {
        NSLayoutConstraint.activate(
          audioCompactLandscapeBaseConstraints + audioCompactLandscapeLyricsConstraints)
      } else {
        NSLayoutConstraint.activate(
          audioCompactLandscapeBaseConstraints + audioCompactLandscapeCoverConstraints)
      }
    } else {
      NSLayoutConstraint.activate(audioPortraitConstraints)
    }

    let targetCoverAlpha: CGFloat = (isCompact || !target.showsLyrics) ? 1 : 0
    let targetLyricsAlpha: CGFloat = target.showsLyrics ? 1 : 0
    if targetCoverAlpha > 0 { musicCoverStage.isHidden = false }
    if targetLyricsAlpha > 0 { musicLyricsStage.isHidden = false }

    if animated {
      UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseInOut]) {
        self.musicCoverStage.alpha = targetCoverAlpha
        self.musicLyricsStage.alpha = targetLyricsAlpha
        self.view.layoutIfNeeded()
      } completion: { _ in
        self.musicCoverStage.isHidden = targetCoverAlpha == 0
        self.musicLyricsStage.isHidden = targetLyricsAlpha == 0
        self.lyricsFadeMask.frame = self.lyricsContainer.bounds
      }
    } else {
      musicCoverStage.alpha = targetCoverAlpha
      musicLyricsStage.alpha = targetLyricsAlpha
      musicCoverStage.isHidden = targetCoverAlpha == 0
      musicLyricsStage.isHidden = targetLyricsAlpha == 0
    }
  }

  /// 在封面主舞台与全屏同步歌词舞台之间平滑切换。
  private func toggleLyricsMode() {
    guard isAudioPlayback else { return }
    showsFullLyrics.toggle()
    let showLyrics = showsFullLyrics
    var config = lyricsToggleButton.configuration
    config?.image = UIImage(
      systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium))
    config?.baseForegroundColor = showLyrics ? .white : UIColor.white.withAlphaComponent(0.76)
    lyricsToggleButton.configuration = config
    playbackMenuButton?.menu = makeMusicMenu()
    updateAudioLayoutForViewportIfNeeded(animated: true)
  }

  /// 随播放/暂停为音乐封面增加苹果音乐同款弹性缩放反馈。
  private func updateMusicArtworkScale(isPlaying: Bool) {
    guard isAudioPlayback, lastArtworkScalePlaying != isPlaying else { return }
    lastArtworkScalePlaying = isPlaying
    let scale: CGFloat = isPlaying ? 1.0 : 0.88
    UIView.animate(
      withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4
    ) {
      self.musicArtworkShadowView.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
  }

  /// 在没有 LRC 文本或读取期间显示柔和白色占位。
  private func appendLyricPlaceholder(_ text: String) {
    let label = UILabel()
    label.text = text
    label.font = .preferredFont(forTextStyle: .subheadline)
    label.textColor = UIColor.white.withAlphaComponent(0.55)
    label.textAlignment = .center
    label.numberOfLines = 2
    lyricsStack.addArrangedSubview(label)
  }

  /// 是否启用客户端 STRM 直链优先起播（默认开启）。
  private var isStrmDirectEnabled: Bool {
    (UserDefaults.standard.object(forKey: "nativeV2.playback.strmDirectPlay") as? Bool) ?? true
  }

  /// 加载受控媒体流、设备文件或独立外部音视频来源。
  private func configurePlayer() -> Bool {
    didFallbackFromStrmDirect = false
    routeFallbackTask?.cancel()
    routeFallbackTask = nil
    prepareResumePosition(
      automatically: resumeAutomatically,
      ignoreSavedPosition: startFromBeginning
    )
    lastObservedPositionMs = initialPlaybackPositionMs
    do {
      let source: EngineMediaSource
      if let target = manifest.resolvedTarget {
        activeRoute = target.route
        remainingFallbackRoutes = manifest.fallbackRoutes
        source = try makePlaybackSource(
          url: target.url, customHeaders: target.headers, manifest: manifest)
      } else {
        let targetURL = manifest.preferredPlaybackURL(strmDirectEnabled: isStrmDirectEnabled)
        activeRoute = nil
        remainingFallbackRoutes = []
        source = try makePlaybackSource(
          url: targetURL, customHeaders: manifest.streamHeaders(for: targetURL), manifest: manifest)
      }
      try activateEngine(
        source: source, startPositionMs: initialPlaybackPositionMs, autoPlay: false)
      updateRouteBadge()
    } catch {
      showError(error.localizedDescription)
      return false
    }
    return true
  }

  /// 在创建内核之前确定断点，自动续播不再等待播放后的定时刷新触发 seek；从头播放时强制归零且抑制续播条。
  private func prepareResumePosition(automatically: Bool, ignoreSavedPosition: Bool = false) {
    if ignoreSavedPosition {
      initialPlaybackPositionMs = 0
      savedProgress = nil
      resumePromptShown = true
      resumeDecisionPending = false
      return
    }
    let saved = PlaybackResumePolicy.position(
      localMs: UserDefaults.standard.integer(forKey: progressKey),
      serverMs: manifest.resumePositionMs, durationMs: manifest.durationMs,
      serverType: manifest.serverType)
    initialPlaybackPositionMs = automatically ? (saved ?? 0) : 0
    savedProgress = automatically ? nil : saved
    resumePromptShown = automatically
    resumeDecisionPending = false
  }

  /// 解除浮层与播放器的关联，同时失效迟到的开播提示、引擎采样和定时关闭。
  private func clearPlaybackInfo() {
    infoSampling?.cancel()
    infoSampling = nil
    infoTimeout?.cancel()
    infoTimeout = nil
    infoHost?.willMove(toParent: nil)
    infoHost?.view.removeFromSuperview()
    infoHost?.removeFromParent()
    infoHost = nil
  }

  /// 仅在可见期间采样，换源、切集和退出后拒绝上次采样。
  private func showPlaybackInfo(splash: Bool) {
    let options = infoOptions
    guard !closed, !isAudioPlayback, !isLocked, !pictureInPicture.keepsPlaybackAlive,
      let target = engine,
      splash ? options.splashEnabled && infoHost == nil : options.enabled("menu")
    else { return }
    clearPlaybackInfo()
    if !splash { hideControls() }
    infoSampling = Task { [weak self, weak target] in
      if splash { try? await Task.sleep(for: .seconds(1)) }
      guard !Task.isCancelled else { return }
      while !Task.isCancelled {
        guard let target else { return }
        let sample = target.samplePlaybackInfo()
        guard !Task.isCancelled, self?.engine === target else { return }
        self?.renderPlaybackInfo(sample, options: options, splash: splash)
        if self == nil { return }
        try? await Task.sleep(for: .seconds(1))
      }
    }
    let seconds = splash ? (Int(options["seconds"]) ?? 4) + 1 : (Int(options["autoHide"]) ?? 0)
    if seconds > 0 {
      infoTimeout = Task { [weak self] in
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled else { return }
        if splash, let view = self?.infoHost?.view, !UIAccessibility.isReduceMotionEnabled {
          await MainActor.run {
            UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseIn]) {
              view.alpha = 0
            }
          }
          try? await Task.sleep(for: .milliseconds(360))
          guard !Task.isCancelled else { return }
        }
        self?.clearPlaybackInfo()
        if !splash { self?.showControls() }
      }
    }
  }

  /// 将实际片源与设备数据合并到当前采样；不显示解码器没有提供的参数。
  private func renderPlaybackInfo(
    _ sample: PlaybackInformation, options: PlaybackInfoOptions, splash: Bool
  ) {
    guard !closed, let engine, !pictureInPicture.keepsPlaybackAlive else {
      clearPlaybackInfo()
      return
    }
    var info = sample
    if !splash {
      let tracks = engine.audioTracks
      if !tracks.isEmpty { info[.audioCount] = String(tracks.count) }
      info[.language] = tracks.first(where: \.isSelected)?.language
      let subs = engine.subtitleTracks.count + manifest.subtitles.count
      if subs > 0 { info[.subtitleCount] = String(subs) }
      let chapters = validVideoChapters()
      if !chapters.isEmpty { info[.chapters] = String(chapters.count) }
      if quality == .original { info[.file] = manifest.fileName ?? manifest.fileNameHint }
      info[.decoder] =
        info[.decoder].map { "AetherEngine · " + $0 } ?? "AetherEngine"
      info[.speed] = String(format: "%.3g×", currentPlaybackRate)
      if options.enabled("system") {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: info[.heat] = "正常"
        case .fair: info[.heat] = "温热"
        case .serious: info[.heat] = "较热"
        case .critical: info[.heat] = "过热"
        @unknown default: break
        }
        if let screen = view.window?.windowScene?.screen {
          info[.display] = screen.potentialEDRHeadroom > 1 ? "支持" : "标准动态范围"
        }
        var memory = mach_task_basic_info()
        var count = mach_msg_type_number_t(
          MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &memory) { pointer in
          pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
          }
        }
        if result == KERN_SUCCESS { info[.memory] = "\(memory.resident_size / 1_048_576) MiB" }
      }
    }
    let content = PlaybackInfoView(info: info, options: options, splash: splash) { [weak self] in
      self?.clearPlaybackInfo()
      self?.showControls()
    }
    if let infoHost {
      infoHost.rootView = content
      return
    }
    if splash && info.badges(options).isEmpty { return }
    let host = UIHostingController(rootView: content)
    host.view.backgroundColor = .clear
    host.view.isUserInteractionEnabled = !splash
    host.view.accessibilityViewIsModal = !splash
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addChild(host)
    if splash && !UIAccessibility.isReduceMotionEnabled {
      host.view.alpha = 0
    }
    view.addSubview(host.view)
    host.didMove(toParent: self)
    infoHost = host
    if splash && !UIAccessibility.isReduceMotionEnabled {
      UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut]) {
        host.view.alpha = 1
      }
    }
  }

  /// 挂载新片源并解除旧会话的回调，避免旧片源结束事件影响当前播放。
  private func activateEngine(
    source: EngineMediaSource, startPositionMs: Int, autoPlay: Bool
  ) throws {
    var source = source
    // 线路回退会从清单重新构造来源，载入前恢复当前手选标题并让内核读取其时长。
    if let id = discSelection.selectedID, let playlistID = UInt32(exactly: id) {
      source.bluRayPlaylistID = playlistID
      source.bluRayDurationMs = nil
    }
    let nextEngine = try AetherPlaybackEngine()
    clearPlaybackInfo()
    splashScheduled = false
    engine?.onStateChanged = nil
    engine?.onTracksChanged = nil
    if !isAudioPlayback { pictureInPicture.bind(engine: nil) }
    engine?.stop()
    engine = nextEngine
    currentLoadedSource = source
    currentEngineFailed = false
    playingWithoutFrameBaselineMs = nil
    if !isAudioPlayback {
      videoReadyForControls = false
      updateVideoLoadingChrome()
      nextEngine.attachVideoContainer(videoView)
    }
    nextEngine.onStateChanged = { [weak self, weak nextEngine] state in
      guard let self, !self.closed, let nextEngine, self.engine === nextEngine else { return }
      self.handleEngineStateChange(state)
    }
    nextEngine.onTracksChanged = { [weak self, weak nextEngine] in
      guard let self, !self.closed, let nextEngine, self.engine === nextEngine else { return }
      self.applyTrackPreferencesIfReady()
    }
    nextEngine.load(
      source: source, isAudio: isAudioPlayback, startPositionMs: startPositionMs,
      autoPlay: autoPlay, aspectFill: isAspectFill, rate: currentPlaybackRate,
      subtitle: activeSubtitleFile)
    if !isAudioPlayback { pictureInPicture.bind(engine: nextEngine) }
  }

  /// 同步右上角更多菜单中的当前播放方式状态。
  private func updateRouteBadge() {
    if isAudioPlayback {
      playbackMenuButton?.menu = makeMusicMenu()
    } else {
      videoMoreButton.menu = makePlaybackMenu()
    }
  }

  /// 创建片尾自动播放下一集悬浮玻璃倒计时浮层（仅视频剧集队列使用）。
  private func configureUpNextOverlay() {
    upNextOverlay.translatesAutoresizingMaskIntoConstraints = false
    upNextOverlay.layer.cornerRadius = 20
    upNextOverlay.layer.cornerCurve = .continuous
    upNextOverlay.layer.borderWidth = 0.8
    upNextOverlay.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
    upNextOverlay.clipsToBounds = true
    upNextOverlay.alpha = 0
    upNextOverlay.isHidden = true
    upNextOverlay.accessibilityIdentifier = "video-playback-up-next"

    upNextHeaderLabel.text = L10n.text("即将播放下一集")
    upNextHeaderLabel.font = .systemFont(ofSize: 12, weight: .semibold)
    upNextHeaderLabel.textColor = UIColor.white.withAlphaComponent(0.72)

    upNextTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    upNextTitleLabel.textColor = .white
    upNextTitleLabel.numberOfLines = 2

    upNextCountdownLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    upNextCountdownLabel.textColor = UIColor.white.withAlphaComponent(0.76)

    var playConfig = UIButton.Configuration.filled()
    playConfig.baseBackgroundColor = .white
    playConfig.baseForegroundColor = .black
    playConfig.cornerStyle = .capsule
    playConfig.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
    playConfig.title = L10n.text("立即播放")
    playConfig.image = UIImage(systemName: "play.fill")
    playConfig.imagePadding = 6
    playConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
      pointSize: 11, weight: .semibold)
    upNextPlayButton.configuration = playConfig
    upNextPlayButton.accessibilityIdentifier = "video-playback-up-next-play"
    upNextPlayButton.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        self.cancelUpNextCountdown(markDismissed: false)
        self.playNextTrack()
      }, for: .touchUpInside)

    var cancelConfig = UIButton.Configuration.plain()
    cancelConfig.baseForegroundColor = UIColor.white.withAlphaComponent(0.86)
    cancelConfig.contentInsets = NSDirectionalEdgeInsets(
      top: 7, leading: 12, bottom: 7, trailing: 12)
    cancelConfig.title = L10n.text("取消")
    upNextCancelButton.configuration = cancelConfig
    upNextCancelButton.accessibilityIdentifier = "video-playback-up-next-cancel"
    upNextCancelButton.addAction(
      UIAction { [weak self] _ in self?.cancelUpNextCountdown(markDismissed: true) },
      for: .touchUpInside)

    let buttonsRow = UIStackView(arrangedSubviews: [upNextPlayButton, upNextCancelButton])
    buttonsRow.axis = .horizontal
    buttonsRow.alignment = .center
    buttonsRow.spacing = 8

    let contentStack = UIStackView(arrangedSubviews: [
      upNextHeaderLabel, upNextTitleLabel, upNextCountdownLabel, buttonsRow,
    ])
    contentStack.axis = .vertical
    contentStack.alignment = .leading
    contentStack.spacing = 6
    contentStack.setCustomSpacing(10, after: upNextCountdownLabel)
    contentStack.translatesAutoresizingMaskIntoConstraints = false

    upNextOverlay.contentView.addSubview(contentStack)
    view.addSubview(upNextOverlay)
    NSLayoutConstraint.activate([
      contentStack.leadingAnchor.constraint(
        equalTo: upNextOverlay.contentView.leadingAnchor, constant: 16),
      contentStack.trailingAnchor.constraint(
        equalTo: upNextOverlay.contentView.trailingAnchor, constant: -16),
      contentStack.topAnchor.constraint(equalTo: upNextOverlay.contentView.topAnchor, constant: 14),
      contentStack.bottomAnchor.constraint(
        equalTo: upNextOverlay.contentView.bottomAnchor, constant: -14),
      upNextOverlay.trailingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),
      upNextOverlay.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -16),
      upNextOverlay.widthAnchor.constraint(lessThanOrEqualToConstant: 290),
    ])
  }

  /// 展示 5 秒自动连播下一集倒计时浮层，倒计时结束自动切入下一集。
  private func presentUpNextCountdownIfNeeded() {
    guard !closed, !playingExtra, !isAudioPlayback, !upNextDismissedForCurrentItem,
      upNextTask == nil, trackSwitchTask == nil,
      queue.indices.contains(queueIndex + 1)
    else { return }
    let nextItem = queue[queueIndex + 1]
    upNextTitleLabel.text =
      nextItem.subtitle.map { "\($0) · \(nextItem.title)" } ?? nextItem.title
    upNextCountdownLabel.text = L10n.format("%d 秒后自动播放", 5)
    upNextOverlay.isHidden = false
    UIView.animate(withDuration: 0.24) {
      self.upNextOverlay.alpha = 1
      if !self.isLocked && self.view.bounds.height < 520 {
        self.lockTopButton.alpha = 0
      }
    }

    upNextTask = Task { [weak self] in
      for remaining in stride(from: 5, through: 1, by: -1) {
        guard let self, !Task.isCancelled, !self.closed else { return }
        self.upNextCountdownLabel.text = L10n.format("%d 秒后自动播放", remaining)
        try? await Task.sleep(for: .seconds(1))
      }
      guard let self, !Task.isCancelled, !self.closed else { return }
      self.upNextTask = nil
      self.hideUpNextOverlay()
      self.playNextTrack()
    }
  }

  /// 取消自动连播倒计时并隐藏浮层。
  private func cancelUpNextCountdown(markDismissed: Bool) {
    upNextTask?.cancel()
    upNextTask = nil
    if markDismissed { upNextDismissedForCurrentItem = true }
    hideUpNextOverlay()
  }

  /// 隐藏下一集倒计时浮层。
  private func hideUpNextOverlay() {
    guard !upNextOverlay.isHidden else { return }
    UIView.animate(withDuration: 0.18) {
      self.upNextOverlay.alpha = 0
    } completion: { _ in
      self.upNextOverlay.isHidden = true
      self.updateLockButtonVisibilityForOrientation()
    }
  }

  // MARK: - PlaybackEngine Callbacks

  /// 根据播放状态更新首帧、进度同步、片尾连播以及来源恢复。
  private func handleEngineStateChange(_ state: PlaybackEngineState) {
    guard !closed else { return }
    switch state {
    case .playing:
      hasPlayedCurrentItem = true
      if !splashScheduled && !isAudioPlayback {
        splashScheduled = true
        showPlaybackInfo(splash: true)
      }
      applyDefaultRateIfNeeded()
    case .opening, .idle:
      return
    case .ended:
      clearPlaybackInfo()
      handlePossiblePlaybackCompletion()
      return
    case .error:
      clearPlaybackInfo()
      handleEngineError()
      return
    case .paused:
      break
    }
    currentEngineFailed = false
    if !videoReadyForControls && !isAudioPlayback { updateRouteBadge() }
    videoReadyForControls = true
    loading.stopAnimating()
    updateVideoLoadingChrome()
    applyTrackPreferencesIfReady()
  }

  /// 沿用转码回原画和直连回代理的来源恢复。
  private func handleEngineError() {
    if quality != .original {
      let message = L10n.format("%dp 加载失败，已切回原画", quality.rawValue)
      qualityNotice = message
      restoreOriginal(message: message)
    } else if !tryFallbackFromStrmDirectToProxyIfNeeded() {
      finalizePlaybackLoadFailure()
    }
  }

  /// 所有来源均失败时结束缓冲态，并允许播放键重试。
  private func finalizePlaybackLoadFailure() {
    guard !closed else { return }
    currentEngineFailed = true
    videoReadyForControls = false
    loading.stopAnimating()
    updateVideoLoadingChrome()
    refreshPlaybackState()
    if !isAudioPlayback { showControls() }
    if presentedViewController == nil {
      let message =
        manifest.bluRayPlaylistID == nil
        ? "无法加载当前媒体流，请检查网络连接后重试。"
        : "无法播放此蓝光列表，请重试或选择其他列表。"
      showError(L10n.text(message))
    }
  }

  /// 判定是否已播至片尾并触发视频自动下一集倒计时或音乐自动切歌。
  private func handlePossiblePlaybackCompletion() {
    guard !playingExtra, hasPlayedCurrentItem, trackSwitchTask == nil, !resumeDecisionPending else {
      return
    }
    let duration = max(lastObservedDurationMs, engine?.durationMs ?? 0)
    let livePosition = engine?.currentTimeMs ?? 0
    let position = livePosition > 0 ? livePosition : lastObservedPositionMs
    let nearEnd =
      duration > 5_000
      && (position >= duration * 93 / 100 || (duration - position) <= 3_500)
    guard nearEnd else { return }
    reportPlaybackEvent(.finish, positionOverrideMs: duration > 0 ? duration : position)
    if isAudioPlayback {
      switch audioRepeatMode {
      case .one:
        engine?.seek(toMs: 0)
        lastObservedPositionMs = 0
        resumeApprovedSource()
        refreshPlaybackState()
      case .all:
        playNextTrack()
      case .off:
        if isAudioShuffleEnabled || queue.indices.contains(queueIndex + 1) {
          playNextTrack()
        }
      }
      return
    }
    guard queue.indices.contains(queueIndex + 1) else { return }
    presentUpNextCountdownIfNeeded()
  }

  /// 首次进入播放态时同步用户设置的默认倍速。
  private func applyDefaultRateIfNeeded() {
    guard !appliedDefaultRate, engine?.isPlaying == true else { return }
    appliedDefaultRate = true
    if abs(currentPlaybackRate - 1.0) >= 0.01 {
      engine?.rate = currentPlaybackRate
    }
  }

  /// 当内核轨道就绪时自动应用用户在详情页播前选择的音轨与字幕（或系统默认中文字幕偏好）。
  private func applyTrackPreferencesIfReady() {
    guard !isAudioPlayback, !closed, let engine, engine.isReady else { return }
    guard !appliedAudioSelection || !appliedSubtitleSelection else { return }

    let preference = trackMemory?.preference ?? PlaybackTrackPreference()
    let selection = pendingTrackSelection
    let tracks = engine.audioTracks
    if !appliedAudioSelection, !pickedAudio, !tracks.isEmpty {
      let preferred =
        selection?.manualAudio == true ? nil : preference.audioIndex(in: tracks.map(\.semantic))
      if let index = preferred ?? selection?.audioOrdinal, tracks.indices.contains(index) {
        appliedAudioSelection = true
        if !tracks[index].isSelected { engine.selectAudioTrack(id: tracks[index].id) }
      }
    }

    guard !appliedSubtitleSelection, !pickedSubtitle, !playingExtra else { return }
    let text = engine.subtitleTracks
    let external = manifest.subtitles
    let automatic = selection?.manualSubtitle != true
    // 显式烧录版已包含字幕画面，防止自动叠加另一份字幕。手动选择仍可用。
    let burnedIn =
      manifest.serverType == "local"
      && LocalPlaybackProfile(sourceID: manifest.mediaSourceId) == .burnedSubtitle
    if automatic && (burnedIn || preference.subtitleLanguage == "off") {
      appliedSubtitleSelection = true
      cancelPendingExternalSubtitleLoad()
      activeExternalSubtitleID = nil
      engine.deselectAllSubtitles()
      return
    }
    let preferChinese =
      UserDefaults.standard.object(forKey: "nativeV2.playback.preferChineseSub") as? Bool ?? true
    if automatic {
      let candidates =
        text.map(\.semantic)
        + external.map {
          PlaybackTrackPreference.Track(code: $0.language, label: $0.title)
        }
      if let index = preference.subtitleIndex(in: candidates, preferChinese: preferChinese) {
        appliedSubtitleSelection = true
        if index < text.count {
          cancelPendingExternalSubtitleLoad()
          activeExternalSubtitleID = nil
          if !text[index].isSelected { engine.selectSubtitleTrack(id: text[index].id) }
        } else {
          loadSubtitle(external[index - text.count], isAutoSelection: true)
        }
        return
      }
    }
    guard let selection else { return }
    if selection.subtitleDisabled {
      appliedSubtitleSelection = true
      engine.deselectAllSubtitles()
    } else if let id = selection.subtitleExternalID,
      let matched = external.first(where: { $0.subtitleId == id })
    {
      appliedSubtitleSelection = true
      loadSubtitle(matched, isAutoSelection: true)
    } else if let index = selection.subtitleOrdinal, text.indices.contains(index) {
      appliedSubtitleSelection = true
      engine.selectSubtitleTrack(id: text[index].id)
    }
  }

  /// 分开处理回前台时的授权校验和窗口激活后的画面恢复。
  private func configureAppLifecycleObservers() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAppDidEnterBackground),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil)
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAppWillEnterForeground),
      name: UIApplication.willEnterForegroundNotification,
      object: nil)
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAppDidBecomeActive),
      name: UIApplication.didBecomeActiveNotification,
      object: nil)
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAppWillTerminate),
      name: UIApplication.willTerminateNotification,
      object: nil)
  }

  /// 只记录普通视频会话，保留音乐和系统小窗原有的后台播放行为。
  @objc private func handleAppDidEnterBackground() {
    clearPlaybackInfo()
    guard !closed, !isAudioPlayback, !pictureInPicture.keepsPlaybackAlive else { return }
    backgroundVideoEngine = engine
    if hasPlayedCurrentItem { reportPlaybackEvent(.background) }
  }

  /// 切回前台时先检查休眠期间的截止时间。
  @objc private func handleAppWillEnterForeground() {
    guard playbackControl?.validate() != false else { return }
    guard !closed, let client else { return }
    PlaybackProgressReporter.shared.flushPendingStops(using: client)
  }

  /// 等内核退出后台音频模式后再检查视频，跳过系统弹窗等没有真正进后台的激活通知。
  @objc private func handleAppDidBecomeActive() {
    guard let video = backgroundVideoEngine else { return }
    backgroundVideoEngine = nil
    DispatchQueue.main.async { [weak self, weak video] in
      guard let video else { return }
      self?.reconcileVisibleVideo(video)
    }
  }

  /// 系统终止前结算已起播的条目。
  @objc private func handleAppWillTerminate() {
    guard !closed, hasPlayedCurrentItem else { return }
    reportPlaybackEvent(.stop)
  }

  /// 当前已选内嵌音轨的顺序索引，用于向 Emby / Jellyfin 上报音轨变更。
  private func selectedAudioTrackOrdinal() -> Int? {
    engine?.audioTracks.firstIndex(where: \.isSelected)
  }

  /// 当前已选字幕的顺序索引（`-1` 表示关闭字幕）。
  private func selectedSubtitleTrackOrdinal() -> Int? {
    if activeExternalSubtitleID != nil {
      return nil
    }
    if let index = engine?.subtitleTracks.firstIndex(where: \.isSelected) {
      return index
    }
    return -1
  }

  /// 通过共享 `PlaybackProgressPlanner` 驱动起播、播放心跳、暂停保活、Seek 防抖、切轨与终态停止上报。
  private func reportPlaybackEvent(
    _ trigger: PlaybackSyncTrigger,
    positionOverrideMs: Int? = nil,
    isPausedOverride: Bool? = nil
  ) {
    guard !playingExtra, let client, let server = manifest.server, !server.isEmpty else { return }
    let livePosition = engine?.currentTimeMs ?? 0
    let rawPos = positionOverrideMs ?? (livePosition > 0 ? livePosition : lastObservedPositionMs)
    let duration = max(lastObservedDurationMs, engine?.durationMs ?? 0)
    let paused =
      isPausedOverride ?? (trigger == .pause || trigger == .background || engine?.isPlaying != true)
    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
    let audioIdx = selectedAudioTrackOrdinal()
    let subtitleIdx = selectedSubtitleTrackOrdinal()
    let decision = PlaybackProgressPlanner.step(
      syncState,
      input: PlaybackSyncInput(
        trigger: trigger,
        nowMs: nowMs,
        positionMs: Int64(max(0, rawPos)),
        durationMs: duration > 0 ? Int64(duration) : nil,
        isPaused: paused,
        audioStreamIndex: audioIdx,
        subtitleStreamIndex: subtitleIdx
      )
    )
    syncState = decision.nextState
    guard decision.shouldReport else { return }
    PlaybackProgressReporter.shared.enqueueReport(
      client: client,
      itemId: itemId,
      server: server,
      mediaSourceId: manifest.mediaSourceId,
      decision: decision,
      playSessionId: server == LocalPlaybackOutbox.server || syncState.playSessionId.isEmpty
        ? manifest.playSessionId : syncState.playSessionId,
      durationMs: duration > 0 ? duration : nil,
      playMethod: quality == .original ? "DirectPlay" : "Transcode",
      audioStreamIndex: audioIdx,
      subtitleStreamIndex: subtitleIdx
    )
  }

  /// 当客户端直连（STRM / 局域网直连 / 外网直连）起播失败时，沿有序降级队列逐跳回退直至 `mp_proxy`。
  @discardableResult
  private func tryFallbackFromStrmDirectToProxyIfNeeded() -> Bool {
    guard !hasPlayedCurrentItem else { return false }
    if !remainingFallbackRoutes.isEmpty {
      guard routeFallbackTask == nil else { return true }
      let failedRoute = activeRoute
      let serverName = manifest.server
      routeFallbackTask = Task { [weak self] in
        guard let self else { return }
        defer { self.routeFallbackTask = nil }
        if let failedRoute, failedRoute.kind == .serverLan || failedRoute.kind == .serverWan {
          await PlaybackRouteResolver.shared.markRouteFailed(
            server: serverName, url: failedRoute.url)
        }
        while !self.remainingFallbackRoutes.isEmpty {
          guard !Task.isCancelled, !self.closed, !self.hasPlayedCurrentItem else { return }
          let nextCandidate = self.remainingFallbackRoutes.removeFirst()
          let target = await PlaybackRouteResolver.shared.preparePlayableTarget(
            for: nextCandidate, server: serverName)
          guard !Task.isCancelled, !self.closed, !self.hasPlayedCurrentItem else { return }
          guard let prepared = target,
            let fallbackSource = try? self.makePlaybackSource(
              url: prepared.url, customHeaders: prepared.headers, manifest: self.manifest)
          else { continue }
          self.activeRoute = prepared.route
          self.updateRouteBadge()
          do {
            try self.activateEngine(
              source: fallbackSource,
              startPositionMs: self.initialPlaybackPositionMs,
              autoPlay: !self.userPausedPlayback
            )
            return
          } catch {
            continue
          }
        }
        guard !Task.isCancelled, !self.closed, !self.hasPlayedCurrentItem else { return }
        self.finalizePlaybackLoadFailure()
      }
      return true
    }
    guard !didFallbackFromStrmDirect,
      manifest.canFallbackToProxy(strmDirectEnabled: isStrmDirectEnabled),
      let fallbackSource = try? makePlaybackSource(
        url: manifest.contentUrl, customHeaders: [:], manifest: manifest)
    else { return false }
    didFallbackFromStrmDirect = true
    activeRoute = PlaybackRouteCandidate(
      kind: .mpProxy,
      url: manifest.contentUrl.absoluteString,
      priority: 100,
      requiresSameOriginAuth: true
    )
    updateRouteBadge()
    do {
      try activateEngine(
        source: fallbackSource,
        startPositionMs: initialPlaybackPositionMs,
        autoPlay: !userPausedPlayback
      )
      return true
    } catch {
      return false
    }
  }

  /// 将已通过来源解析的地址交给同一播放引擎。
  private func makePlaybackSource(
    url: URL,
    customHeaders: [String: String] = [:],
    manifest: MediaPlaybackManifest? = nil
  ) throws -> EngineMediaSource {
    if let client {
      return try client.makeEngineSource(url: url, customHeaders: customHeaders, manifest: manifest)
    }
    guard url.isFileURL || ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
      throw MediaPlaybackError.unavailable
    }
    return EngineMediaSource(
      url: url, headers: customHeaders, isoImage: manifest?.isISOImage == true,
      probeDisc: manifest?.isStreamPointer == true, bluRayPlaylistID: manifest?.bluRayPlaylistID,
      bluRayDurationMs: manifest?.bluRayPlaylistID == nil ? nil : manifest?.durationMs)
  }

  /// 通过授权歌词地址下载 LRC 并将时间轴绑定到当前播放器。
  private func loadLyrics() {
    guard let lyricsURL = manifest.lyricsUrl, let client else {
      if lyricCues.isEmpty && !hasPlainLyrics {
        replaceLyrics(with: [])
      }
      return
    }
    lyricsTask?.cancel()
    lyricsTask = Task { [weak self] in
      guard let self else { return }
      do {
        let text = try await client.downloadLyrics(lyricsURL, itemId: self.itemId)
        guard !Task.isCancelled, !self.closed else { return }
        self.applyRawLyricsText(text)
      } catch {
        guard !Task.isCancelled, !self.closed else { return }
        if self.lyricCues.isEmpty && !self.hasPlainLyrics {
          self.replaceLyrics(with: [])
        }
      }
    }
  }

  /// 异步从音频文件或 HTTP Range 头部解析内嵌封面（FLAC/ID3/M4A/Ogg）与内嵌歌词，不阻塞起播。
  private func loadEmbeddedAudioMetadata() {
    guard isAudioPlayback else { return }
    let needsArt = artworkURL == nil && musicArtwork.image == nil
    let needsLyrics = lyricCues.isEmpty && !hasPlainLyrics
    let looksLikeRawFilename = Self.isRawAudioFilename(displayTitle)
    guard needsArt || needsLyrics || looksLikeRawFilename else { return }

    let targetURL = activeRoute.flatMap { URL(string: $0.url) } ?? manifest.contentUrl
    let customHeaders =
      (activeRoute?.headers.isEmpty == false ? activeRoute?.headers : nil)
      ?? manifest.streamHeaders(for: targetURL)
    let currentClient = client

    embeddedMetadataTask?.cancel()
    embeddedMetadataTask = Task { [weak self] in
      let parsed = await Self.fetchAndParseEmbeddedAudioMetadata(
        url: targetURL,
        customHeaders: customHeaders,
        client: currentClient
      )
      guard !Task.isCancelled, let self, !self.closed, let parsed else { return }

      // 1. 补全内嵌封面（仅当尚未展示封面时应用）
      if self.musicArtwork.image == nil,
        let coverData = parsed.coverData,
        let decoded = Self.decodeBoundedArtworkImage(coverData)
      {
        self.applyResolvedArtwork(decoded, animated: true)
      }

      // 2. 补全内嵌歌词（不覆盖已成功加载的外挂同步 LRC）
      if self.lyricCues.isEmpty, !self.hasPlainLyrics,
        let lyrics = parsed.lyrics, !lyrics.isEmpty
      {
        self.applyRawLyricsText(lyrics)
      }

      // 3. 若曲名为原始文件名或缺少艺人/专辑，使用内嵌标签补齐展示与锁屏信息
      var metadataChanged = false
      if Self.isRawAudioFilename(self.displayTitle), let tagTitle = parsed.title, !tagTitle.isEmpty
      {
        self.displayTitle = tagTitle
        self.musicTitleLabel.text = tagTitle
        self.musicMiniTitleLabel.text = tagTitle
        metadataChanged = true
      }
      let existingArtist =
        self.manifest.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let existingAlbum = self.manifest.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if existingArtist.isEmpty || existingAlbum.isEmpty {
        let resolvedArtist = existingArtist.isEmpty ? (parsed.artist ?? "") : existingArtist
        let resolvedAlbum = existingAlbum.isEmpty ? (parsed.album ?? "") : existingAlbum
        let parts = [resolvedArtist, resolvedAlbum].filter { !$0.isEmpty }
        if !parts.isEmpty {
          let sub = parts.joined(separator: " — ")
          self.musicArtistLabel.text = sub
          self.musicMiniSubtitleLabel.text = sub
          if !resolvedAlbum.isEmpty {
            self.titleLabel.text = resolvedAlbum
          }
          metadataChanged = true
        }
      }
      if metadataChanged {
        self.notifyMiniMusicStateIfNeeded()
        self.refreshNowPlayingInfo()
      }
    }
  }

  private static func isRawAudioFilename(_ title: String) -> Bool {
    let ext = (title.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).pathExtension
      .lowercased()
    guard !ext.isEmpty else { return false }
    return PlayableMediaFormat.isAudioExtension(ext)
  }

  nonisolated private static func decodeBoundedArtworkImage(_ data: Data) -> UIImage? {
    guard !data.isEmpty, data.count <= AudioEmbeddedMetadataParser.maxCoverBytes,
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      width <= 16_384, height <= 16_384, width * height <= 80_000_000,
      let cgImage = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 960,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { return nil }
    return UIImage(cgImage: cgImage)
  }

  nonisolated private static func fetchAndParseEmbeddedAudioMetadata(
    url: URL,
    customHeaders: [String: String],
    client: MediaPlaybackClient?
  ) async -> AudioEmbeddedMetadata? {
    let initialHead = 256 * 1024
    let maxHead = Int(AudioEmbeddedMetadataParser.maxRecommendedRangeBytes)
    let tailWindow = 512 * 1024

    if url.isFileURL {
      return await Task.detached(priority: .utility) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 4 else { return nil }
        try? handle.seek(toOffset: 0)
        guard var head = try? handle.read(upToCount: min(Int(fileSize), initialHead)),
          !head.isEmpty
        else { return nil }
        var parsed = AudioEmbeddedMetadataParser.parse(head: head)
        if let needed = parsed.neededHeadBytes, needed > UInt64(head.count),
          fileSize > UInt64(head.count)
        {
          let target = min(Int(fileSize), min(Int(needed), maxHead))
          if target > head.count {
            try? handle.seek(toOffset: UInt64(head.count))
            if let more = try? handle.read(upToCount: target - head.count), !more.isEmpty {
              head.append(more)
              parsed = AudioEmbeddedMetadataParser.parse(head: head)
            }
          }
        }
        if let neededTail = parsed.neededTailBytes, fileSize > UInt64(head.count) {
          let tailLen = min(fileSize, max(neededTail, UInt64(tailWindow)))
          let startOff = fileSize - tailLen
          try? handle.seek(toOffset: startOff)
          if let tail = try? handle.read(upToCount: Int(min(tailLen, 2 * 1024 * 1024))),
            !tail.isEmpty
          {
            parsed = AudioEmbeddedMetadataParser.parse(head: head, tail: tail)
          }
        }
        return parsed
      }.value
    }

    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
      return nil
    }

    func fetchRange(_ start: Int64, _ end: Int64) async -> (
      data: Data, totalSize: Int64?, isPartial: Bool
    )? {
      if let client {
        return await client.fetchByteRange(
          url, start: start, endInclusive: end, customHeaders: customHeaders)
      }
      var req = URLRequest(url: url)
      req.httpMethod = "GET"
      req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
      req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
      for (k, v) in customHeaders where !k.isEmpty && !v.isEmpty {
        req.setValue(v, forHTTPHeaderField: k)
      }
      guard let (data, response) = try? await URLSession.shared.data(for: req),
        let http = response as? HTTPURLResponse,
        http.statusCode == 206 || http.statusCode == 200,
        !data.isEmpty
      else { return nil }
      let isPartial = http.statusCode == 206
      var total: Int64?
      if let cr = http.value(forHTTPHeaderField: "Content-Range"), let slash = cr.lastIndex(of: "/")
      {
        total = Int64(cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines))
      }
      return (data, total, isPartial)
    }

    guard let first = await fetchRange(0, Int64(initialHead - 1)) else { return nil }
    var head = first.data
    var parsed = AudioEmbeddedMetadataParser.parse(head: head)

    if first.isPartial, let needed = parsed.neededHeadBytes, needed > UInt64(head.count) {
      let capped = min(Int64(needed), Int64(maxHead))
      let targetEnd = first.totalSize.map { min(capped, $0) } ?? capped
      if targetEnd > Int64(head.count),
        let more = await fetchRange(Int64(head.count), targetEnd - 1)
      {
        head.append(more.data)
        parsed = AudioEmbeddedMetadataParser.parse(head: head)
      }
    }

    if first.isPartial, let neededTail = parsed.neededTailBytes,
      let total = first.totalSize, total > Int64(head.count)
    {
      let tailLen = min(total, min(max(Int64(neededTail), Int64(tailWindow)), 2 * 1024 * 1024))
      let start = max(0, total - tailLen)
      if let tail = await fetchRange(start, total - 1) {
        parsed = AudioEmbeddedMetadataParser.parse(head: head, tail: tail.data)
      }
    }

    return parsed
  }

  /// 将原始歌词文本应用到舞台：优先解析带时间轴的同步 LRC，无时间轴时以纯文本内嵌歌词展示。
  private func applyRawLyricsText(_ text: String) {
    let cues = Self.parseLyrics(text)
    if !cues.isEmpty {
      replaceLyrics(with: cues)
      return
    }
    let plainLines = Self.parsePlainLyricsLines(text)
    if !plainLines.isEmpty {
      replacePlainLyrics(with: plainLines)
    } else if lyricCues.isEmpty && !hasPlainLyrics {
      replaceLyrics(with: [])
    }
  }

  private static func parsePlainLyricsLines(_ text: String) -> [String] {
    let metaPattern = try? NSRegularExpression(
      pattern: #"^\[(ti|ar|al|au|by|offset|re|ve|length):.*\]$"#,
      options: [.caseInsensitive]
    )
    return text.components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { line in
        guard !line.isEmpty else { return false }
        if let metaPattern {
          let range = NSRange(line.startIndex..<line.endIndex, in: line)
          if metaPattern.firstMatch(in: line, range: range) != nil { return false }
        }
        return true
      }
  }

  /// 展示无时间轴的纯文本内嵌歌词，避免误提示「暂无歌词」。
  private func replacePlainLyrics(with lines: [String]) {
    for arranged in lyricsStack.arrangedSubviews {
      lyricsStack.removeArrangedSubview(arranged)
      arranged.removeFromSuperview()
    }
    lyricCues = []
    lyricButtons.removeAll()
    activeLyricIndex = nil
    hasPlainLyrics = !lines.isEmpty
    guard !lines.isEmpty else {
      appendLyricPlaceholder(L10n.text("当前曲目暂未附带歌词"))
      return
    }
    musicLyricPreviewButton.isHidden = shouldUseCompactAudioLandscapeLayout && showsFullLyrics
    updateLyricPreview(lines.first ?? "")
    let hintLabel = UILabel()
    hintLabel.text = L10n.text("内嵌歌词（纯文本，无时间轴）")
    hintLabel.font = .systemFont(ofSize: 13, weight: .medium)
    hintLabel.textColor = UIColor.white.withAlphaComponent(0.55)
    hintLabel.numberOfLines = 1
    lyricsStack.addArrangedSubview(hintLabel)
    for line in lines {
      let label = UILabel()
      label.text = line
      label.font = .systemFont(ofSize: 18, weight: .medium)
      label.textColor = UIColor.white.withAlphaComponent(0.88)
      label.numberOfLines = 0
      label.textAlignment = .left
      lyricsStack.addArrangedSubview(label)
    }
  }

  /// 下载后端图片代理的单曲封面，并同步更新主封面、迷你头图、氛围背景与锁屏信息。
  private func loadArtwork() {
    guard let artworkURL, let client else { return }
    artworkTask?.cancel()
    artworkTask = Task { [weak self] in
      guard let self, let image = try? await client.downloadArtwork(artworkURL),
        !Task.isCancelled, !self.closed
      else { return }
      self.applyResolvedArtwork(image, animated: true)
    }
  }

  /// 将已解码的封面图统一应用至主封面、迷你头图、氛围背景与锁屏媒体信息。
  private func applyResolvedArtwork(_ image: UIImage, animated: Bool) {
    musicArtwork.image = image
    musicMiniArtwork.image = image
    musicArtwork.accessibilityValue = L10n.text("专辑封面已加载")
    musicArtworkPlaceholder.isHidden = true
    musicBackdropImageView.image = image
    if animated {
      UIView.animate(withDuration: 0.45) {
        self.musicBackdropImageView.alpha = 1
      }
    } else {
      musicBackdropImageView.alpha = 1
    }
    currentMiniArtworkImage = image
    nowPlayingArtwork = Self.makeNowPlayingArtwork(image)
    notifyMiniMusicStateIfNeeded()
    refreshNowPlayingInfo()
  }

  /// 锁屏服务会在后台队列请求同一张不可变封面图，避免闭包继承界面主线程隔离。
  nonisolated private static func makeNowPlayingArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
  }

  /// 解析 UTF-8/UTF-16 LRC 时间戳，支持同一歌词行的多个起始时间。
  private static func parseLyrics(_ text: String) -> [MediaPlaybackLyricCue] {
    guard
      let expression = try? NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    else { return [] }
    var cues: [MediaPlaybackLyricCue] = []
    for line in text.components(separatedBy: .newlines) {
      let fullRange = NSRange(line.startIndex..<line.endIndex, in: line)
      let matches = expression.matches(in: line, range: fullRange)
      guard !matches.isEmpty, let lastMatch = matches.last,
        let textRange = Range(
          NSRange(
            location: lastMatch.range.location + lastMatch.range.length,
            length: fullRange.length - lastMatch.range.location - lastMatch.range.length), in: line)
      else { continue }
      let lyric = String(line[textRange]).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !lyric.isEmpty else { continue }
      for match in matches {
        guard let minuteRange = Range(match.range(at: 1), in: line),
          let secondRange = Range(match.range(at: 2), in: line),
          let minutes = Double(line[minuteRange]), let seconds = Double(line[secondRange])
        else { continue }
        let fraction: Double
        if let fractionRange = Range(match.range(at: 3), in: line) {
          fraction = Double("0.\(line[fractionRange])") ?? 0
        } else {
          fraction = 0
        }
        cues.append(MediaPlaybackLyricCue(time: minutes * 60 + seconds + fraction, text: lyric))
      }
    }
    return cues.sorted { $0.time < $1.time }
  }

  /// 用可点按歌词行替换加载状态，并按时间顺序重置高亮位置。
  private func replaceLyrics(with cues: [MediaPlaybackLyricCue]) {
    for arranged in lyricsStack.arrangedSubviews {
      lyricsStack.removeArrangedSubview(arranged)
      arranged.removeFromSuperview()
    }
    lyricCues = cues
    lyricButtons.removeAll()
    activeLyricIndex = nil
    hasPlainLyrics = false
    guard !cues.isEmpty else {
      musicLyricPreviewButton.isHidden = true
      appendLyricPlaceholder(L10n.text("当前曲目暂未附带歌词"))
      return
    }
    musicLyricPreviewButton.isHidden = shouldUseCompactAudioLandscapeLayout && showsFullLyrics
    updateLyricPreview(cues.first?.text ?? "")
    for (index, cue) in cues.enumerated() {
      let button = UIButton(type: .system)
      button.setTitle(cue.text, for: .normal)
      button.titleLabel?.font = .systemFont(ofSize: 20, weight: .semibold)
      button.titleLabel?.numberOfLines = 0
      button.titleLabel?.textAlignment = .left
      button.contentHorizontalAlignment = .leading
      button.tintColor = .white
      button.setTitleColor(UIColor.white.withAlphaComponent(0.42), for: .normal)
      button.accessibilityIdentifier = "playback-lyric-line-\(index)"
      button.accessibilityLabel = cue.text
      button.addAction(UIAction { [weak self] _ in self?.seekToLyric(index) }, for: .touchUpInside)
      lyricsStack.addArrangedSubview(button)
      lyricButtons.append(button)
    }
    refreshLyrics(currentMilliseconds: engine?.currentTimeMs ?? 0)
  }

  /// 更新封面模式下的单行动态歌词预览胶囊。
  private func updateLyricPreview(_ text: String) {
    guard var config = musicLyricPreviewButton.configuration else { return }
    var attrs = AttributeContainer()
    attrs.font = .systemFont(ofSize: 13.5, weight: .medium)
    config.attributedTitle = AttributedString(text, attributes: attrs)
    config.titleLineBreakMode = .byTruncatingTail
    musicLyricPreviewButton.configuration = config
  }

  /// 按播放时间高亮当前歌词，同步更新封面模式预览条并将活跃行平滑滚动到歌词舞台中上方。
  private func refreshLyrics(currentMilliseconds: Int) {
    guard isAudioPlayback, !lyricCues.isEmpty else { return }
    let seconds = Double(max(0, currentMilliseconds)) / 1000
    let nextIndex = lyricCues.lastIndex { $0.time <= seconds }
    guard nextIndex != activeLyricIndex else { return }
    activeLyricIndex = nextIndex
    if let nextIndex, lyricCues.indices.contains(nextIndex) {
      updateLyricPreview(lyricCues[nextIndex].text)
    }
    for (index, button) in lyricButtons.enumerated() {
      let active = index == nextIndex
      button.alpha = active ? 1.0 : 0.55
      button.accessibilityValue = active ? L10n.text("当前播放") : nil
      button.setTitleColor(active ? .white : UIColor.white.withAlphaComponent(0.60), for: .normal)
      button.titleLabel?.font = .systemFont(
        ofSize: active ? 23 : 18,
        weight: active ? .bold : .medium)
    }
    guard showsFullLyrics, let nextIndex, lyricButtons.indices.contains(nextIndex) else { return }
    lyricsScroll.layoutIfNeeded()
    let button = lyricButtons[nextIndex]
    let maxOffset = max(0, lyricsScroll.contentSize.height - lyricsScroll.bounds.height)
    let targetY = min(maxOffset, max(0, button.frame.midY - lyricsScroll.bounds.height * 0.36))
    lyricsScroll.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
  }

  /// 用户点选歌词时跳转到该句的 LRC 时间戳。
  private func seekToLyric(_ index: Int) {
    guard lyricCues.indices.contains(index), engine?.isSeekable == true else { return }
    let target = Int(lyricCues[index].time * 1000)
    engine?.seek(toMs: target)
    lastObservedPositionMs = target
    reportPlaybackEvent(.seek, positionOverrideMs: target)
    refreshLyrics(currentMilliseconds: target)
    refreshPlaybackState()
  }

  /// 订阅系统中断和音频路由变化，后台激活期间同样接收。
  private func observeAudioSession() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: AVAudioSession.sharedInstance())
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioRouteChange(_:)),
      name: AVAudioSession.routeChangeNotification,
      object: AVAudioSession.sharedInstance())
  }

  /// 从系统通知提取值类型参数，交由主线程按顺序处理播放器状态。
  @objc nonisolated private func handleAudioInterruption(_ notification: Notification) {
    guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else {
      return
    }
    let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
    DispatchQueue.main.async { [weak self] in
      self?.applyAudioInterruption(type: type, options: options)
    }
  }

  /// 系统音频会话中断时暂停，仅在系统允许时接续原播放意图。
  private func applyAudioInterruption(type rawType: UInt, options rawOptions: UInt) {
    guard !closed, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
    switch type {
    case .began:
      let expectsPlayback = engine?.isPlaying ?? !userPausedPlayback
      interruption.begin(wasPlaying: expectsPlayback || pendingAudioResume != nil)
      pendingAudioResume = nil
      engine?.pause()
      playbackControl?.pause()
      showControls()
    case .ended:
      let wasInterrupted = interruption.isInterrupted
      let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
      if interruption.end(systemAllowsResume: options.contains(.shouldResume)) {
        resumeAfterAudioInterruption()
      } else if wasInterrupted && engine == nil {
        userPausedPlayback = true
      }
    @unknown default:
      pendingAudioResume = nil
      _ = interruption.end(systemAllowsResume: false)
    }
  }

  /// 激活完成后复核中断代次，避免已暂停、重新中断或已退出的播放器被恢复。
  private func resumeAfterAudioInterruption() {
    let request = UUID()
    pendingAudioResume = request
    MediaPlaybackAudioSessions.shared.activate(owner: audioSessionOwner) { [weak self] activated in
      guard let self, !self.closed, self.pendingAudioResume == request else { return }
      self.pendingAudioResume = nil
      if activated {
        self.resumeCurrentSource()
        if !self.isAudioPlayback && self.engine != nil { self.updateIdleTimerDisabled(true) }
      } else {
        self.showError(L10n.text("无法恢复系统音频会话，请手动继续播放。"))
      }
    }
  }

  /// 音频路由通知可能在后台发出，耳机断开后的界面与播放状态统一在主线程更新。
  @objc nonisolated private func handleAudioRouteChange(_ notification: Notification) {
    guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
      AVAudioSession.RouteChangeReason(rawValue: rawReason) == .oldDeviceUnavailable
    else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.closed else { return }
      self.interruption.cancelResume()
      self.pendingAudioResume = nil
      self.userPausedPlayback = true
      self.engine?.pause()
      self.playbackControl?.pause()
      self.showControls()
    }
  }

  /// 将播放、暂停和拖动命令接入 iOS 锁屏及耳机控制。
  private func configureRemoteCommands() {
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.addTarget(self, action: #selector(remotePlay))
    center.pauseCommand.addTarget(self, action: #selector(remotePause))
    center.togglePlayPauseCommand.addTarget(self, action: #selector(remoteToggle))
    center.changePlaybackPositionCommand.addTarget(self, action: #selector(remoteSeek(_:)))
    center.skipForwardCommand.preferredIntervals = [10]
    center.skipForwardCommand.addTarget(self, action: #selector(remoteForward))
    center.skipBackwardCommand.preferredIntervals = [10]
    center.skipBackwardCommand.addTarget(self, action: #selector(remoteBackward))
    center.nextTrackCommand.addTarget(self, action: #selector(remoteNextTrack))
    center.previousTrackCommand.addTarget(self, action: #selector(remotePreviousTrack))
    center.playCommand.isEnabled = true
    center.pauseCommand.isEnabled = true
    center.togglePlayPauseCommand.isEnabled = true
    center.changePlaybackPositionCommand.isEnabled = true
    center.skipForwardCommand.isEnabled = !isAudioPlayback
    center.skipBackwardCommand.isEnabled = !isAudioPlayback
    center.nextTrackCommand.isEnabled = queue.indices.contains(queueIndex + 1)
    center.previousTrackCommand.isEnabled = queueIndex > 0
    refreshNowPlayingInfo()
  }

  /// 创建采用系统材质、轻描边和 SF Symbols 的圆形玻璃控制键。
  private func makeGlassButton(
    symbol: String, accessibility: String, diameter: CGFloat, pointSize: CGFloat
  ) -> UIButton {
    let button = UIButton(type: .system)
    configureGlassButton(
      button, symbol: symbol, accessibility: accessibility, diameter: diameter,
      pointSize: pointSize)
    return button
  }

  /// 创建与顶部按钮视觉尺寸严格一致的系统隔空播放选择器容器（44pt 触控槽内居中 22pt 图标）。
  private func makeVideoAirPlayControl(diameter: CGFloat) -> UIView {
    let container = UIView()
    container.translatesAutoresizingMaskIntoConstraints = false
    container.backgroundColor = .clear

    let picker = AVRoutePickerView()
    picker.translatesAutoresizingMaskIntoConstraints = false
    picker.prioritizesVideoDevices = true
    picker.tintColor = UIColor.white.withAlphaComponent(0.92)
    picker.activeTintColor = .systemCyan
    picker.backgroundColor = .clear
    picker.accessibilityIdentifier = "video-playback-airplay"
    picker.accessibilityLabel = L10n.text("投屏与隔空播放")
    videoAirPlayPicker = picker

    container.addSubview(picker)
    let tap = UITapGestureRecognizer(target: self, action: #selector(handleAirPlayContainerTap))
    container.addGestureRecognizer(tap)

    NSLayoutConstraint.activate([
      container.widthAnchor.constraint(equalToConstant: diameter),
      container.heightAnchor.constraint(equalToConstant: diameter),
      picker.centerXAnchor.constraint(equalTo: container.centerXAnchor),
      picker.centerYAnchor.constraint(equalTo: container.centerYAnchor),
      picker.widthAnchor.constraint(equalToConstant: 22),
      picker.heightAnchor.constraint(equalToConstant: 22),
    ])
    return container
  }

  @objc private func handleAirPlayContainerTap() {
    triggerVideoAirPlayPicker()
  }

  /// 竖屏更多菜单中触发系统隔空播放路由选择器。
  private func triggerVideoAirPlayPicker() {
    guard let picker = videoAirPlayPicker else { return }
    for subview in picker.subviews {
      if let button = subview as? UIButton {
        button.sendActions(for: .touchUpInside)
        return
      }
    }
  }

  /// 为指定控件设置磨砂玻璃背景、边线、图标尺寸和固定触控区域。
  private func configureGlassButton(
    _ button: UIButton, symbol: String, accessibility: String, diameter: CGFloat,
    pointSize: CGFloat
  ) {
    button.translatesAutoresizingMaskIntoConstraints = false
    button.accessibilityLabel = accessibility
    styleAsGlassButton(button, symbol: symbol, diameter: diameter, pointSize: pointSize)
  }

  /// 对齐系统画中画的圆形玻璃按钮；新系统使用原生玻璃并仅通过 `UIButton.Configuration` 管理图标，避免旧版 `setImage` 残留覆盖动态切换的符号。
  private func styleAsGlassButton(
    _ button: UIButton, symbol: String, diameter: CGFloat, pointSize: CGFloat
  ) {
    button.translatesAutoresizingMaskIntoConstraints = false
    button.tintColor = .white
    if #available(iOS 26.0, *) {
      var configuration = UIButton.Configuration.glass()
      configuration.cornerStyle = .capsule
      configuration.baseForegroundColor = .white
      configuration.image = UIImage(systemName: symbol)
      configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
        pointSize: pointSize, weight: .semibold)
      button.configuration = configuration
      NSLayoutConstraint.activate([
        button.widthAnchor.constraint(equalToConstant: diameter),
        button.heightAnchor.constraint(equalToConstant: diameter),
      ])
      return
    }
    button.setImage(
      UIImage(systemName: symbol)?.withConfiguration(
        UIImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)), for: .normal)
    button.backgroundColor = UIColor.black.withAlphaComponent(0.24)
    button.layer.cornerRadius = diameter / 2
    button.layer.cornerCurve = .continuous
    button.layer.borderWidth = 0.8
    button.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
    button.clipsToBounds = true
    button.setPreferredSymbolConfiguration(
      UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold), forImageIn: .normal)

    let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    material.isUserInteractionEnabled = false
    material.translatesAutoresizingMaskIntoConstraints = false
    button.insertSubview(material, at: 0)
    if let imageView = button.imageView { button.bringSubviewToFront(imageView) }
    if let titleLabel = button.titleLabel { button.bringSubviewToFront(titleLabel) }
    NSLayoutConstraint.activate([
      material.leadingAnchor.constraint(equalTo: button.leadingAnchor),
      material.trailingAnchor.constraint(equalTo: button.trailingAnchor),
      material.topAnchor.constraint(equalTo: button.topAnchor),
      material.bottomAnchor.constraint(equalTo: button.bottomAnchor),
      button.widthAnchor.constraint(equalToConstant: diameter),
      button.heightAnchor.constraint(equalToConstant: diameter),
    ])
  }

  /// 当前分卷作品在整季队列中的实际下标，普通分集与音乐不累计时长。
  private var multipartQueueIndices: [Int] {
    guard !isAudioPlayback, queue.indices.contains(queueIndex),
      let group = queue[queueIndex].partGroupID
    else { return [] }
    return queue.indices.filter { queue[$0].partGroupID == group }
  }

  /// 用运行时长替换当前段估计，所有段时长已知时才生成累计时间轴。
  private func multipartTimeline(duration: Int) -> MultipartPlaybackTimeline? {
    let indices = multipartQueueIndices
    guard let index = indices.firstIndex(of: queueIndex) else { return nil }
    return MultipartPlaybackTimeline(
      durations: indices.map { queue[$0].durationMs }, index: index, currentDurationMs: duration)
  }

  /// 以当前解码状态更新进度、可用轨道、锁屏信息和本地续播点。
  private func refreshPlaybackState() {
    guard !closed else { return }
    episodeListButton.accessibilityLabel = L10n.text(multipartQueueIndices.isEmpty ? "选集" : "选段")
    let current = max(0, engine?.currentTimeMs ?? 0)
    let duration = max(0, engine?.durationMs ?? 0)
    let isPlaying = engine?.isPlaying == true
    let timeline = multipartTimeline(duration: duration)
    let offset = timeline?.offsetMs ?? 0
    let displayDuration = timeline?.durationMs ?? duration
    if !isAudioPlayback {
      positionSlider.chapters = validVideoChapters()
      positionSlider.timelineOffsetMs = offset
      positionSlider.durationMs = displayDuration
    }

    if !isScrubbing {
      positionSlider.isEnabled = (engine?.isSeekable == true) && duration > 0
      let progressValue =
        displayDuration > 0 ? min(1, Double(current + offset) / Double(displayDuration)) : 0
      lastKnownProgress = progressValue
      positionSlider.value = Float(progressValue)
      updateTimeLabels(current: current, duration: duration)
    }

    updatePlayButtonSymbol(isPlaying: isPlaying)
    if isAudioPlayback {
      updateMusicArtworkScale(isPlaying: isPlaying)
      notifyMiniMusicStateIfNeeded()
    } else {
      pictureInPicture.refresh()
      updateIdleTimerDisabled(isPlaying && !pictureInPicture.keepsPlaybackAlive)
      danmakuOverlay.syncPlayback(
        positionMs: current,
        isPlaying: isPlaying,
        playbackRate: Double(engine?.rate ?? currentPlaybackRate)
      )
    }
    if isPlaying || current > 0 { loading.stopAnimating() }
    if !isAudioPlayback {
      let window = PlaybackSkipWindow.current(
        positionMs: current, chapters: validVideoChapters().map { ($0.startMs, $0.title) })
      if skipWindow != window {
        skipWindow = window
        skipButton.configuration?.title = window?.label
      }
      skipButton.isHidden = window == nil || isLocked || isScrubbing || !isPlaying
    }
    if current > 0 { lastObservedPositionMs = current }
    if duration > 0 { lastObservedDurationMs = duration }
    if isPlaying {
      hasPlayedCurrentItem = true
      if !isAudioPlayback, let engine {
        if engine.hasRenderedFrame {
          playingWithoutFrameBaselineMs = nil
        } else if !PlaybackEnginePreferences.forcesSoftwareDecoding && !engine.isUsingSoftwareDecode
        {
          if let baseline = playingWithoutFrameBaselineMs {
            if current < baseline {
              playingWithoutFrameBaselineMs = current
            } else if current - baseline >= 1_800 {
              playingWithoutFrameBaselineMs = nil
              if engine.retryWithSoftwareDecode(fromPositionMs: current) {
                videoReadyForControls = false
                loading.startAnimating()
                updateVideoLoadingChrome()
              }
            }
          } else {
            playingWithoutFrameBaselineMs = current
          }
        }
      }
      applyDefaultRateIfNeeded()
      applyTrackPreferencesIfReady()
      reportPlaybackEvent(.tick, positionOverrideMs: current, isPausedOverride: false)
    } else if hasPlayedCurrentItem && !resumeDecisionPending {
      playingWithoutFrameBaselineMs = nil
      // 暂停态也持续由状态机驱动 12s 保活心跳及 15 分钟自动释放会话
      reportPlaybackEvent(
        .tick, positionOverrideMs: current > 0 ? current : lastObservedPositionMs,
        isPausedOverride: true)
    } else {
      playingWithoutFrameBaselineMs = nil
    }

    if !isAudioPlayback {
      let hasQueue = queue.count > 1
      prevEpisodeButton.isHidden = !hasQueue
      nextEpisodeButton.isHidden = !hasQueue
      episodeListButton.isHidden = !hasQueue
      if !isPlaying && hasPlayedCurrentItem && duration > 5_000
        && (current >= duration - 1_500) && queue.indices.contains(queueIndex + 1)
      {
        presentUpNextCountdownIfNeeded()
      }
    }

    refreshQueueControls(current: current)
    refreshNowPlayingInfo(current: current, duration: duration)
    if isAudioPlayback { refreshLyrics(currentMilliseconds: current) }
    offerResumeIfNeeded(duration: duration)

    if isPlaying {
      if controlsVisible, !isLocked, hideControlsTask == nil { scheduleControlsHide() }
    } else {
      hideControlsTask?.cancel()
      hideControlsTask = nil
    }

    if !playingExtra, !resumeDecisionPending, savedProgress == nil {
      if current > 0, duration > 0, current < duration * 95 / 100 {
        UserDefaults.standard.set(current, forKey: progressKey)
      } else if duration > 0, current >= duration * 95 / 100 {
        UserDefaults.standard.removeObject(forKey: progressKey)
      }
    }
  }

  /// 更新已播时长与总时长/剩余时长标签。
  private func updateTimeLabels(current: Int, duration: Int) {
    let timeline = multipartTimeline(duration: duration)
    setTimeLabels(
      current: current + (timeline?.offsetMs ?? 0), duration: timeline?.durationMs ?? duration)
  }

  /// 将已转换的累计或单段时间写入标签，拖动预览不改变段内播放进度。
  private func setTimeLabels(current: Int, duration: Int) {
    elapsedLabel.text = Self.format(milliseconds: current)
    if showRemainingTime && duration > 0 {
      durationLabel.text = "-\(Self.format(milliseconds: max(0, duration - current)))"
    } else {
      durationLabel.text = Self.format(milliseconds: duration)
    }
  }

  /// 点按右侧时长标签切换显示「总时长」或「剩余时长」。
  @objc private func toggleRemainingTime() {
    showRemainingTime.toggle()
    let current = max(0, engine?.currentTimeMs ?? 0)
    let duration = max(0, engine?.durationMs ?? 0)
    updateTimeLabels(current: current, duration: duration)
  }

  /// 自动恢复上次续播点，并展示非阻塞 6 秒顶部胶囊与「从头开始」按钮。
  private func offerResumeIfNeeded(duration: Int) {
    guard !playingExtra, !resumePromptShown, duration > 0, let saved = savedProgress else { return }
    guard saved < duration * 95 / 100 else {
      savedProgress = nil
      UserDefaults.standard.removeObject(forKey: progressKey)
      return
    }
    guard playbackDidAppear, view.window != nil, !closed else { return }
    resumePromptShown = true
    resumeDecisionPending = false
    savedProgress = nil
    engine?.seek(toMs: saved)
    lastObservedPositionMs = saved
    if !userPausedPlayback && engine?.isPlaying != true {
      engine?.play()
    }
    presentResumeBanner(atMs: saved)
  }

  /// 展示非阻塞续播提示胶囊，6 秒后自动淡出。
  private func presentResumeBanner(atMs positionMs: Int) {
    resumeBannerTask?.cancel()
    resumeBannerLabel.text = L10n.format("已从 %@ 继续播放", Self.format(milliseconds: positionMs))
    resumeBannerView.isHidden = false
    view.bringSubviewToFront(resumeBannerView)
    UIView.animate(withDuration: 0.22) {
      self.resumeBannerView.alpha = 1
    }
    resumeBannerTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(6))
      guard !Task.isCancelled, let self else { return }
      self.dismissResumeBanner()
    }
  }

  /// 收起顶部非阻塞续播提示胶囊。
  private func dismissResumeBanner() {
    resumeBannerTask?.cancel()
    resumeBannerTask = nil
    guard !resumeBannerView.isHidden else { return }
    UIView.animate(
      withDuration: 0.22,
      animations: {
        self.resumeBannerView.alpha = 0
      },
      completion: { [weak self] _ in
        guard let self, self.resumeBannerView.alpha < 0.05 else { return }
        self.resumeBannerView.isHidden = true
      })
  }

  /// 点击续播胶囊中的「从头开始」后重置进度并立即从片头播放。
  private func restartFromBeginningFromBanner() {
    dismissResumeBanner()
    UserDefaults.standard.removeObject(forKey: progressKey)
    savedProgress = nil
    resumeDecisionPending = false
    engine?.seek(toMs: 0)
    lastObservedPositionMs = 0
    if engine?.isPlaying != true {
      userPausedPlayback = false
      engine?.play()
    }
    reportPlaybackEvent(.seek, positionOverrideMs: 0)
    refreshPlaybackState()
  }

  /// 根据当前播放状态更新锁屏标题、时长、进度和播放按钮状态。
  private func refreshNowPlayingInfo(current: Int? = nil, duration: Int? = nil) {
    let current = current ?? max(0, engine?.currentTimeMs ?? 0)
    let duration = duration ?? max(0, engine?.durationMs ?? 0)
    let playing = engine?.isPlaying == true
    let rate = engine?.rate ?? currentPlaybackRate
    var information: [String: Any] = [
      MPMediaItemPropertyTitle: displayTitle,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(current) / 1000,
      MPMediaItemPropertyPlaybackDuration: Double(duration) / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? rate : 0,
      MPNowPlayingInfoPropertyMediaType:
        (isAudioPlayback ? MPNowPlayingInfoMediaType.audio : .video).rawValue,
    ]
    if isAudioPlayback {
      information[MPMediaItemPropertyArtist] = manifest.artist
      information[MPMediaItemPropertyAlbumTitle] = manifest.album
      if let nowPlayingArtwork { information[MPMediaItemPropertyArtwork] = nowPlayingArtwork }
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = information
    MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
  }

  /// 用户点击主播放按钮时切换播放状态并恢复控制栏。
  private func togglePlayback() {
    interruption.cancelResume()
    if pendingAudioResume != nil {
      _ = remotePause()
      return
    }
    guard let engine, !interruption.isInterrupted else {
      showControls()
      return
    }
    if engine.isReady ? engine.isPlaying : engine.wantsPlayback {
      userPausedPlayback = true
      engine.pause()
      playbackControl?.pause()
      reportPlaybackEvent(.pause, isPausedOverride: true)
    } else {
      userPausedPlayback = false
      cancelUpNextCountdown(markDismissed: false)
      resumeCurrentSource()
      reportPlaybackEvent(.resume, isPausedOverride: false)
    }
    refreshPlaybackState()
    if !isAudioPlayback { showControls() }
  }

  /// 结束的媒体从头重播，失败的媒体从记录位置重新载入。
  private func resumeCurrentSource() {
    if let playbackControl {
      playbackControl.resume { [weak self] in
        guard let self, !self.closed, !self.userPausedPlayback else { return }
        self.resumeApprovedSource()
      }
    } else {
      resumeApprovedSource()
    }
  }

  /// 仅在持有有效授权时交给播放引擎恢复。
  private func resumeApprovedSource() {
    if currentEngineFailed || engine?.isEnded == true, let source = currentLoadedSource {
      let position = currentEngineFailed ? lastObservedPositionMs : 0
      do {
        try activateEngine(source: source, startPositionMs: position, autoPlay: true)
      } catch {
        finalizePlaybackLoadFailure()
      }
    } else {
      engine?.play()
      if !isAudioPlayback { updateIdleTimerDisabled(true) }
    }
  }

  /// 在可 seek 的媒体中按秒数跳转，并可选展示双点/按钮快进退 HUD 胶囊。
  private func skip(seconds: Int, showHud: Bool = false) {
    guard engine?.isSeekable == true else { return }
    let current = engine?.currentTimeMs ?? 0
    let duration = max(0, engine?.durationMs ?? 0)
    let target =
      duration > 0
      ? min(duration, max(0, current + seconds * 1000)) : max(0, current + seconds * 1000)
    engine?.seek(toMs: target)
    lastObservedPositionMs = target
    reportPlaybackEvent(.seek, positionOverrideMs: target)
    if showHud && !isAudioPlayback {
      presentSeekHud(seconds < 0 ? "« \(abs(seconds)) 秒" : "\(seconds) 秒 »")
    }
    if !isAudioPlayback && !isLocked { showControls() }
  }

  /// 展示短暂的快进/快退或状态悬浮反馈胶囊（若外挂字幕仍在加载且本次提示结束，自动恢复加载胶囊）。
  private func presentSeekHud(_ text: String, holdMilliseconds: Int = 900) {
    seekHudTask?.cancel()
    seekHudLabel.text = "  \(text)  "
    UIView.animate(withDuration: 0.14) { self.seekHudLabel.alpha = 1 }
    seekHudTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(holdMilliseconds))
      guard !Task.isCancelled, let self else { return }
      if self.loadingExternalSubtitleID != nil && !self.isAudioPlayback {
        self.seekHudLabel.text = "  \(L10n.text("正在加载外挂字幕…"))  "
        UIView.animate(withDuration: 0.14) { self.seekHudLabel.alpha = 1 }
      } else {
        UIView.animate(withDuration: 0.25) { self.seekHudLabel.alpha = 0 }
      }
    }
  }

  /// 在慢速外挂字幕（如实时字体子集化）下载期间展示非阻塞悬浮提示。
  private func presentSubtitleLoadingHud() {
    guard !isAudioPlayback else { return }
    seekHudTask?.cancel()
    seekHudTask = nil
    seekHudLabel.text = "  \(L10n.text("正在加载外挂字幕…"))  "
    UIView.animate(withDuration: 0.14) { self.seekHudLabel.alpha = 1 }
  }

  /// 取消进行中的外挂字幕下载并收起加载提示。
  private func cancelPendingExternalSubtitleLoad() {
    subtitleTask?.cancel()
    subtitleTask = nil
    let wasLoading = loadingExternalSubtitleID != nil
    loadingExternalSubtitleID = nil
    if wasLoading {
      seekHudTask?.cancel()
      seekHudTask = nil
      UIView.animate(withDuration: 0.2) { self.seekHudLabel.alpha = 0 }
    }
  }

  /// 三区双击手势：左侧 30% 后退 10 秒、中间 40% 播放/暂停、右侧 30% 前进 10 秒。
  @objc private func handleVideoDoubleTap(_ gesture: UITapGestureRecognizer) {
    guard !isAudioPlayback, !isLocked else { return }
    let width = max(1, view.bounds.width)
    let ratio = gesture.location(in: view).x / width
    if ratio < 0.30 {
      skip(seconds: -10, showHud: true)
    } else if ratio > 0.70 {
      skip(seconds: 10, showHud: true)
    } else {
      togglePlayback()
      let isPlayingNow = engine?.isPlaying == true || engine?.wantsPlayback == true
      presentSeekHud(isPlayingNow ? L10n.text("继续播放") : L10n.text("已暂停"), holdMilliseconds: 800)
    }
  }

  /// 方向锁定滑动手势：水平滑动调节进度，左半屏垂直滑动调节亮度，右半屏垂直滑动调节系统音量。
  @objc private func handleVideoPan(_ gesture: UIPanGestureRecognizer) {
    guard !isAudioPlayback, !isLocked, !closed, videoReadyForControls else {
      cancelActiveVideoPan()
      return
    }
    let translation = gesture.translation(in: view)
    switch gesture.state {
    case .began:
      videoPanMode = .none
      videoPanStartLocation = gesture.location(in: view)
      videoPanStartPositionMs = max(0, engine?.currentTimeMs ?? lastObservedPositionMs)
      videoPanPreviewTargetMs = nil
      videoPanStartBrightness = view.window?.windowScene?.screen.brightness ?? 0.5
      videoPanStartVolume =
        systemVolumeSlider?.value ?? AVAudioSession.sharedInstance().outputVolume
    case .changed:
      if videoPanMode == .none {
        guard hypot(translation.x, translation.y) >= 10 else { return }
        if abs(translation.x) > abs(translation.y) {
          guard engine?.isSeekable == true, (engine?.durationMs ?? 0) > 0 else { return }
          videoPanMode = .seek
          isScrubbing = true
          hideControlsTask?.cancel()
          hideControlsTask = nil
        } else if videoPanStartLocation.x < view.bounds.midX {
          videoPanMode = .brightness
        } else {
          videoPanMode = .volume
        }
      }
      switch videoPanMode {
      case .none:
        break
      case .seek:
        let duration = max(1, engine?.durationMs ?? 0)
        let spanMs = min(180_000, max(60_000, duration / 4))
        let deltaMs = Int((Double(translation.x) / max(280, Double(view.bounds.width))) * Double(spanMs))
        let targetMs = max(0, min(duration, videoPanStartPositionMs + deltaMs))
        videoPanPreviewTargetMs = targetMs
        let deltaSec = (targetMs - videoPanStartPositionMs) / 1000
        let sign = deltaSec >= 0 ? "+" : ""
        showPersistentPanHud(
          "\(Self.format(milliseconds: targetMs)) / \(Self.format(milliseconds: duration)) (\(sign)\(deltaSec)s)"
        )
        positionSlider.value = Float(targetMs) / Float(duration)
        updateTimeLabels(current: targetMs, duration: duration)
      case .brightness:
        let delta = -translation.y / max(220, view.bounds.height * 0.55)
        let target = max(0, min(1, videoPanStartBrightness + delta))
        if let screen = view.window?.windowScene?.screen {
          screen.brightness = target
        }
        showPersistentPanHud(
          L10n.format("亮度 %d%%", Int((target * 100).rounded())))
      case .volume:
        let delta = -Float(translation.y / max(220, view.bounds.height * 0.55))
        let target = max(0, min(1, videoPanStartVolume + delta))
        setSystemVolume(target)
        showPersistentPanHud(
          L10n.format("音量 %d%%", Int((target * 100).rounded())))
      }
    case .ended:
      let mode = videoPanMode
      let previewMs = videoPanPreviewTargetMs
      videoPanMode = .none
      videoPanPreviewTargetMs = nil
      switch mode {
      case .seek:
        isScrubbing = false
        if let targetMs = previewMs, engine?.isSeekable == true {
          let duration = max(0, engine?.durationMs ?? 0)
          engine?.seek(toMs: targetMs)
          lastObservedPositionMs = targetMs
          updateTimeLabels(current: targetMs, duration: duration)
          reportPlaybackEvent(.seek, positionOverrideMs: targetMs)
          presentSeekHud(Self.format(milliseconds: targetMs), holdMilliseconds: 650)
        } else {
          hidePanHudImmediately()
        }
      case .brightness, .volume:
        fadeOutPanHud()
      case .none:
        break
      }
    case .cancelled, .failed:
      cancelActiveVideoPan()
    default:
      break
    }
  }

  /// 获取隐藏系统音量控件内部的滑块，用于无弹窗平滑调节音量。
  private var systemVolumeSlider: UISlider? {
    hiddenVolumeView.subviews.compactMap { $0 as? UISlider }.first
  }

  /// 通过隐藏 `MPVolumeView` 滑块调节系统输出音量。
  private func setSystemVolume(_ value: Float) {
    let clamped = max(0, min(1, value))
    guard let slider = systemVolumeSlider else { return }
    slider.setValue(clamped, animated: false)
    slider.sendActions(for: .touchUpInside)
  }

  /// 在手势滑动期间保持 HUD 胶囊常亮显示。
  private func showPersistentPanHud(_ text: String) {
    seekHudTask?.cancel()
    seekHudTask = nil
    seekHudLabel.text = "  \(text)  "
    if seekHudLabel.alpha < 1 {
      UIView.animate(withDuration: 0.12) { self.seekHudLabel.alpha = 1 }
    }
  }

  /// 手势结束后短暂停留再淡出 HUD 胶囊。
  private func fadeOutPanHud() {
    seekHudTask?.cancel()
    seekHudTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(650))
      guard !Task.isCancelled, let self else { return }
      UIView.animate(withDuration: 0.22) { self.seekHudLabel.alpha = 0 }
    }
  }

  /// 中断或锁屏时重置进行中的滑动手势状态。
  private func cancelActiveVideoPan() {
    if videoPanMode == .seek {
      isScrubbing = false
    }
    let wasActive = videoPanMode != .none
    videoPanMode = .none
    videoPanPreviewTargetMs = nil
    if wasActive {
      hidePanHudImmediately()
    }
  }

  /// 立即隐藏滑动手势 HUD。
  private func hidePanHudImmediately() {
    seekHudTask?.cancel()
    seekHudTask = nil
    UIView.animate(withDuration: 0.18) { self.seekHudLabel.alpha = 0 }
  }

  /// 长按视频画面临时 2.0x 倍速快进，松手或取消时恢复原倍速。
  @objc private func handleVideoLongPress(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      guard !isAudioPlayback, !isLocked, !closed, videoReadyForControls,
        let engine, engine.isPlaying
      else { return }
      isLongPressBoosting = true
      UIImpactFeedbackGenerator(style: .medium).impactOccurred()
      let targetRate: Float = max(
        2.0, min(engine.maxRate, currentPlaybackRate > 2.0 ? currentPlaybackRate : 2.0))
      engine.rate = targetRate
      seekHudTask?.cancel()
      seekHudTask = nil
      seekHudLabel.text = "  \(targetRate.formatted())x 快进中  "
      UIView.animate(withDuration: 0.14) { self.seekHudLabel.alpha = 1 }
    case .ended, .cancelled, .failed:
      endLongPressBoost()
    default:
      break
    }
  }

  /// 结束长按倍速并恢复用户原本选择的播放速度。
  private func endLongPressBoost() {
    guard isLongPressBoosting else { return }
    isLongPressBoosting = false
    engine?.rate = currentPlaybackRate
    UIView.animate(withDuration: 0.18) { self.seekHudLabel.alpha = 0 }
  }

  /// 下滑手势将音乐播放器收起为悬浮迷你播放条，持续后台播放不中断。
  @objc private func handleSwipeDown() {
    guard isAudioPlayback else { return }
    minimizeAudioPlayback()
  }

  /// 切换视频画面「适应」与「填充」模式。
  private func toggleAspectMode() {
    isAspectFill.toggle()
    applyAspectMode()
    updateAspectButton()
    videoMoreButton.menu = makePlaybackMenu()
    presentSeekHud(isAspectFill ? L10n.text("画面已填充") : L10n.text("画面已适应"))
    showControls()
  }

  /// 根据当前画面填充状态返回直观的 SF Symbol。
  private func aspectSymbolName() -> String {
    isAspectFill ? "arrow.up.left.and.arrow.down.right" : "aspectratio"
  }

  /// 顶栏画面缩放按钮根据当前「自适应 / 铺满裁剪」模式动态切换图标与选中态。
  private func updateAspectButton() {
    let symbol = aspectSymbolName()
    aspectButton.accessibilityLabel = isAspectFill ? L10n.text("适应屏幕") : L10n.text("铺满屏幕")
    aspectButton.accessibilityValue = isAspectFill ? L10n.text("铺满裁剪") : L10n.text("适应")
    aspectButton.isSelected = isAspectFill
    let tint: UIColor = isAspectFill ? .systemCyan : UIColor.white.withAlphaComponent(0.92)
    if var config = aspectButton.configuration {
      config.image = UIImage(systemName: symbol)
      config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
        pointSize: 17, weight: .regular)
      config.baseForegroundColor = tint
      aspectButton.configuration = config
      aspectButton.setNeedsUpdateConfiguration()
      aspectButton.updateConfiguration()
    } else {
      let image = UIImage(
        systemName: symbol,
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular))
      aspectButton.setImage(image, for: .normal)
      aspectButton.tintColor = tint
    }
  }

  /// 应用当前比例设置至当前视频内核（适应 / 满屏填充）。
  private func applyAspectMode() {
    guard !isAudioPlayback else { return }
    engine?.setAspectFill(isAspectFill)
  }

  /// 当前视频是否处于横屏状态，供横向手势和方向交互判断使用。
  private var isVideoLandscape: Bool {
    !isAudioPlayback && view.bounds.width > view.bounds.height
  }

  /// 画中画期间隐藏底部锁定图标，普通横竖屏使用同一位置。
  private func updateLockButtonVisibilityForOrientation() {
    guard !isAudioPlayback else { return }
    lockTopButton.isHidden = pictureInPicture.keepsPlaybackAlive
    if view.subviews.last !== lockTopButton { view.bringSubviewToFront(lockTopButton) }
  }

  /// 刷新左下角锁定/解锁纯图标，不添加背景或边框。
  private func updateLockButtonSymbol(locked: Bool) {
    let symbol = locked ? "lock.fill" : "lock.open"
    let accessibility = locked ? L10n.text("解锁屏幕") : L10n.text("锁定屏幕")
    lockTopButton.accessibilityLabel = accessibility
    lockTopButton.accessibilityValue = locked ? L10n.text("已锁定") : L10n.text("未锁定")
    if var config = lockTopButton.configuration {
      config.image = UIImage(systemName: symbol)
      config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
        pointSize: 16, weight: .light)
      config.baseForegroundColor = .white
      lockTopButton.configuration = config
      lockTopButton.setNeedsUpdateConfiguration()
      lockTopButton.updateConfiguration()
    } else {
      let image = UIImage(
        systemName: symbol,
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .light))
      lockTopButton.setImage(image, for: .normal)
    }
  }

  /// 切换防误触锁屏并锁住当前方向，竖屏也可原位解锁。
  private func setLocked(_ locked: Bool) {
    guard !isAudioPlayback else { return }
    if locked {
      endLongPressBoost()
      cancelActiveVideoPan()
    }
    if locked {
      let orientation = view.window?.windowScene?.interfaceOrientation
      lockedOrientation =
        orientation == .landscapeLeft
        ? .landscapeLeft : (orientation == .landscapeRight ? .landscapeRight : .portrait)
    } else {
      lockedOrientation = nil
    }
    isLocked = locked
    setNeedsUpdateOfSupportedInterfaceOrientations()
    updateLockButtonSymbol(locked: locked)
    hideControlsTask?.cancel()
    hideControlsTask = nil
    hideLockedButtonTask?.cancel()
    hideLockedButtonTask = nil
    if locked {
      controlsVisible = false
      lockTopButton.isHidden = false
      UIView.animate(withDuration: 0.22) {
        self.topBar.alpha = 0
        self.topScrimView.alpha = 0
        self.controls.alpha = 0
        self.bottomScrimView.alpha = 0
        self.transport.alpha = 0
        self.lockTopButton.alpha = 1
      }
      scheduleLockedButtonHide()
      setNeedsStatusBarAppearanceUpdate()
    } else {
      showControls()
    }
  }

  /// 锁屏状态下左下角纯图标按钮短暂停留后淡出，横竖屏均可轻触画面再次呼出。
  private func scheduleLockedButtonHide() {
    hideLockedButtonTask?.cancel()
    guard isLocked else { return }
    hideLockedButtonTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled, let self, self.isLocked else { return }
      self.hideLockedButtonTask = nil
      UIView.animate(withDuration: 0.22) { self.lockTopButton.alpha = 0 }
    }
  }

  /// 切换音频随机播放开关并同步按钮视觉状态。
  private func toggleAudioShuffle() {
    isAudioShuffleEnabled.toggle()
    UserDefaults.standard.set(isAudioShuffleEnabled, forKey: "nativeV2.audio.shuffle")
    if !isAudioShuffleEnabled { audioShuffleHistory.removeAll() }
    refreshAudioModeButtons()
    refreshQueueControls(current: max(0, engine?.currentTimeMs ?? 0))
    notifyMiniMusicStateIfNeeded()
  }

  /// 依次切换顺序播放、列表循环与单曲循环模式。
  private func cycleAudioRepeatMode() {
    audioRepeatMode = audioRepeatMode.next
    UserDefaults.standard.set(audioRepeatMode.rawValue, forKey: "nativeV2.audio.repeatMode")
    refreshAudioModeButtons()
    refreshQueueControls(current: max(0, engine?.currentTimeMs ?? 0))
    notifyMiniMusicStateIfNeeded()
  }

  /// 同步随机播放与循环模式按钮的图标、高亮色和无障碍状态。
  private func refreshAudioModeButtons() {
    if var shuffleConfig = shuffleButton.configuration {
      shuffleConfig.baseForegroundColor =
        isAudioShuffleEnabled ? .systemCyan : UIColor.white.withAlphaComponent(0.76)
      shuffleConfig.image = UIImage(
        systemName: "shuffle",
        withConfiguration: UIImage.SymbolConfiguration(
          pointSize: 19, weight: isAudioShuffleEnabled ? .semibold : .medium))
      shuffleButton.configuration = shuffleConfig
    }
    shuffleButton.accessibilityValue =
      isAudioShuffleEnabled ? L10n.text("已开启") : L10n.text("已关闭")

    let repeatActive = audioRepeatMode != .off
    if var repeatConfig = repeatModeButton.configuration {
      repeatConfig.baseForegroundColor =
        repeatActive ? .systemCyan : UIColor.white.withAlphaComponent(0.76)
      repeatConfig.image = UIImage(
        systemName: audioRepeatMode.symbolName,
        withConfiguration: UIImage.SymbolConfiguration(
          pointSize: 19, weight: repeatActive ? .semibold : .medium))
      repeatModeButton.configuration = repeatConfig
    }
    repeatModeButton.accessibilityValue = audioRepeatMode.localizedTitle
  }

  /// 在首曲播放不足三秒时切到上一首，否则从头重播当前歌曲。
  private func playPreviousTrack() {
    let current = max(0, engine?.currentTimeMs ?? 0)
    if current > 3_000 {
      engine?.seek(toMs: 0)
      refreshPlaybackState()
      return
    }
    if isAudioPlayback, isAudioShuffleEnabled, let prevIndex = audioShuffleHistory.popLast(),
      queue.indices.contains(prevIndex), prevIndex != queueIndex
    {
      switchTrack(at: prevIndex)
      return
    }
    if queueIndex > 0 {
      switchTrack(at: queueIndex - 1)
    } else if isAudioPlayback, audioRepeatMode == .all, queue.count > 1 {
      switchTrack(at: queue.count - 1)
    }
  }

  /// 播放当前队列中的下一首歌曲或下一集视频，支持音频随机播放与列表循环。
  private func playNextTrack() {
    if isAudioPlayback {
      if queue.count <= 1 {
        if audioRepeatMode != .off {
          engine?.seek(toMs: 0)
          lastObservedPositionMs = 0
          resumeApprovedSource()
          refreshPlaybackState()
        }
        return
      }
      if isAudioShuffleEnabled {
        let candidates = queue.indices.filter { $0 != queueIndex }
        if let picked = candidates.randomElement() {
          audioShuffleHistory.append(queueIndex)
          if audioShuffleHistory.count > 50 { audioShuffleHistory.removeFirst() }
          switchTrack(at: picked)
        }
        return
      }
      if queue.indices.contains(queueIndex + 1) {
        switchTrack(at: queueIndex + 1)
      } else if audioRepeatMode == .all {
        switchTrack(at: 0)
      }
      return
    }
    switchTrack(at: queueIndex + 1)
  }

  /// 加载队列中的另一首单曲或另一集视频，非阻塞切换媒体并清理上一集外挂字幕缓存。
  private func switchTrack(at index: Int, startPositionMs: Int? = nil) {
    guard trackSwitchTask == nil, queue.indices.contains(index),
      index != queueIndex, let client
    else { return }
    endLongPressBoost()
    sourceSwitchGeneration += 1
    sourceSwitchTask?.cancel()
    sourceSwitchTask = nil
    mediaSourcesLoadTask?.cancel()
    mediaSourcesLoadTask = nil
    availableMediaSources = []
    cancelQualityChange()
    clearPlaybackInfo()
    dismissResumeBanner()
    cancelUpNextCountdown(markDismissed: false)
    if hasPlayedCurrentItem {
      reportPlaybackEvent(.stop)
    }
    let item = queue[index]
    let wasAudio = isAudioPlayback
    if wasAudio {
      skipBackButton.isEnabled = false
      skipForwardButton.isEnabled = false
    } else {
      prevEpisodeButton.isEnabled = false
      nextEpisodeButton.isEnabled = false
      if queue.count > 1 {
        skipBackButton.isEnabled = false
        skipForwardButton.isEnabled = false
      }
    }
    MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled = false
    MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = false
    loading.startAnimating()
    trackSwitchTask = Task { [weak self] in
      guard let self else { return }
      do {
        var nextQueue = self.queue
        var item = item
        var selectedSource = item.mediaSourceId
        if !wasAudio, item.partGroupID == nil,
          let detail = await client.loadDetail(
            itemId: item.itemId, server: item.server ?? self.manifest.server)
        {
          let parts = MediaPlaybackQueueItem.parts(
            detail: detail, title: item.title, artworkURL: item.artworkURL)
          if !parts.isEmpty {
            nextQueue.replaceSubrange(index...index, with: parts)
            item = parts[0]
            selectedSource = item.mediaSourceId
          } else if selectedSource == nil {
            selectedSource = self.edition?.match(detail.mediaSources)?.id
          }
        }
        let nextManifest: MediaPlaybackManifest
        if !item.itemId.isEmpty {
          nextManifest = try await client.loadManifest(
            itemId: item.itemId, server: item.server ?? self.manifest.server,
            mediaSourceId: selectedSource)
        } else {
          nextManifest = try await client.loadMusicManifest(
            title: item.title, artist: item.artist, album: item.album)
        }
        guard !Task.isCancelled, !self.closed else { return }
        self.stopQualityStream()
        self.directSource = nil
        self.quality = .original
        self.qualityNotice = nil
        let nextSource: EngineMediaSource
        if let target = nextManifest.resolvedTarget {
          nextSource = try client.makeEngineSource(
            url: target.url, customHeaders: target.headers, manifest: nextManifest)
          self.activeRoute = target.route
          self.remainingFallbackRoutes = nextManifest.fallbackRoutes
        } else {
          let nextURL = nextManifest.preferredPlaybackURL(
            strmDirectEnabled: self.isStrmDirectEnabled)
          nextSource = try client.makeEngineSource(
            url: nextURL, customHeaders: nextManifest.streamHeaders(for: nextURL),
            manifest: nextManifest)
          self.activeRoute = nil
          self.remainingFallbackRoutes = []
        }
        self.routeFallbackTask?.cancel()
        self.routeFallbackTask = nil
        self.didFallbackFromStrmDirect = false
        self.engine?.pause()
        self.cleanupTemporarySubtitles()
        self.manifest = nextManifest
        guard self.bindPlaybackControl() else { return }
        self.updateRouteBadge()
        self.itemId = nextManifest.itemId
        self.displayTitle =
          (!wasAudio && item.subtitle != nil)
          ? "\(item.subtitle!) · \(item.title)"
          : item.title
        self.titleLabel.text =
          wasAudio
          ? ((nextManifest.album?.isEmpty == false ? nextManifest.album : nil)
            ?? L10n.text("正在播放"))
          : self.displayTitle

        if wasAudio {
          self.musicTitleLabel.text = item.title
          self.musicMiniTitleLabel.text = item.title
          let subtitle = [nextManifest.artist ?? item.artist, nextManifest.album ?? item.album]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
          self.musicArtistLabel.text = subtitle.isEmpty ? L10n.text("未知艺人") : subtitle
          self.musicMiniSubtitleLabel.text = self.musicArtistLabel.text
          let nextArtwork = item.artworkURL.flatMap(URL.init(string:))
          if nextArtwork != self.artworkURL {
            self.artworkURL = nextArtwork
            self.musicArtwork.image = nil
            self.musicMiniArtwork.image = nil
            self.musicArtworkPlaceholder.isHidden = false
            self.musicBackdropImageView.image = nil
            self.musicBackdropImageView.alpha = 0
            self.nowPlayingArtwork = nil
            self.loadArtwork()
          }
          self.lyricsTask?.cancel()
          self.embeddedMetadataTask?.cancel()
          self.hasPlainLyrics = false
          self.replaceLyrics(with: [])
          self.loadLyrics()
          self.loadEmbeddedAudioMetadata()
          self.initialPlaybackPositionMs = 0
          self.savedProgress = nil
          self.resumePromptShown = true
        } else {
          // 轨道和外部字幕 ID 的作用域仅限当前条目，下一集按语言和用途匹配。
          self.pendingTrackSelection = nil
          self.pickedAudio = false
          self.pickedSubtitle = false
          self.discSelection = PlaybackDiscSelection()
          self.previewTask?.cancel()
          self.previewImage.isHidden = true
          self.appliedAudioSelection = false
          self.appliedSubtitleSelection = false
          self.appliedDefaultRate = false
          self.activeExternalSubtitleID = nil
          self.upNextDismissedForCurrentItem = false
          self.prepareResumePosition(automatically: self.resumeAutomatically)
        }

        if let startPositionMs {
          self.initialPlaybackPositionMs = max(0, startPositionMs)
          self.savedProgress = nil
          self.resumePromptShown = true
        } else if item.partGroupID != nil {
          self.initialPlaybackPositionMs = 0
          self.savedProgress = nil
          self.resumePromptShown = true
        }
        self.queue = nextQueue
        self.lastObservedPositionMs = self.initialPlaybackPositionMs
        self.lastObservedDurationMs = 0
        self.hasPlayedCurrentItem = false
        self.syncState = PlaybackSyncState(
          playSessionId: nextManifest.playSessionId ?? UUID().uuidString.lowercased()
        )
        if !wasAudio { self.refreshAvailableMediaSources() }
        self.queueIndex = index
        self.userPausedPlayback = false
        try self.activateEngine(
          source: nextSource,
          startPositionMs: self.initialPlaybackPositionMs,
          autoPlay: true
        )
        self.trackSwitchTask = nil
        self.refreshPlaybackState()
        if !wasAudio {
          self.updateDanmakuControlsVisibility()
          self.loadDanmakuForCurrentItem()
          self.presentSeekHud(item.subtitle ?? item.title)
        }
      } catch {
        guard !Task.isCancelled, !self.closed else { return }
        self.loading.stopAnimating()
        self.trackSwitchTask = nil
        self.refreshQueueControls(current: self.engine?.currentTimeMs ?? 0)
        self.showError(error.localizedDescription)
      }
    }
  }

  /// 清理已下载的上一集外挂字幕临时文件，避免缓存堆积。
  private func cleanupTemporarySubtitles() {
    cancelPendingExternalSubtitleLoad()
    let oldFiles = subtitleFiles
    subtitleFiles.removeAll()
    importedLocalSubtitles.removeAll()
    downloadedSubtitleCache.removeAll()
    failedExternalSubtitleIDs.removeAll()
    activeSubtitleFile = nil
    activeExternalSubtitleID = nil
    guard !oldFiles.isEmpty else { return }
    Self.teardownQueue.async {
      for file in oldFiles {
        try? FileManager.default.removeItem(at: file)
      }
    }
  }

  /// 展示当前专辑播放队列，支持直接点选切歌。
  private func showQueueMenu() {
    guard queue.count > 1 else { return }
    let alert = UIAlertController(
      title: L10n.text("播放队列"),
      message: nil, preferredStyle: .actionSheet)
    for (index, item) in queue.prefix(50).enumerated() {
      let prefix = index == queueIndex ? "▶ " : ""
      let label: String
      if let sub = item.subtitle, !sub.isEmpty {
        label = "\(prefix)\(sub) · \(item.title)"
      } else {
        label = "\(prefix)\(index + 1). \(item.title)"
      }
      alert.addAction(
        UIAlertAction(title: label, style: .default) { [weak self] _ in
          self?.switchTrack(at: index)
        })
    }
    alert.addAction(UIAlertAction(title: L10n.text("取消"), style: .cancel))
    presentActionSheet(alert, from: musicQueueButton)
  }

  /// 根据章节与队列位置更新界面按钮及锁屏上一首/上一集、下一首/下一集命令的可用状态。
  private func refreshQueueControls(current: Int) {
    let center = MPRemoteCommandCenter.shared()
    if isAudioPlayback {
      let hasLoopOrShuffle = queue.count > 1 && (audioRepeatMode == .all || isAudioShuffleEnabled)
      skipBackButton.isEnabled =
        queueIndex > 0 || current > 3_000
        || (queue.count > 1 && (audioRepeatMode == .all || !audioShuffleHistory.isEmpty))
      skipForwardButton.isEnabled = queue.indices.contains(queueIndex + 1) || hasLoopOrShuffle
      center.previousTrackCommand.isEnabled = skipBackButton.isEnabled
      center.nextTrackCommand.isEnabled = skipForwardButton.isEnabled
    } else {
      let hasQueue = queue.count > 1
      let hasPrevEpisode = queueIndex > 0
      let hasNextEpisode = queue.indices.contains(queueIndex + 1)
      let canSeek = trackSwitchTask == nil && engine?.isSeekable != false
      skipBackButton.isEnabled = canSeek
      skipBackButton.alpha = canSeek ? 1.0 : 0.42
      skipBackButton.accessibilityLabel = L10n.text("快退 10 秒")
      skipForwardButton.isEnabled = canSeek
      skipForwardButton.alpha = canSeek ? 1.0 : 0.42
      skipForwardButton.accessibilityLabel = L10n.text("快进 10 秒")
      prevEpisodeButton.superview?.isHidden = !hasQueue
      nextEpisodeButton.superview?.isHidden = !hasQueue
      episodeListButton.superview?.isHidden = !hasQueue
      prevEpisodeButton.isHidden = !hasQueue
      nextEpisodeButton.isHidden = !hasQueue
      episodeListButton.isHidden = !hasQueue
      prevEpisodeButton.isEnabled = hasPrevEpisode && trackSwitchTask == nil
      prevEpisodeButton.alpha = prevEpisodeButton.isEnabled ? 1.0 : 0.42
      nextEpisodeButton.isEnabled = hasNextEpisode && trackSwitchTask == nil
      nextEpisodeButton.alpha = nextEpisodeButton.isEnabled ? 1.0 : 0.42
      center.previousTrackCommand.isEnabled = hasPrevEpisode
      center.nextTrackCommand.isEnabled = hasNextEpisode
    }
  }

  /// 按毫秒格式化已播放或总时长。
  private static func format(milliseconds: Int) -> String {
    let seconds = max(0, milliseconds / 1000)
    let hours = seconds / 3600
    let minutes = seconds / 60 % 60
    let remainder = seconds % 60
    return hours > 0
      ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
      : String(format: "%02d:%02d", minutes, remainder)
  }

  /// 用户开始拖动时暂缓计时器覆盖滑块位置。
  @objc private func beginScrubbing() {
    isScrubbing = true
    hideControlsTask?.cancel()
    hideControlsTask = nil
  }

  /// 拖动滑块时实时刷新时间戳显示，提供即拖即看的进度反馈。
  @objc private func scrubbingChanged() {
    let duration = max(0, engine?.durationMs ?? 0)
    guard duration > 0 else { return }
    let displayDuration = multipartTimeline(duration: duration)?.durationMs ?? duration
    let previewCurrent = Int(Float(displayDuration) * positionSlider.value)
    setTimeLabels(current: previewCurrent, duration: displayDuration)
    previewTask?.cancel()
    let mapped = multipartTimeline(duration: duration)?.target(at: previewCurrent)
    if let mapped,
      !multipartQueueIndices.indices.contains(mapped.index)
        || multipartQueueIndices[mapped.index] != queueIndex
    {
      previewImage.isHidden = true
      return
    }
    let point = mapped?.positionMs ?? previewCurrent
    previewTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(95))
      guard let self, !Task.isCancelled, self.isScrubbing, let engine = self.engine else { return }
      var frame = await engine.preview(at: point)
      if frame == nil, !Task.isCancelled, !self.playingExtra,
        let url = self.manifest.previewImageURL(at: point)
      {
        if let cached = self.chapterImageCache.object(forKey: url as NSURL) {
          frame = cached
        } else if let loaded = await self.client?.loadChapterImage(url) {
          self.chapterImageCache.setObject(loaded, forKey: url as NSURL)
          frame = loaded
        }
      }
      guard !Task.isCancelled, self.isScrubbing, self.engine === engine else { return }
      self.previewImage.image = frame
      self.previewImage.isHidden = frame == nil
    }
  }

  /// 用户松开滑块时将比例位置交给解码器并恢复进度同步。
  @objc private func endScrubbing() {
    previewTask?.cancel()
    previewImage.isHidden = true
    previewImage.image = nil
    let duration = max(0, engine?.durationMs ?? 0)
    guard engine?.isSeekable == true, duration > 0 else {
      isScrubbing = false
      return
    }
    let timeline = multipartTimeline(duration: duration)
    let cumulativeTarget = Int(Float(timeline?.durationMs ?? duration) * positionSlider.value)
    let mapped = timeline?.target(at: cumulativeTarget)
    if let mapped, multipartQueueIndices.indices.contains(mapped.index) {
      let nextIndex = multipartQueueIndices[mapped.index]
      if nextIndex != queueIndex {
        isScrubbing = false
        switchTrack(at: nextIndex, startPositionMs: mapped.positionMs)
        return
      }
    }
    let target = mapped?.positionMs ?? cumulativeTarget
    engine?.seek(toMs: target)
    lastObservedPositionMs = target
    isScrubbing = false
    updateTimeLabels(current: target, duration: duration)
    reportPlaybackEvent(.seek, positionOverrideMs: target)
    if !isAudioPlayback { showControls() }
  }

  /// 视频画面轻点切换控制栏可见性；横竖屏锁定时均可唤回独立解锁图标。
  @objc private func toggleControls() {
    if isLocked {
      lockTopButton.isHidden = false
      let reveal = lockTopButton.alpha < 0.5
      UIView.animate(withDuration: 0.16) { self.lockTopButton.alpha = reveal ? 1 : 0 }
      if reveal { scheduleLockedButtonHide() }
      return
    }
    controlsVisible ? hideControls() : showControls()
  }

  /// 顶部和底部 44pt 边缘保留给系统控制中心与主屏幕手势，锁屏时禁用视频滑动手势。
  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === videoPanGesture {
      guard !isAudioPlayback, !isLocked, !closed, videoReadyForControls else { return false }
      let location = gestureRecognizer.location(in: view)
      let edgeMargin: CGFloat = 44
      guard location.y >= edgeMargin, location.y <= view.bounds.height - edgeMargin else {
        return false
      }
      if !resumeBannerView.isHidden, resumeBannerView.alpha > 0.05,
        resumeBannerView.frame.contains(location)
      {
        return false
      }
    }
    return true
  }

  /// 进度条、菜单和播放按钮自行接收点击，避免一次点击同时执行两个动作。
  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
    -> Bool
  {
    if isAudioPlayback {
      if showsFullLyrics, touch.view?.isDescendant(of: lyricsScroll) == true { return false }
      return !(touch.view is UISlider)
    }
    if let host = infoHost, touch.view?.isDescendant(of: host.view) == true { return false }
    var target = touch.view
    while let current = target, current !== view {
      if current is UIControl || current is UIScrollView { return false }
      target = current.superview
    }
    return true
  }

  /// 请求 iOS 原生画中画接管窗口，保留同一解码器、字幕和播放进度。
  private func minimizePlayback() {
    guard !closed, !isAudioPlayback else { return }
    endLongPressBoost()
    clearPlaybackInfo()
    pictureInPicture.start()
  }

  /// 将音乐播放器最小化收起为悬浮迷你条，保持音频在后台持续播放不中断。
  private func minimizeAudioPlayback() {
    guard isAudioPlayback, !closed else {
      dismissPlayback()
      return
    }
    isMinimizedAudio = true
    onMinimize(self)
    notifyMiniMusicStateIfNeeded()
  }

  /// 从悬浮迷你条还原全屏音乐播放界面。
  func restoreFromMinimizedAudio() {
    isMinimizedAudio = false
  }

  /// 供悬浮迷你条直接控制播放/暂停。
  func togglePlaybackFromShell() {
    togglePlayback()
    notifyMiniMusicStateIfNeeded()
  }

  /// 供悬浮迷你条直接切到下一首。
  func nextTrackFromShell() {
    playNextTrack()
  }

  /// 本机音频异步解析内嵌 ID3/Vorbis 标签与封面完成后实时回填界面与锁屏元数据，避免阻塞起播。
  func applyLocalAudioMetadata(
    expectedItemID: String,
    title: String?,
    artist: String?,
    album: String?,
    artwork: UIImage?
  ) {
    guard !closed, isAudioPlayback, itemId == expectedItemID else { return }
    if let resolvedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines),
      !resolvedTitle.isEmpty
    {
      displayTitle = resolvedTitle
      titleLabel.text = resolvedTitle
      musicTitleLabel.text = resolvedTitle
      musicMiniTitleLabel.text = resolvedTitle
    }
    if let resolvedArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines),
      !resolvedArtist.isEmpty
    {
      manifest.artist = resolvedArtist
    }
    if let resolvedAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines),
      !resolvedAlbum.isEmpty
    {
      manifest.album = resolvedAlbum
    }
    let subtitleText = [manifest.artist, manifest.album]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " — ")
    if !subtitleText.isEmpty {
      musicArtistLabel.text = subtitleText
      musicMiniSubtitleLabel.text = subtitleText
    }
    if let artwork {
      applyResolvedArtwork(artwork, animated: true)
    }
    refreshNowPlayingInfo()
    notifyMiniMusicStateIfNeeded()
  }

  /// 构造当前曲目的迷你播放条状态快照。
  func currentMiniMusicState() -> NativeMiniMusicState {
    let subtitleParts = [manifest.artist, manifest.album]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    return NativeMiniMusicState(
      title: displayTitle,
      subtitle: subtitleParts.joined(separator: " · "),
      artwork: currentMiniArtworkImage,
      isPlaying: engine?.isPlaying == true,
      progress: lastKnownProgress,
      hasNext:
        queue.count > 1
        && (queueIndex + 1 < queue.count || audioRepeatMode == .all || isAudioShuffleEnabled)
    )
  }

  /// 仅当处于音乐最小化状态时向宿主推送迷你条最新状态。
  private func notifyMiniMusicStateIfNeeded() {
    guard isAudioPlayback, isMinimizedAudio, !closed else { return }
    onAudioMiniStateChanged?(currentMiniMusicState())
  }

  /// 显示视频控制栏与渐变遮罩并在短暂停留后自动淡出。
  private func showControls() {
    guard !isAudioPlayback, !isLocked, !pictureInPicture.keepsPlaybackAlive else { return }
    guard videoReadyForControls || currentEngineFailed else {
      controlsVisible = true
      updateVideoLoadingChrome()
      return
    }
    controlsVisible = true
    hideControlsTask?.cancel()
    UIView.animate(withDuration: 0.18) {
      self.topBar.alpha = 1
      self.topScrimView.alpha = 1
      self.controls.alpha = 1
      self.bottomScrimView.alpha = 1
      self.transport.alpha = 1
      self.lockTopButton.isHidden = false
      self.lockTopButton.alpha = 1
    }
    setNeedsStatusBarAppearanceUpdate()
    scheduleControlsHide()
  }

  /// 在视频播放且没有系统弹窗时隐藏控制栏与渐变遮罩。
  private func hideControls() {
    guard !isAudioPlayback, !pictureInPicture.keepsPlaybackAlive else { return }
    guard videoReadyForControls || currentEngineFailed else { return }
    controlsVisible = false
    UIView.animate(withDuration: 0.25) {
      self.topBar.alpha = 0
      self.topScrimView.alpha = 0
      self.controls.alpha = 0
      self.bottomScrimView.alpha = 0
      self.transport.alpha = 0
      if !self.isLocked {
        self.lockTopButton.alpha = 0
      }
    }
    setNeedsStatusBarAppearanceUpdate()
  }

  /// 为活动视频播放安排控制栏自动隐藏。
  private func scheduleControlsHide() {
    hideControlsTask?.cancel()
    guard playbackDidAppear, engine?.isPlaying == true, !isAudioPlayback, !isScrubbing, !isLocked,
      !pictureInPicture.keepsPlaybackAlive
    else {
      return
    }
    hideControlsTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(6))
      guard !Task.isCancelled, let self else { return }
      self.hideControlsTask = nil
      guard self.presentedViewController == nil else { return }
      self.hideControls()
    }
  }

  /// 将已落盘的外挂字幕挂载到当前会话。
  private func attachDownloadedSubtitleFile(_ fileURL: URL, for subtitle: MediaPlaybackSubtitle) {
    activeSubtitleFile = fileURL
    activeExternalSubtitleID = subtitle.subtitleId
    failedExternalSubtitleIDs.remove(subtitle.subtitleId)
    engine?.addExternalSubtitle(fileURL: fileURL)
    videoMoreButton.menu = makePlaybackMenu()
    presentSeekHud(L10n.format("字幕：%@", subtitle.title), holdMilliseconds: 1_200)
    reportPlaybackEvent(.trackChange)
    showControls()
  }

  /// 挂载授权的本地光盘字幕或下载服务端字幕，失败时保留重试入口。
  private func loadSubtitle(_ subtitle: MediaPlaybackSubtitle, isAutoSelection: Bool = false) {
    if !isAutoSelection {
      appliedSubtitleSelection = true
      pickedSubtitle = true
      trackMemory?.remember(.init(code: subtitle.language, label: subtitle.title), audio: false)
    }
    if activeExternalSubtitleID == subtitle.subtitleId && loadingExternalSubtitleID == nil {
      return
    }
    if loadingExternalSubtitleID == subtitle.subtitleId {
      return
    }
    if subtitle.url.isFileURL && manifest.bluRayPlaylistID != nil && client == nil {
      cancelPendingExternalSubtitleLoad()
      guard NativeBluRayDisc.isReadableSubtitle(subtitle.url) else {
        failedExternalSubtitleIDs.insert(subtitle.subtitleId)
        videoMoreButton.menu = makePlaybackMenu()
        presentSeekHud(L10n.text("加载失败，点击重试"), holdMilliseconds: 2_000)
        return
      }
      attachDownloadedSubtitleFile(subtitle.url, for: subtitle)
      return
    }
    guard let client else { return }
    if let cachedURL = downloadedSubtitleCache[subtitle.subtitleId],
      FileManager.default.fileExists(atPath: cachedURL.path)
    {
      cancelPendingExternalSubtitleLoad()
      attachDownloadedSubtitleFile(cachedURL, for: subtitle)
      return
    }

    subtitleTask?.cancel()
    loadingExternalSubtitleID = subtitle.subtitleId
    failedExternalSubtitleIDs.remove(subtitle.subtitleId)
    if !isAudioPlayback {
      videoMoreButton.menu = makePlaybackMenu()
      presentSubtitleLoadingHud()
    }

    subtitleTask = Task { [weak self] in
      guard let self else { return }
      do {
        let fileURL = try await client.download(subtitle, itemId: self.itemId)
        guard !Task.isCancelled, !self.closed else {
          try? FileManager.default.removeItem(at: fileURL)
          return
        }
        self.loadingExternalSubtitleID = nil
        self.subtitleFiles.append(fileURL)
        self.downloadedSubtitleCache[subtitle.subtitleId] = fileURL
        self.attachDownloadedSubtitleFile(fileURL, for: subtitle)
      } catch {
        guard !Task.isCancelled, !self.closed else { return }
        if self.loadingExternalSubtitleID == subtitle.subtitleId {
          self.loadingExternalSubtitleID = nil
        }
        self.failedExternalSubtitleIDs.insert(subtitle.subtitleId)
        if !self.isAudioPlayback {
          self.videoMoreButton.menu = self.makePlaybackMenu()
          self.presentSeekHud(
            isAutoSelection
              ? L10n.text("外挂字幕加载失败，可在菜单中点击重试")
              : L10n.text("外挂字幕加载失败，请再次点击重试"),
            holdMilliseconds: 2_000
          )
        }
      }
    }
  }

  /// 显示常用播放速度并实时更新倍速状态。
  private func showSpeedMenu() {
    let alert = UIAlertController(
      title: L10n.text("播放速度"), message: nil, preferredStyle: .actionSheet)
    let maxRate = engine?.maxRate ?? 2.0
    let rates: [Float] =
      maxRate >= 3.0
      ? [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0] : [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    for rate in rates {
      let label = rate == 1.0 ? L10n.text("正常速度 (1.0x)") : "\(rate.formatted())x"
      let prefix = abs(rate - currentPlaybackRate) < 0.01 ? "✓ " : ""
      alert.addAction(
        UIAlertAction(title: "\(prefix)\(label)", style: .default) { [weak self] _ in
          self?.applyPlaybackRate(rate)
        })
    }
    alert.addAction(UIAlertAction(title: L10n.text("取消"), style: .cancel))
    presentActionSheet(alert, from: playbackMenuButton ?? topBar)
  }

  /// 为 iPad 弹出菜单设置安全锚点，iPhone 仍显示系统操作面板。
  private func presentActionSheet(_ alert: UIAlertController, from source: UIView) {
    if let popover = alert.popoverPresentationController {
      popover.sourceView = source
      popover.sourceRect = source.bounds
    }
    present(alert, animated: true)
  }

  /// 以固定提示显示网络或播放错误，不展示上游 URL 和敏感响应正文。
  private func showError(_ message: String) {
    guard view.window != nil else { return }
    let alert = UIAlertController(
      title: L10n.text("播放暂不可用"), message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: L10n.text("好"), style: .default))
    present(alert, animated: true)
  }

  /// 停止当前播放并立即关闭播放器控制器（不等待后台解码线程同步 join）。
  private func dismissPlayback() {
    closeFromShell()
  }

  /// 立即停止声音和会话回调，保留最后一帧到退出动画结束，避免黑底和转屏抢占动画。
  func closeFromShell(animated: Bool = true) {
    guard !closed else { return }
    closed = true
    isMinimizedAudio = false
    playbackControl?.close()
    playbackControl = nil
    updateIdleTimerDisabled(false)
    endLongPressBoost()
    if hasPlayedCurrentItem {
      reportPlaybackEvent(.stop)
    }
    engine?.onStateChanged = nil
    engine?.onTracksChanged = nil
    engine?.pause()
    previewTask?.cancel()
    mediaSourcesLoadTask?.cancel()
    mediaSourcesLoadTask = nil
    sourceSwitchGeneration += 1
    sourceSwitchTask?.cancel()
    sourceSwitchTask = nil
    pendingAudioResume = nil
    cancelQualityChange()
    stopQualityStream()
    updateTimer?.invalidate()
    updateTimer = nil
    upNextTask?.cancel()
    upNextTask = nil
    subtitleTask?.cancel()
    lyricsTask?.cancel()
    artworkTask?.cancel()
    embeddedMetadataTask?.cancel()
    embeddedMetadataTask = nil
    danmakuTask?.cancel()
    danmakuTask = nil
    trackSwitchTask?.cancel()
    routeFallbackTask?.cancel()
    routeFallbackTask = nil
    dismissResumeBanner()
    cancelActiveVideoPan()
    hideControlsTask?.cancel()
    hideLockedButtonTask?.cancel()
    seekHudTask?.cancel()
    NotificationCenter.default.removeObserver(self)
    pictureInPicture.stop()

    let center = MPRemoteCommandCenter.shared()
    center.playCommand.removeTarget(self)
    center.pauseCommand.removeTarget(self)
    center.togglePlayPauseCommand.removeTarget(self)
    center.changePlaybackPositionCommand.removeTarget(self)
    center.skipForwardCommand.removeTarget(self)
    center.skipBackwardCommand.removeTarget(self)
    center.nextTrackCommand.removeTarget(self)
    center.previousTrackCommand.removeTarget(self)
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    MPNowPlayingInfoCenter.default().playbackState = .stopped

    if let presenter = presentingViewController, !isBeingDismissed {
      presenter.dismiss(animated: animated) { self.finishClosingPlayback() }
    } else {
      finishClosingPlayback()
    }
  }

  /// 页面退出后再拆除图层、恢复进入前的方向，并等待解码器结束后释放文件权限。
  private func finishClosingPlayback() {
    manualOrientation = nil
    lockedOrientation = nil
    isLocked = false
    restoreEntryInterfaceOrientationIfNeeded()
    clearPlaybackInfo()
    danmakuOverlay.stopAndClear()
    // 先停止解码与读流，再释放文件权限和临时文件。
    let playbackStop = engine?.stop()
    engine = nil
    onClosePlayback(self)
    var filesToClean = subtitleFiles
    if manifest.contentUrl.isFileURL,
      deleteContentFileOnClose
        || (manifest.bluRayPlaylistID == nil
          && manifest.contentUrl.lastPathComponent.hasPrefix("moviepilot-play-"))
    {
      filesToClean.append(manifest.contentUrl)
    }
    let filesSnapshot = filesToClean
    let leaseToRelease = securityScopeLease
    let subtitleLeasesToRelease = subtitleLeases
    subtitleFiles.removeAll()
    downloadedSubtitleCache.removeAll()
    loadingExternalSubtitleID = nil
    failedExternalSubtitleIDs.removeAll()
    activeSubtitleFile = nil

    let owner = audioSessionOwner
    let finalizeResources: @Sendable () -> Void = {
      MediaPlaybackAudioSessions.shared.release(owner: owner)
      for file in filesSnapshot {
        try? FileManager.default.removeItem(at: file)
      }
      leaseToRelease?.release()
      for subtitleLease in subtitleLeasesToRelease { subtitleLease.release() }
    }
    Task {
      await playbackStop?.value
      Self.teardownQueue.async(execute: finalizeResources)
    }
  }

  /// 播放器手动横屏后退出时，请求承载主界面的场景回到进入播放器前的方向。
  private func restoreEntryInterfaceOrientationIfNeeded() {
    guard didRequestManualOrientation,
      let scene = playbackWindowScene ?? view.window?.windowScene
    else { return }
    didRequestManualOrientation = false
    setNeedsUpdateOfSupportedInterfaceOrientations()
    let target: UIInterfaceOrientationMask
    switch entryInterfaceOrientation {
    case .landscapeLeft: target = .landscapeLeft
    case .landscapeRight: target = .landscapeRight
    case .portraitUpsideDown: target = .portraitUpsideDown
    default: target = .portrait
    }
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: target))
  }

  /// 起播和自动切核期间保留返回、标题、加载圈与右上角更多切核入口，仅隐藏横屏快捷按钮与底部控制栏，直到活动内核进入可播放状态。
  private func updateVideoLoadingChrome() {
    guard !isAudioPlayback else { return }
    let isLoadingVideo = !videoReadyForControls && !currentEngineFailed
    let isLandscape = isVideoLandscape
    videoTopActionsStack?.isHidden = false
    for control in videoLandscapeOnlyTopControls {
      control.isHidden = isLoadingVideo || !isLandscape
    }
    controls.isHidden = isLoadingVideo
    transport.isHidden = isLoadingVideo
    if isLoadingVideo {
      controlsVisible = true
      lockTopButton.isHidden = true
      loading.startAnimating()
    } else {
      lockTopButton.isHidden = pictureInPicture.keepsPlaybackAlive
    }
  }

  /// 返回实例与媒体条目隔离的本地播放进度键。
  private var progressKey: String {
    let scope =
      manifest.server == LocalPlaybackOutbox.server
      ? client?.progressStorageKey ?? instanceId.uuidString : instanceId.uuidString
    let value = Data("\(scope):\(manifest.server ?? ""):\(itemId)".utf8)
    return
      "moviepilot.playback.\(SHA256.hash(data: value).map { String(format: "%02x", $0) }.joined())"
  }

  /// 锁屏播放命令恢复解码器。
  @objc private func remotePlay() -> MPRemoteCommandHandlerStatus {
    guard !interruption.isInterrupted, pendingAudioResume == nil else { return .commandFailed }
    userPausedPlayback = false
    resumeCurrentSource()
    reportPlaybackEvent(.resume, isPausedOverride: false)
    return .success
  }

  /// 锁屏暂停命令暂停解码器。
  @objc private func remotePause() -> MPRemoteCommandHandlerStatus {
    interruption.cancelResume()
    pendingAudioResume = nil
    userPausedPlayback = true
    engine?.pause()
    playbackControl?.pause()
    reportPlaybackEvent(.pause, isPausedOverride: true)
    showControls()
    return .success
  }

  /// 锁屏播放/暂停命令切换当前解码器状态。
  @objc private func remoteToggle() -> MPRemoteCommandHandlerStatus {
    togglePlayback()
    return .success
  }

  /// 锁屏位置拖动命令跳转到指定秒数。
  @objc private func remoteSeek(_ event: MPChangePlaybackPositionCommandEvent)
    -> MPRemoteCommandHandlerStatus
  {
    let milliseconds = Int(max(0, event.positionTime) * 1000)
    engine?.seek(toMs: milliseconds)
    lastObservedPositionMs = milliseconds
    reportPlaybackEvent(.seek, positionOverrideMs: milliseconds)
    return .success
  }

  /// 耳机前进命令跳过 10 秒。
  @objc private func remoteForward() -> MPRemoteCommandHandlerStatus {
    skip(seconds: 10)
    return .success
  }

  /// 耳机后退命令回退 10 秒。
  @objc private func remoteBackward() -> MPRemoteCommandHandlerStatus {
    skip(seconds: -10)
    return .success
  }

  /// 锁屏上一首命令沿用界面按钮的三秒重播规则。
  @objc private func remotePreviousTrack() -> MPRemoteCommandHandlerStatus {
    playPreviousTrack()
    return .success
  }

  /// 锁屏下一首命令切到队列中的下一项。
  @objc private func remoteNextTrack() -> MPRemoteCommandHandlerStatus {
    playNextTrack()
    return .success
  }

  // MARK: - Danmaku Lifecycle & Controls

  /// 由当前服务端能力与偏好更新弹幕图层，入口统一在更多面板内。
  private func updateDanmakuControlsVisibility() {
    guard !isAudioPlayback else {
      danmakuOverlay.isHidden = true
      return
    }
    let available = manifest.danmakuEnabled && danmakuRepository != nil
    if !available {
      danmakuOverlay.stopAndClear()
      danmakuOverlay.isHidden = true
    } else {
      danmakuOverlay.applyPreferences(danmakuPrefs)
    }
  }

  private func danmakuMenuSubtitle() -> String {
    if !danmakuPrefs.enabled { return L10n.text("弹幕已关闭") }
    if let ep = danmakuMatch?.episode {
      let label = [ep.animeTitle, ep.episodeTitle].filter { !$0.isEmpty }.joined(separator: " · ")
      if danmakuMatchedCount > 0 {
        return "\(label) (\(danmakuMatchedCount))"
      }
      return label
    }
    return L10n.text("未匹配到弹幕")
  }

  private func toggleDanmakuQuickly() {
    danmakuPrefs.enabled.toggle()
    updateDanmakuControlsVisibility()
    if danmakuPrefs.enabled {
      if danmakuRawJSON != nil {
        reprocessCurrentDanmakuTimeline()
      } else {
        loadDanmakuForCurrentItem()
      }
      presentSeekHud(L10n.text("弹幕已开启"))
    } else {
      presentSeekHud(L10n.text("弹幕已关闭"))
    }
    showControls()
  }

  /// 首帧零阻塞异步匹配并拉取当前视频弹幕，失败静默降级绝不影响视频播放。
  private func loadDanmakuForCurrentItem(forceRefresh: Bool = false) {
    danmakuTask?.cancel()
    danmakuTask = nil
    danmakuRawJSON = nil
    danmakuMatch = nil
    danmakuMatchedCount = 0
    danmakuShiftMs = 0
    danmakuOverlay.stopAndClear()

    guard !isAudioPlayback, manifest.danmakuEnabled, let repo = danmakuRepository else {
      return
    }
    let currentManifest = manifest
    let currentDisplayTitle = displayTitle
    danmakuTask = Task { [weak self] in
      guard let self else { return }
      do {
        let matchReq = DanmakuMatchRequestPayload(
          itemId: currentManifest.itemId,
          server: currentManifest.server,
          title: currentManifest.title.isEmpty ? currentDisplayTitle : currentManifest.title,
          seriesName: currentManifest.seriesName,
          seasonNumber: currentManifest.seasonNumber,
          episodeNumber: currentManifest.episodeNumber,
          year: currentManifest.year,
          tmdbId: currentManifest.tmdbId,
          fileName: currentManifest.fileName ?? currentManifest.fileNameHint,
          fileSize: currentManifest.fileSize,
          durationMs: currentManifest.durationMs
        )
        let matchResp = try await repo.match(matchReq)
        guard !Task.isCancelled, !self.closed, self.manifest.itemId == currentManifest.itemId else {
          return
        }
        self.danmakuMatch = matchResp
        self.danmakuShiftMs = matchResp.shiftMs
        guard let ep = matchResp.episode else {
          return
        }
        await self.loadDanmakuComments(for: ep, forceRefresh: forceRefresh, showToast: true)
      } catch {
        // 弹幕网络或上游异常静默降级，绝不阻断视频播放与进度同步
      }
    }
  }

  private func loadDanmakuComments(
    for episode: DanmakuEpisodeCandidateDTO,
    forceRefresh: Bool,
    showToast: Bool
  ) async {
    guard let repo = danmakuRepository else { return }
    let expectedItemId = manifest.itemId
    do {
      let rawResp = try await repo.fetchComments(
        episodeId: episode.episodeId, forceRefresh: forceRefresh)
      guard !Task.isCancelled, !closed, manifest.itemId == expectedItemId else { return }
      danmakuRawJSON = rawResp.rawJSON
      reprocessCurrentDanmakuTimeline()
      if showToast && danmakuPrefs.enabled && danmakuMatchedCount > 0 {
        let epTitle = episode.episodeTitle.isEmpty ? episode.animeTitle : episode.episodeTitle
        presentSeekHud("已加载弹幕：\(epTitle)（\(danmakuMatchedCount) 条）")
      }
    } catch {
      // 静默降级
    }
  }

  private func reprocessCurrentDanmakuTimeline() {
    guard let rawJSON = danmakuRawJSON else { return }
    let options = danmakuPrefs.makeFilterOptions(offsetMs: Int64(danmakuShiftMs))
    let timeline = DanmakuTimelineProcessor.prepare(rawPayload: rawJSON, options: options)
    danmakuMatchedCount = timeline.filteredCount
    danmakuOverlay.applyPreferences(danmakuPrefs)
    let currentPos = max(0, engine?.currentTimeMs ?? lastObservedPositionMs)
    danmakuOverlay.load(timeline: timeline, currentPositionMs: currentPos)
    danmakuOverlay.syncPlayback(
      positionMs: currentPos,
      isPlaying: engine?.isPlaying == true,
      playbackRate: Double(engine?.rate ?? currentPlaybackRate)
    )
  }

  private func presentDanmakuSettingsSheet() {
    guard !isAudioPlayback, manifest.danmakuEnabled else { return }
    let ep = danmakuMatch?.episode
    let summary = [ep?.animeTitle, ep?.episodeTitle]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " · ")
    let shiftBinding = Binding<Int>(
      get: { [weak self] in self?.danmakuShiftMs ?? 0 },
      set: { [weak self] newValue in self?.danmakuShiftMs = newValue }
    )
    let sheet = DanmakuSettingsSheetView(
      prefs: danmakuPrefs,
      matchedSummary: summary,
      totalCount: danmakuMatchedCount,
      isFromBinding: danmakuMatch?.fromBinding == true,
      shiftMs: shiftBinding,
      onPreferencesChanged: { [weak self] in
        guard let self else { return }
        self.updateDanmakuControlsVisibility()
        self.reprocessCurrentDanmakuTimeline()
      },
      onShiftChanged: { [weak self] nextMs in
        guard let self else { return }
        self.danmakuShiftMs = nextMs
        self.reprocessCurrentDanmakuTimeline()
      },
      onSaveShiftToServer: { [weak self] in
        await self?.persistCurrentDanmakuBinding()
      },
      onOpenManualMatch: { [weak self] in
        Task { @MainActor [weak self] in
          try? await Task.sleep(for: .milliseconds(260))
          self?.presentDanmakuManualMatchSheet()
        }
      },
      onForceRefresh: { [weak self] in
        guard let self, let ep = self.danmakuMatch?.episode else { return }
        await self.loadDanmakuComments(for: ep, forceRefresh: true, showToast: false)
      }
    )
    let host = UIHostingController(rootView: sheet)
    if let presentation = host.sheetPresentationController {
      presentation.detents = [.medium(), .large()]
      presentation.prefersGrabberVisible = true
    }
    present(host, animated: true)
  }

  private func presentDanmakuManualMatchSheet() {
    guard !isAudioPlayback, manifest.danmakuEnabled, let repo = danmakuRepository else { return }
    let defaultKeyword = DanmakuTimelineProcessor.normalizeQueryTitle(
      seriesName: manifest.seriesName,
      title: manifest.title.isEmpty ? displayTitle : manifest.title,
      season: manifest.seasonNumber,
      episode: manifest.episodeNumber,
      fileName: manifest.fileName ?? manifest.fileNameHint
    )
    let sheet = DanmakuManualMatchSheetView(
      repository: repo,
      initialKeyword: defaultKeyword,
      initialCandidates: danmakuMatch?.candidates ?? [],
      isFromBinding: danmakuMatch?.fromBinding == true,
      onSelectEpisode: { [weak self] chosen in
        await self?.applyManualDanmakuSelection(chosen)
      },
      onUnbind: { [weak self] in
        await self?.unbindDanmakuAndReload()
      }
    )
    let host = UIHostingController(rootView: sheet)
    if let presentation = host.sheetPresentationController {
      presentation.detents = [.medium(), .large()]
      presentation.prefersGrabberVisible = true
    }
    present(host, animated: true)
  }

  private func applyManualDanmakuSelection(_ chosen: DanmakuEpisodeCandidateDTO) async {
    guard let repo = danmakuRepository else { return }
    let payload = DanmakuBindingRequestPayload(
      server: manifest.server,
      itemId: manifest.itemId,
      tmdbId: manifest.tmdbId,
      seasonNumber: manifest.seasonNumber,
      episodeNumber: manifest.episodeNumber,
      episodeId: chosen.episodeId,
      animeId: chosen.animeId,
      animeTitle: chosen.animeTitle,
      episodeTitle: chosen.episodeTitle,
      shiftMs: danmakuShiftMs
    )
    _ = try? await repo.saveBinding(payload)
    danmakuMatch = DanmakuMatchResponseDTO(
      matched: true,
      fromBinding: true,
      shiftMs: danmakuShiftMs,
      episode: chosen,
      candidates: danmakuMatch?.candidates ?? [chosen]
    )
    await loadDanmakuComments(for: chosen, forceRefresh: false, showToast: true)
  }

  private func persistCurrentDanmakuBinding() async {
    guard let repo = danmakuRepository, let ep = danmakuMatch?.episode else { return }
    let payload = DanmakuBindingRequestPayload(
      server: manifest.server,
      itemId: manifest.itemId,
      tmdbId: manifest.tmdbId,
      seasonNumber: manifest.seasonNumber,
      episodeNumber: manifest.episodeNumber,
      episodeId: ep.episodeId,
      animeId: ep.animeId,
      animeTitle: ep.animeTitle,
      episodeTitle: ep.episodeTitle,
      shiftMs: danmakuShiftMs
    )
    _ = try? await repo.saveBinding(payload)
  }

  private func unbindDanmakuAndReload() async {
    guard let repo = danmakuRepository else { return }
    _ = try? await repo.deleteBinding(
      server: manifest.server,
      itemId: manifest.itemId,
      tmdbId: manifest.tmdbId,
      seasonNumber: manifest.seasonNumber,
      episodeNumber: manifest.episodeNumber
    )
    loadDanmakuForCurrentItem(forceRefresh: false)
  }
}

/// 后端统一 envelope 只在成功响应中提供清单。
private struct MediaPlaybackEnvelope<Value: Decodable>: Decodable {
  let success: Bool
  let data: Value?
}

/// 视频章节缩略图面板：按 16:9 预览列出章节，支持点选跳转并高亮当前章节。
@MainActor
struct PlaybackChapterSheetView: View {
  let chapters: [PlaybackChapter]
  let currentStartMs: Int
  let loadImage: (URL) async -> UIImage?
  let onSelect: (PlaybackChapter) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var images: [URL: UIImage] = [:]

  /// 当前播放位置命中的章节索引，用于高亮与初始滚动。
  private var currentIndex: Int? {
    chapters.lastIndex { $0.startMs <= currentStartMs }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Text(L10n.text("章节"))
          .font(.headline)
        Text(
          currentIndex.map {
            "\(L10n.format("共 %d 个", chapters.count)) · \(L10n.format("当前第 %d 个", $0 + 1))"
          } ?? L10n.format("共 %d 个", chapters.count)
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Spacer(minLength: 0)
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .background(Color.primary.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("关闭"))
      }
      .padding(.horizontal, 16)
      .padding(.top, 14)
      .padding(.bottom, 8)

      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 1) {
            ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
              Button {
                dismiss()
                onSelect(chapter)
              } label: {
                PlaybackChapterRow(
                  index: index,
                  chapter: chapter,
                  isCurrent: index == currentIndex,
                  accent: appearance.accentColor,
                  image: chapter.imageUrl.flatMap { images[$0] }
                )
              }
              .buttonStyle(.plain)
              .id(index)
              .accessibilityIdentifier("playback-chapter-row-\(chapter.startMs)")
              .task(id: chapter.imageUrl) { await loadThumbnail(chapter) }
            }
          }
          .padding(.horizontal, 8)
          .padding(.bottom, 10)
        }
        .scrollIndicators(.hidden)
        .onAppear {
          // 只滚到当前章节，并让后面的章节紧接在下方，避免从顶部一路拖到底。
          guard let currentIndex, currentIndex > 2 else { return }
          proxy.scrollTo(currentIndex, anchor: .top)
        }
      }
    }
  }

  /// 按章节 URL 懒加载缩略图并缓存到当前面板状态。
  private func loadThumbnail(_ chapter: PlaybackChapter) async {
    guard let url = chapter.imageUrl, images[url] == nil else { return }
    guard let image = await loadImage(url), !Task.isCancelled else { return }
    images[url] = image
  }
}

/// 横屏章节抽屉：保留右侧窄玻璃浮层，主画面与底部控制栏不被大面积遮挡。
@MainActor
private struct PlaybackChapterDrawer: View {
  let chapters: [PlaybackChapter]
  let currentStartMs: Int
  let loadImage: (URL) async -> UIImage?
  let onSelect: (PlaybackChapter) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var images: [URL: UIImage] = [:]

  /// 当前播放位置命中的章节索引，用于高亮与定位提示。
  private var currentIndex: Int? {
    chapters.lastIndex { $0.startMs <= currentStartMs }
  }

  var body: some View {
    ZStack(alignment: .trailing) {
      Color.black.opacity(0.001)
        .ignoresSafeArea()
        .onTapGesture { dismiss() }

      VStack(spacing: 0) {
        HStack(spacing: 6) {
          Text(L10n.text("章节"))
            .font(.headline)
          Text(L10n.format("共 %d 个", chapters.count))
            .font(.caption2)
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.secondary)
              .frame(width: 24, height: 24)
              .background(Color.primary.opacity(0.12), in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(L10n.text("关闭"))
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 2)

        if let currentIndex {
          Text(L10n.format("当前第 %d 个", currentIndex + 1))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
        }

        GeometryReader { proxy in
          let visibleRows = min(max(chapters.count, 1), 5)
          let rowHeight = max(
            50, (proxy.size.height - CGFloat(visibleRows - 1) - 2) / CGFloat(visibleRows))
          ScrollViewReader { scrollProxy in
            ScrollView {
              LazyVStack(spacing: 1) {
                ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                  Button {
                    dismiss()
                    onSelect(chapter)
                  } label: {
                    PlaybackChapterRow(
                      index: index,
                      chapter: chapter,
                      isCurrent: index == currentIndex,
                      accent: appearance.accentColor,
                      image: chapter.imageUrl.flatMap { images[$0] },
                      compact: true
                    )
                  }
                  .buttonStyle(.plain)
                  .frame(height: rowHeight)
                  .id(index)
                  .accessibilityIdentifier("playback-chapter-row-\(chapter.startMs)")
                  .task(id: chapter.imageUrl) { await loadThumbnail(chapter) }
                }
              }
              .padding(.horizontal, 8)
              .padding(.bottom, 2)
            }
            .scrollIndicators(.hidden)
            .onAppear {
              guard let currentIndex, currentIndex > 2 else { return }
              scrollProxy.scrollTo(currentIndex, anchor: .top)
            }
          }
        }
      }
      .frame(width: 252)
      .frame(maxHeight: .infinity)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
      )
      .shadow(color: Color.black.opacity(0.4), radius: 18, x: 0, y: 8)
      .padding(.top, 10)
      .padding(.bottom, 62)
      .padding(.trailing, 12)
    }
    .onChange(of: verticalSizeClass) { _ in dismiss() }
  }

  /// 按章节 URL 懒加载缩略图并缓存到当前抽屉状态。
  private func loadThumbnail(_ chapter: PlaybackChapter) async {
    guard let url = chapter.imageUrl, images[url] == nil else { return }
    guard let image = await loadImage(url), !Task.isCancelled else { return }
    images[url] = image
  }
}

/// 单个章节行：16:9 缩略图、标题与起点时间，当前章节使用主题强调色。
@MainActor
private struct PlaybackChapterRow: View {
  let index: Int
  let chapter: PlaybackChapter
  let isCurrent: Bool
  let accent: Color
  let image: UIImage?
  var compact: Bool = false

  var body: some View {
    HStack(spacing: compact ? 9 : 12) {
      thumbnail
      VStack(alignment: .leading, spacing: compact ? 2 : 4) {
        Text(chapter.title.isEmpty ? L10n.format("章节 %d", index + 1) : chapter.title)
          .font(
            compact
              ? Font.caption.weight(isCurrent ? .semibold : .regular)
              : Font.subheadline.weight(isCurrent ? .semibold : .regular)
          )
          .foregroundStyle(isCurrent ? accent : Color.primary)
          .lineLimit(compact ? 1 : 2)
        Text(Self.format(milliseconds: chapter.startMs))
          .font(compact ? Font.caption2.monospacedDigit() : Font.caption.monospacedDigit())
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      if isCurrent {
        Image(systemName: "play.fill")
          .font(compact ? Font.system(size: 9) : Font.caption)
          .foregroundStyle(accent)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, compact ? 4 : 7)
    .background(
      isCurrent ? accent.opacity(0.14) : Color.clear,
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .overlay(alignment: .leading) {
      if compact && isCurrent {
        Capsule()
          .fill(accent)
          .frame(width: 2.5)
          .padding(.vertical, 8)
      }
    }
    .contentShape(Rectangle())
  }

  /// 固定 16:9 缩略图；缺图或加载失败时保留暗色占位。
  @ViewBuilder
  private var thumbnail: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Color.white.opacity(0.08))
      if let image {
        Image(uiImage: image)
          .resizable()
          .scaledToFill()
      } else {
        Image(systemName: "film")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
    }
    .frame(width: compact ? 74 : 86, height: compact ? 42 : 48)
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
  }

  /// 按毫秒格式化章节起点。
  private static func format(milliseconds: Int) -> String {
    let seconds = max(0, milliseconds / 1000)
    let hours = seconds / 3600
    let minutes = seconds / 60 % 60
    let remainder = seconds % 60
    return hours > 0
      ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
      : String(format: "%02d:%02d", minutes, remainder)
  }
}
