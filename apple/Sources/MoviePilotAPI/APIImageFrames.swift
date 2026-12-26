import Foundation
import ImageIO

/// 保留原始字节的 ImageIO 帧源；解码串行化且不缓存展开帧，避免长动图占满内存。
public final class APIImageFrames: @unchecked Sendable {
  public let data: Data
  public let frameCount: Int
  public let loopCount: Int
  public let maximumPixelSize: Int
  private let source: CGImageSource
  private let lock = NSLock()
  private let dictionaryKey: CFString
  private let delayKey: CFString
  private let unclampedDelayKey: CFString

  /// 限制传输体积、帧数与单帧像素，系统不支持的动画格式自然退化为首帧。
  public init?(data: Data, maximumPixelSize: Int) {
    guard !data.isEmpty, data.count <= APIImage.maximumBytes,
      let source = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(source) > 0
    else { return nil }
    self.data = data
    self.source = source
    self.maximumPixelSize = min(max(maximumPixelSize, 48), 1280)
    let type = CGImageSourceGetType(source) as String? ?? ""
    let loopKey: CFString
    if type == "com.compuserve.gif" {
      dictionaryKey = kCGImagePropertyGIFDictionary
      delayKey = kCGImagePropertyGIFDelayTime
      unclampedDelayKey = kCGImagePropertyGIFUnclampedDelayTime
      loopKey = kCGImagePropertyGIFLoopCount
    } else if type == "org.webmproject.webp" {
      dictionaryKey = kCGImagePropertyWebPDictionary
      delayKey = kCGImagePropertyWebPDelayTime
      unclampedDelayKey = kCGImagePropertyWebPUnclampedDelayTime
      loopKey = kCGImagePropertyWebPLoopCount
    } else {
      dictionaryKey = kCGImagePropertyPNGDictionary
      delayKey = kCGImagePropertyAPNGDelayTime
      unclampedDelayKey = kCGImagePropertyAPNGUnclampedDelayTime
      loopKey = kCGImagePropertyAPNGLoopCount
    }
    let count = CGImageSourceGetCount(source)
    frameCount = count <= 500 ? count : 1
    let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
    let metadata = properties?[dictionaryKey] as? [CFString: Any]
    let loops = (metadata?[loopKey] as? NSNumber)?.intValue ?? 0
    loopCount = loops > 0 && type == "com.compuserve.gif" ? loops + 1 : max(0, loops)
  }

  /// 按需获取一帧缩略图，不把全尺寸像素或整段动画预先展开。
  public func frame(at index: Int) -> CGImage? {
    guard (0..<frameCount).contains(index) else { return nil }
    lock.lock()
    defer { lock.unlock() }
    return CGImageSourceCreateThumbnailAtIndex(
      source, index,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
        kCGImageSourceShouldCache: false,
      ] as CFDictionary)
  }

  /// 保留各帧时长；缺失或接近零的延时回退 100ms，防止恶意图片忙循环。
  public func duration(at index: Int) -> TimeInterval {
    guard (0..<frameCount).contains(index) else { return 0.1 }
    lock.lock()
    defer { lock.unlock() }
    let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
    let metadata = properties?[dictionaryKey] as? [CFString: Any]
    let duration =
      (metadata?[unclampedDelayKey] as? NSNumber)?.doubleValue
      ?? (metadata?[delayKey] as? NSNumber)?.doubleValue ?? 0.1
    return duration.isFinite && duration >= 0.02 ? min(duration, 60) : 0.1
  }
}
