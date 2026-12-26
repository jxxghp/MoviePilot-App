import Foundation

/// 直连播放可选择的输出上限，实际尺寸由当前内核报告。
public enum EmbyQuality: Int, CaseIterable, Sendable {
  case original = 0
  case fullHD = 1080
  case hd = 720
  case sd = 480

  public var label: String {
    self == .original ? "原画" : "\(rawValue)p · \(mbps) Mbps"
  }

  public var mbps: Int {
    switch self {
    case .original: 0
    case .fullHD: 8
    case .hd: 4
    case .sd: 2
    }
  }
}

/// 从已协商的直连构造本次会话的播放和结束地址，拒绝跨版本与跨服务器切换。
public struct EmbyDirectSession: Sendable {
  public let sourceID: String
  public let sessionID: String
  public let route: PlaybackRouteCandidate
  public let headers: [String: String]
  private let parts: URLComponents

  /// 播放器预检可能转到其他站点，只有仍在原直连路径的 Emby 视频可切换。
  public init?(
    route: PlaybackRouteCandidate, preparedURL: URL, serverType: String?, isAudio: Bool,
    sourceID: String?, sessionID: String?
  ) {
    guard !isAudio, serverType?.lowercased() == "emby", !route.requiresSameOriginAuth,
      route.kind == .serverLan || route.kind == .serverWan,
      PlaybackRoutePlanner.isSafeHttpURL(route.url),
      PlaybackRoutePlanner.isSameHttpOrigin(route.url, preparedURL.absoluteString),
      let parts = URLComponents(string: route.url),
      parts.percentEncodedPath
        == URLComponents(url: preparedURL, resolvingAgainstBaseURL: false)?.percentEncodedPath,
      let token = route.headers.first(where: { $0.key.lowercased() == "x-emby-token" })?.value,
      !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    let path = parts.percentEncodedPath.components(separatedBy: "/").suffix(3)
    guard path.count == 3, path.first?.lowercased() == "videos",
      path.last?.lowercased() == "stream",
      let item = path.dropFirst().first?.removingPercentEncoding, !item.isEmpty,
      !item.contains("/"), !item.contains("\\"), item != ".", item != ".."
    else { return nil }
    /// 重复参数无法唯一识别转码任务。
    func identifier(_ key: String) -> String? {
      let values = parts.queryItems?.filter { $0.name.lowercased() == key.lowercased() } ?? []
      guard values.count == 1, let value = values.first?.value,
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { return nil }
      return value
    }
    guard let source = identifier("MediaSourceId"), let session = identifier("PlaySessionId"),
      sourceID?.isEmpty != false || source == sourceID, sessionID == session
    else { return nil }
    self.sourceID = source
    self.sessionID = session
    self.route = route
    self.parts = parts
    self.headers = route.headers.filter {
      ["x-emby-token", "x-emby-authorization", "user-agent"].contains($0.key.lowercased())
    }
  }

  /// 每次重新转码都使用新的会话，同一部影片的不同版本不可混用。
  public func canReplace(_ previous: Self) -> Bool {
    route.kind == previous.route.kind && sourceID == previous.sourceID
      && sessionID != previous.sessionID
      && parts.percentEncodedPath == previous.parts.percentEncodedPath
      && PlaybackRoutePlanner.isSameHttpOrigin(previous.route.url, route.url)
  }

  /// 保留反代路径并重建查询，不携带原画的静态播放参数。
  public func playlist(_ quality: EmbyQuality, deviceID: String) -> URL? {
    guard quality != .original, !deviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    var target = parts
    target.percentEncodedPath = String(parts.percentEncodedPath.dropLast(6)) + "master.m3u8"
    target.queryItems = [
      .init(name: "MediaSourceId", value: sourceID), .init(name: "DeviceId", value: deviceID),
      .init(name: "PlaySessionId", value: sessionID), .init(name: "VideoCodec", value: "h264"),
      .init(name: "AudioCodec", value: "aac"),
      .init(name: "VideoBitrate", value: String(quality.mbps * 1_000_000)),
      .init(name: "AudioBitrate", value: "128000"),
      .init(name: "MaxWidth", value: String(quality.rawValue * 16 / 9)),
      .init(name: "MaxHeight", value: String(quality.rawValue)),
      .init(name: "EnableAutoStreamCopy", value: "false"),
      .init(name: "AllowVideoStreamCopy", value: "false"),
      .init(name: "SegmentContainer", value: "ts"),
      .init(name: "TranscodeReasons", value: "ContainerBitrateExceedsLimit"),
    ]
    target.percentEncodedQuery = target.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")
    return target.url
  }

  /// 停止目标必须精确到本设备和上游会话。
  public func stopURL(deviceID: String) -> URL? {
    guard !deviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    var target = parts
    target.percentEncodedPath =
      parts.percentEncodedPath.components(separatedBy: "/").dropLast(2).joined(separator: "/")
      + "/ActiveEncodings"
    target.queryItems = [
      .init(name: "DeviceId", value: deviceID), .init(name: "PlaySessionId", value: sessionID),
    ]
    target.percentEncodedQuery = target.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")
    return target.url
  }
}
