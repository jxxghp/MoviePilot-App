import CryptoKit
import Foundation
import ImageIO

/// 推送载荷中的来源图标引用；只描述去哪里取图标，不携带图标内容或凭据。
public enum NotificationIconReference: Equatable, Sendable {
  /// 当前实例的站点编号，图标由主 App 写入共享目录后读取。
  case site(Int)
  /// 插件图标文件名，按实例 `/plugin_icon/` 与官方插件仓库依次解析。
  case plugin(String)
  /// 无凭据的公开 HTTP(S) 图标地址。
  case remote(URL)

  /// 与服务端使用同一组格式规则，无法识别的引用一律视为没有图标。
  public init?(_ raw: String) {
    guard !raw.isEmpty, raw.utf8.count <= 2048 else { return nil }
    if raw.hasPrefix("site:") {
      let digits = raw.dropFirst("site:".count)
      guard (1...10).contains(digits.count), digits.first != "0",
        digits.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int(digits)
      else { return nil }
      self = .site(id)
      return
    }
    if raw.hasPrefix("plugin:") {
      let name = String(raw.dropFirst("plugin:".count))
      guard Self.isPluginFileName(name) else { return nil }
      self = .plugin(name)
      return
    }
    guard let url = NotificationMedia.publicImageURL(raw) else { return nil }
    self = .remote(url)
  }

  /// 文件名只允许字母、数字和少量标点，首字符不能是点号，杜绝路径穿越。
  private static func isPluginFileName(_ name: String) -> Bool {
    let bytes = Array(name.utf8)
    guard (1...128).contains(bytes.count), let first = bytes.first, isAlphanumeric(first)
    else { return false }
    return bytes.allSatisfy { isAlphanumeric($0) || [46, 95, 43, 45].contains($0) }
  }

  /// 判断 ASCII 字母或数字。
  private static func isAlphanumeric(_ byte: UInt8) -> Bool {
    (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
  }
}

/// 通知扩展需要补全的媒体：右侧海报与左侧来源图标，均为可选。
public struct NotificationMedia: Equatable, Sendable {
  public let address: ServerAddress
  public let image: URL?
  public let icon: NotificationIconReference?

  /// 解析 APNs `moviepilot` 对象；实例地址无效或没有任何媒体时返回 nil，通知按原样展示。
  public init?(payload: [String: String]) {
    guard let origin = payload["origin"], let address = try? ServerAddress(origin) else {
      return nil
    }
    let image = payload["image"].flatMap(Self.publicImageURL)
    let icon = payload["icon"].flatMap(NotificationIconReference.init)
    guard image != nil || icon != nil else { return nil }
    self.address = address
    self.image = image
    self.icon = icon
  }

  /// 来源图标的候选下载地址，按顺序尝试；站点图标只读共享目录，不走网络。
  public var iconCandidates: [URL] {
    switch icon {
    case .remote(let url):
      return [url]
    case .plugin(let name):
      guard
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
      else { return [] }
      return [
        URL(string: "plugin_icon/\(encoded)", relativeTo: address.url)?.absoluteURL,
        URL(
          string:
            "https://raw.githubusercontent.com/jxxghp/MoviePilot-Plugins/main/icons/\(encoded)"
        ),
      ].compactMap { $0 }
    case .site, .none:
      return []
    }
  }

  /// 同一实例的同一来源使用稳定标识，系统据此归并同一站点或插件的通知。
  public var senderIdentifier: String? {
    let source: String
    switch icon {
    case .site(let id): source = "site:\(id)"
    case .plugin(let name): source = "plugin:\(name)"
    case .remote(let url): source = url.absoluteString
    case .none: return nil
    }
    return NotificationIconStore.digest("\(address.url.absoluteString)|\(source)")
  }

  /// 只接受无凭据、无空白与控制字符的 HTTP(S) 地址。
  static func publicImageURL(_ raw: String) -> URL? {
    guard !raw.isEmpty, raw.utf8.count <= 2048, !raw.contains("\\"),
      !raw.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 }),
      let components = URLComponents(string: raw),
      let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
      components.host?.isEmpty == false, components.user == nil, components.password == nil,
      let url = components.url
    else { return nil }
    return url
  }
}

