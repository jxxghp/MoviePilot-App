import Foundation
import Intents
import MoviePilotCore
import UserNotifications

/// 通知服务扩展入口：为带媒体的推送补上右侧海报和左侧来源图标，任何失败都按原样展示。
final class NotificationMediaService: UNNotificationServiceExtension, @unchecked Sendable {
  private let lock = NSLock()
  private var handler: ((UNNotificationContent) -> Void)?
  private var original: UNNotificationContent?
  private var work: Task<Void, Never>?

  /// 载荷没有可识别媒体时立即原样交付；否则并行加载海报与图标后一次性交付。
  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    lock.withLock {
      handler = contentHandler
      original = request.content
    }
    guard let payload = request.content.userInfo["moviepilot"] as? [String: String],
      let media = NotificationMedia(payload: payload)
    else {
      deliver(nil)
      return
    }
    let task = Task { [weak self] in
      let loaded = await NotificationMediaLoader.load(media)
      guard !Task.isCancelled else { return }
      self?.deliver(loaded)
    }
    lock.withLock { work = task }
  }

  /// 系统即将回收扩展时取消加载并交付原始通知，保证通知不被吞掉。
  override func serviceExtensionTimeWillExpire() {
    lock.withLock { work }?.cancel()
    deliver(nil)
  }

  /// 回调只调用一次；加载完成与超时竞争时以先到者为准。
  private func deliver(_ loaded: LoadedNotificationMedia?) {
    let pending = lock.withLock { () -> ((UNNotificationContent) -> Void, UNNotificationContent)? in
      guard let handler, let original else { return nil }
      self.handler = nil
      return (handler, original)
    }
    guard let (handler, original) = pending else { return }
    handler(loaded.map { NotificationMediaComposer.compose(original, with: $0) } ?? original)
  }
}

/// 已加载到本地的通知媒体，只含可跨并发域传递的值。
struct LoadedNotificationMedia: Sendable {
  /// 已转码为 JPEG 的海报临时文件。
  let posterFile: URL?
  /// 已转码为 PNG 的来源图标字节。
  let avatar: Data?
  /// 来源的稳定标识，没有来源图标时为空。
  let senderIdentifier: String?
}

/// 媒体加载：海报走网络，站点图标读共享目录，插件与公开图标先读缓存再走网络。
enum NotificationMediaLoader {
  private static let posterTimeout: TimeInterval = 12
  private static let iconTimeout: TimeInterval = 6
  private static let iconDownloadLimit = 2 * 1024 * 1024

  /// 海报与图标互不依赖，并行加载；各自失败只影响自己。
  static func load(_ media: NotificationMedia) async -> LoadedNotificationMedia {
    async let poster = posterFile(media.image)
    async let avatar = iconData(media)
    return await LoadedNotificationMedia(
      posterFile: poster, avatar: avatar, senderIdentifier: media.senderIdentifier)
  }

  /// 下载海报并统一转成 JPEG 临时文件，系统创建附件时会把它移入自己的存储。
  private static func posterFile(_ url: URL?) async -> URL? {
    guard let url,
      let data = await fetch(
        url, limit: NotificationImageCodec.maximumInputBytes, timeout: posterTimeout),
      let jpeg = NotificationImageCodec.transcode(data, maximumPixelSize: 1024, format: .jpeg)
    else { return nil }
    let file = FileManager.default.temporaryDirectory
      .appendingPathComponent("\(UUID().uuidString).jpg")
    do {
      try jpeg.write(to: file, options: .atomic)
      return file
    } catch {
      return nil
    }
  }

  /// 站点图标只读主 App 镜像的副本；其余图标先查缓存，未命中再按候选地址依次下载并缓存转码结果。
  private static func iconData(_ media: NotificationMedia) async -> Data? {
    let container = NotificationIconStore.sharedContainerURL()
    if case .site(let siteID) = media.icon {
      guard let container else { return nil }
      return NotificationIconStore.read(
        NotificationIconStore.siteIconURL(in: container, address: media.address, siteID: siteID))
    }
    let candidates = media.iconCandidates.map { url in
      (url: url, cached: container.map { NotificationIconStore.remoteIconURL(in: $0, url: url) })
    }
    // 先查完所有候选的缓存再联网：首选地址不可达时，已缓存的后备图标不必等它超时。
    for case let cached? in candidates.map(\.cached) {
      if let data = NotificationIconStore.read(cached) { return data }
    }
    for (url, cached) in candidates {
      guard !Task.isCancelled,
        let raw = await fetch(url, limit: iconDownloadLimit, timeout: iconTimeout),
        let png = NotificationImageCodec.transcode(raw, maximumPixelSize: 256, format: .png)
      else { continue }
      if let cached { try? NotificationIconStore.write(png, to: cached) }
      return png
    }
    return nil
  }

  /// 无 Cookie、无凭据的临时会话；边收边计数，超过上限立即中止，避免撑爆扩展内存。
  private static func fetch(_ url: URL, limit: Int, timeout: TimeInterval) async -> Data? {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForRequest = timeout
    configuration.timeoutIntervalForResource = timeout
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url)
    request.setValue("image/*", forHTTPHeaderField: "Accept")
    guard let (bytes, response) = try? await session.bytes(for: request),
      let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
      http.expectedContentLength <= Int64(limit)
    else { return nil }
    var data = Data()
    if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
    do {
      for try await byte in bytes {
        guard data.count < limit else { return nil }
        data.append(byte)
      }
    } catch {
      return nil
    }
    return data
  }
}

/// 把已加载的媒体合成到通知内容：海报作为附件显示在右侧，来源图标作为发送者头像显示在左侧。
enum NotificationMediaComposer {
  /// 两种媒体相互独立；任一步失败都保留已完成的部分，最差退回原始通知。
  static func compose(
    _ original: UNNotificationContent, with loaded: LoadedNotificationMedia
  ) -> UNNotificationContent {
    guard let content = original.mutableCopy() as? UNMutableNotificationContent else {
      return original
    }
    if let file = loaded.posterFile,
      let attachment = try? UNNotificationAttachment(identifier: "poster", url: file, options: nil)
    {
      content.attachments = [attachment]
    }
    guard let avatar = loaded.avatar, let sender = loaded.senderIdentifier else { return content }
    return communication(content, avatar: avatar, senderIdentifier: sender) ?? content
  }

  /// 以原标题作为发送者名称，保持“标题 + 正文”的阅读顺序，只把左侧图标换成来源图标。
  private static func communication(
    _ content: UNMutableNotificationContent, avatar: Data, senderIdentifier: String
  ) -> UNNotificationContent? {
    let image = INImage(imageData: avatar)
    let sender = INPerson(
      personHandle: INPersonHandle(value: senderIdentifier, type: .unknown), nameComponents: nil,
      displayName: content.title.isEmpty ? "MoviePilot" : content.title, image: image,
      contactIdentifier: nil, customIdentifier: senderIdentifier)
    let intent = INSendMessageIntent(
      recipients: nil, outgoingMessageType: .outgoingMessageText, content: content.body,
      speakableGroupName: nil, conversationIdentifier: senderIdentifier, serviceName: nil,
      sender: sender, attachments: nil)
    intent.setImage(image, forParameterNamed: \.sender)
    let interaction = INInteraction(intent: intent, response: nil)
    interaction.direction = .incoming
    interaction.donate(completion: nil)
    return try? content.updating(from: intent)
  }
}
