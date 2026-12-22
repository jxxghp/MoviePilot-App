import Foundation

/// 订阅海报主色调；明度由调用方根据卡片可读性统一约束。
public struct SubscribePosterTone: Equatable, Hashable, Sendable {
  /// 色相角度（0...359）。
  public let hue: Int
  /// 饱和度整数百分比（0...55），避免卡片底色过艳。
  public let saturation: Int

  /// 创建订阅海报主色调。
  public init(hue: Int, saturation: Int) {
    self.hue = ((hue % 360) + 360) % 360
    self.saturation = min(max(saturation, 0), 55)
  }

  /// 将主色调在指定明度与饱和度缩放系数下转为 sRGB 分量（0...1）。
  public func srgbComponents(
    lightness: Double = SubscribeCardBackdropSpec.toneLightness,
    saturationScale: Double = 1.0
  ) -> (red: Double, green: Double, blue: Double) {
    let s = min(max((Double(saturation) / 100.0) * saturationScale, 0.0), 1.0)
    let l = min(max(lightness, 0.0), 1.0)
    if s == 0 {
      return (l, l, l)
    }
    let chroma = (1.0 - abs(2.0 * l - 1.0)) * s
    let hPrime = Double(hue) / 60.0
    let x = chroma * (1.0 - abs(hPrime.truncatingRemainder(dividingBy: 2.0) - 1.0))
    let m = l - chroma / 2.0
    let (r1, g1, b1): (Double, Double, Double)
    switch hPrime {
    case 0..<1: (r1, g1, b1) = (chroma, x, 0)
    case 1..<2: (r1, g1, b1) = (x, chroma, 0)
    case 2..<3: (r1, g1, b1) = (0, chroma, x)
    case 3..<4: (r1, g1, b1) = (0, x, chroma)
    case 4..<5: (r1, g1, b1) = (x, 0, chroma)
    default: (r1, g1, b1) = (chroma, 0, x)
    }
    return (r1 + m, g1 + m, b1 + m)
  }
}

/// 订阅卡片横版画窗与增强可读性遮罩规范（三端统一常量）。
public enum SubscribeCardBackdropSpec {
  /// 梯度色标定义（归一化位置与不透明度）。
  public struct GradientStop: Equatable, Hashable, Sendable {
    /// 归一化位置（0...1）。
    public let location: Double
    /// 不透明度（0...1）。
    public let opacity: Double

    /// 创建梯度色标。
    public init(location: Double, opacity: Double) {
      self.location = location
      self.opacity = opacity
    }
  }

  /// 画窗起始横向比例（左侧 18% 为纯主色底板，不叠放剧照）。
  public static let windowStart: Double = 0.18
  /// 主色底板固定 HSL 明度（16%），保证深浅主题下画上白字均清晰可读。
  public static let toneLightness: Double = 0.16
  /// 暂停态主色饱和度衰减系数。
  public static let pausedToneSaturationFactor: Double = 0.45
  /// 背景图与主色底板同步淡入时长（秒）。
  public static let fadeDuration: Double = 0.28

  /// 右侧 82% 画窗左边缘软羽化蒙版色标。
  public static let windowMaskStops: [GradientStop] = [
    GradientStop(location: 0.00, opacity: 0.00),
    GradientStop(location: 0.05, opacity: 0.10),
    GradientStop(location: 0.10, opacity: 0.32),
    GradientStop(location: 0.15, opacity: 0.60),
    GradientStop(location: 0.20, opacity: 0.84),
    GradientStop(location: 0.25, opacity: 0.96),
    GradientStop(location: 0.30, opacity: 1.00),
  ]

  /// 原生行卡增强同色调横向暗影：向右延展至全幅且最右端保留 24% 压暗，保护状态胶囊、胶片刻度与时间条。
  public static let rowWindowShadeStops: [GradientStop] = [
    GradientStop(location: 0.00, opacity: 1.00),
    GradientStop(location: 0.12, opacity: 0.94),
    GradientStop(location: 0.24, opacity: 0.84),
    GradientStop(location: 0.38, opacity: 0.70),
    GradientStop(location: 0.52, opacity: 0.54),
    GradientStop(location: 0.68, opacity: 0.38),
    GradientStop(location: 0.84, opacity: 0.28),
    GradientStop(location: 1.00, opacity: 0.24),
  ]

  /// 原生行卡底部压暗渐变，稳稳托住胶片刻度与上线时间条。
  public static let rowWindowBottomStops: [GradientStop] = [
    GradientStop(location: 0.24, opacity: 0.00),
    GradientStop(location: 0.58, opacity: 0.38),
    GradientStop(location: 1.00, opacity: 0.66),
  ]

  /// 右上角扩展椭圆暗角半轴与中心不透明度，完整覆盖状态胶囊区域。
  public static let rowCornerRadiusX: Double = 104
  public static let rowCornerRadiusY: Double = 64
  public static let rowCornerAlpha: Double = 0.56