/// App Group 下的通知图标共享目录：主 App 写入站点图标，通知扩展读取并缓存公开图标。
public enum NotificationIconStore {
  /// 单个图标文件的大小上限，超出即拒绝读写。
  public static let maximumIconBytes = 512 * 1024

  /// 当前已签名可执行文件授权的共享容器；没有共享组时返回 nil，通知退回普通样式。
  public static func sharedContainerURL() -> URL? {
    guard let group = WidgetSharedStorage.groupIdentifier else { return nil }
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
  }

  /// 通知图标的独立工作目录，不与小组件数据混放。
  public static func rootDirectory(in container: URL) -> URL {
    container.appendingPathComponent("MoviePilotNotificationIcons-v1", isDirectory: true)
  }

  /// 站点图标按实例地址分目录，不同实例的相同站点编号互不串用。
  public static func siteIconURL(in container: URL, address: ServerAddress, siteID: Int) -> URL {
    instanceDirectory(in: container, address: address)
      .appendingPathComponent("site-\(siteID).png")
  }

  /// 公开图标按完整地址散列缓存，文件名不暴露地址本身。
  public static func remoteIconURL(in container: URL, url: URL) -> URL {
    rootDirectory(in: container)
      .appendingPathComponent("remote", isDirectory: true)
      .appendingPathComponent("\(digest(url.absoluteString)).png")
  }

  /// 读取已缓存的图标字节；缺失、为空或超限都视为没有图标。
  public static func read(_ url: URL) -> Data? {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      size > 0, size <= maximumIconBytes
    else { return nil }
    return try? Data(contentsOf: url)
  }

  /// 原子写入图标字节；首次解锁后即可读取，保证锁屏到达的通知也能显示图标。
  public static func write(_ data: Data, to url: URL) throws {
    guard !data.isEmpty, data.count <= maximumIconBytes else {
      throw WidgetDataError.oversizedData
    }
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    #if os(iOS)
      try data.write(
        to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
      try data.write(to: url, options: .atomic)
    #endif
  }

  /// 删除已保存实例时清理它的站点图标，公开图标缓存与其他实例不受影响。
  public static func removeSiteIcons(in container: URL, address: ServerAddress) {
    try? FileManager.default.removeItem(at: instanceDirectory(in: container, address: address))
  }

  /// 实例目录名取规范化地址的散列，不把实例地址写进文件系统。
  private static func instanceDirectory(in container: URL, address: ServerAddress) -> URL {
    rootDirectory(in: container)
      .appendingPathComponent("instance-\(digest(address.url.absoluteString))", isDirectory: true)
  }

  /// SHA-256 十六进制摘要，用作目录名、文件名与来源标识。
  static func digest(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

/// 通知图片转码：把任意受支持的位图缩放并转成系统通知接受的 PNG 或 JPEG。
public enum NotificationImageCodec {
  /// 输出格式；图标保留透明通道用 PNG，海报用 JPEG 控制体积。
  public enum Format: Sendable {
    case png
    case jpeg
  }

  /// 输入字节上限，超出即放弃，避免在内存受限的扩展中解码超大文件。
  public static let maximumInputBytes = 8 * 1024 * 1024
  /// 源图单边像素上限，超出即放弃。
  public static let maximumSourcePixels = 12_000

  /// 按最长边缩放并重新编码；无法解码、尺寸异常或编码失败时返回 nil。
  public static func transcode(_ data: Data, maximumPixelSize: Int, format: Format) -> Data? {
    guard data.count > 16, data.count <= maximumInputBytes, maximumPixelSize > 0,
      let source = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      (1...maximumSourcePixels).contains(width), (1...maximumSourcePixels).contains(height)
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let output = NSMutableData()
    let type = (format == .png ? "public.png" : "public.jpeg") as CFString
    guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else {
      return nil
    }
    let encoding: [CFString: Any] =
      format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.85] : [:]
    CGImageDestinationAddImage(destination, image, encoding as CFDictionary)
    guard CGImageDestinationFinalize(destination), output.length > 0 else { return nil }
    return output as Data
  }
}