  /// 活跃态右侧剧照轻度压光与收饱和。
  public static let rowImageSaturation: Double = 0.94
  public static let rowImageBrightnessDelta: Double = -0.09
  /// 暂停态显著降饱和与压暗。
  public static let rowPausedSaturation: Double = 0.34
  public static let rowPausedBrightnessDelta: Double = -0.16

  /// 无独立横版剧照、回退竖版海报时的氛围化参数，避免左右同图套娃。
  public static let rowFallbackBlurRadius: Double = 14
  public static let rowFallbackScale: Double = 1.08
  public static let rowFallbackExtraShadeOpacity: Double = 0.26

  /// 规范化图片地址，过滤空白与 `null` / `none` 占位字面量。
  public static func normalizedArtworkReference(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else { return nil }
    let lowered = trimmed.lowercased()
    if lowered == "null" || lowered == "none" {
      return nil
    }
    return trimmed
  }

  /// 右侧画窗优先取横版 `backdrop`，缺失时回退 `poster`。
  public static func preferredBackdropReference(backdrop: String?, poster: String?) -> String? {
    normalizedArtworkReference(backdrop) ?? normalizedArtworkReference(poster)
  }

  /// 底板主色优先采样竖版 `poster`，缺失时才回退 `backdrop`。
  public static func preferredToneReference(backdrop: String?, poster: String?) -> String? {
    normalizedArtworkReference(poster) ?? normalizedArtworkReference(backdrop)
  }

  /// 判断右侧画窗是否缺少独立横版剧照而回退到了竖版海报（或两者地址相同）。
  public static func usesPosterFallbackAsBackdrop(backdrop: String?, poster: String?) -> Bool {
    guard let cleanPoster = normalizedArtworkReference(poster) else { return false }
    guard let cleanBackdrop = normalizedArtworkReference(backdrop) else { return true }
    return cleanBackdrop == cleanPoster
  }
}

/// 从非预乘 RGBA8888 像素提取订阅海报主色调（对齐 Web `getPosterToneFromPixels` 与 Android `subscriptionPosterToneFromArgb`）。
public enum SubscribePosterToneExtractor {
  /// 从 RGBA8888 像素数组提取主色调；无有效不透明像素时返回 `nil`。
  public static func extract(
    rgbaPixels: [UInt8],
    width: Int,
    height: Int,
    bytesPerRow: Int? = nil
  ) -> SubscribePosterTone? {
    rgbaPixels.withUnsafeBufferPointer { buffer in
      extract(rgbaPixels: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
    }
  }

  /// 从 RGBA8888 像素缓冲提取主色调，跳过 `alpha < 128` 像素并按饱和度与适中明度加权。
  public static func extract(
    rgbaPixels: UnsafeBufferPointer<UInt8>,
    width: Int,
    height: Int,
    bytesPerRow: Int? = nil
  ) -> SubscribePosterTone? {
    guard width > 0, height > 0 else { return nil }
    let rowStride = bytesPerRow ?? (width * 4)
    guard rowStride >= width * 4, rgbaPixels.count >= height * rowStride else { return nil }

    var red = 0.0
    var green = 0.0
    var blue = 0.0
    var total = 0.0

    for y in 0..<height {
      let rowBase = y * rowStride
      for x in 0..<width {
        let offset = rowBase + x * 4
        if rgbaPixels[offset + 3] < 128 { continue }
        let r = Double(rgbaPixels[offset])
        let g = Double(rgbaPixels[offset + 1])
        let b = Double(rgbaPixels[offset + 2])
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let saturation = maxC != 0.0 ? (maxC - minC) / maxC : 0.0
        let lightness = (maxC + minC) / 510.0
        let weight = 0.15 + saturation * max(0.0, 1.0 - abs(lightness - 0.5) * 1.6)
        red += r * weight
        green += g * weight
        blue += b * weight
        total += weight
      }
    }

    guard total > 0.0 else { return nil }
    return rgbToTone(red: red / total, green: green / total, blue: blue / total)
  }

  /// 将加权平均 RGB 转换为 HSL 色相与限幅饱和度（55% 上限）。
  private static func rgbToTone(red: Double, green: Double, blue: Double) -> SubscribePosterTone {
    let r = red / 255.0
    let g = green / 255.0
    let b = blue / 255.0
    let maxC = max(r, max(g, b))
    let minC = min(r, min(g, b))
    let lightness = (maxC + minC) / 2.0
    var hue = 0.0
    var saturation = 0.0

    if maxC != minC {
      let delta = maxC - minC
      saturation = lightness > 0.5 ? delta / (2.0 - maxC - minC) : delta / (maxC + minC)
      if maxC == r {
        hue = (g - b) / delta + (g < b ? 6.0 : 0.0)
      } else if maxC == g {
        hue = (b - r) / delta + 2.0
      } else {
        hue = (r - g) / delta + 4.0
      }
      hue *= 60.0
    }

    let roundedHue = Int(floor(hue + 0.5)) % 360
    let roundedSaturation = Int(floor(min(saturation, 0.55) * 100.0 + 0.5))
    return SubscribePosterTone(hue: roundedHue, saturation: roundedSaturation)
  }
}
