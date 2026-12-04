import Foundation

/// 插件卡片图标提取并归一化后的 sRGB 强调色，供三端统一驱动卡片顶部渐变与浅色光晕。
public struct PluginCardAccentRGB: Equatable, Hashable, Sendable {
  public let r: UInt8
  public let g: UInt8
  public let b: UInt8

  public init(r: UInt8, g: UInt8, b: UInt8) {
    self.r = r
    self.g = g
    self.b = b
  }

  /// `[0, 1]` 归一化红通道。
  public var redFraction: Double { Double(r) / 255.0 }
  /// `[0, 1]` 归一化绿通道。
  public var greenFraction: Double { Double(g) / 255.0 }
  /// `[0, 1]` 归一化蓝通道。
  public var blueFraction: Double { Double(b) / 255.0 }

  /// 六位十六进制颜色字符串（如 `#3a8ee6`）。
  public var hex: String {
    String(format: "#%02x%02x%02x", r, g, b)
  }
}

/// 对齐 Web `extractDominantColor`（`selectVibrantSwatch`）与 `normalizePluginAccentColor`（OKLCH 色域归一化）算法。
public enum PluginCardAccentColor {
  private static let paletteSwatchCount = 6
  private static let nearWhiteChannelThreshold = 238
  private static let nearBlackChannelThreshold = 18
  private static let minBrandChroma = 0.08
  private static let minBrandSaturation = 0.14

  private static let pluginAccentMinLightness = 0.48
  private static let pluginAccentMaxLightness = 0.76
  private static let pluginAccentMaxChroma = 0.18
  private static let neutralChromaThreshold = 0.02
  private static let gamutSearchIterations = 24
  private static let minAlphaThreshold: UInt8 = 128

  private struct Oklab {
    let lightness: Double
    let a: Double
    let b: Double
  }

  private struct Oklch {
    let lightness: Double
    let chroma: Double
    let hue: Double
  }

  private struct ColorBucket {
    var count: Int = 0
    var sumR: Int = 0
    var sumG: Int = 0
    var sumB: Int = 0
  }

  /// 解析六位十六进制色值（兼容有无 `#` 前缀）。
  public static func parseHex(_ color: String?) -> PluginCardAccentRGB? {
    guard let color else { return nil }
    let trimmed = color.trimmingCharacters(in: .whitespacesAndNewlines)
    let raw = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
    guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
    return PluginCardAccentRGB(
      r: UInt8((value >> 16) & 0xFF),
      g: UInt8((value >> 8) & 0xFF),
      b: UInt8(value & 0xFF)
    )
  }

  /// 解析十六进制色值并执行插件卡 OKLCH 可读性归一化。
  public static func normalizeHex(_ color: String?) -> PluginCardAccentRGB? {
    guard let parsed = parseHex(color) else { return nil }
    return normalize(parsed)
  }

  /// 从候选调色板中筛选高饱和度品牌色，排除近白圆底、近黑背景与抗锯齿中性灰边。
  /// 若全部色板均为中性灰或极端明度，则返回 `nil` 交由主色回退处理。
  public static func selectVibrantSwatch(from palette: [PluginCardAccentRGB])
    -> PluginCardAccentRGB?
  {
    var bestSwatch: PluginCardAccentRGB?
    var bestScore = -1.0

    for (index, swatch) in palette.enumerated() {
      let r = Int(swatch.r)
      let g = Int(swatch.g)
      let b = Int(swatch.b)
      if r > nearWhiteChannelThreshold && g > nearWhiteChannelThreshold
        && b > nearWhiteChannelThreshold
      {
        continue
      }
      if r < nearBlackChannelThreshold && g < nearBlackChannelThreshold
        && b < nearBlackChannelThreshold
      {
        continue
      }

      let maxChannel = Double(max(r, max(g, b))) / 255.0
      let minChannel = Double(min(r, min(g, b))) / 255.0
      let chroma = maxChannel - minChannel
      let saturation = maxChannel == 0 ? 0.0 : chroma / maxChannel
      if chroma < minBrandChroma && saturation < minBrandSaturation {
        continue
      }

      // 兼顾色彩纯度与色簇像素占比，避免极小面积杂色压过主品牌色相。
      let prominenceWeight = max(0.55, 1.0 - Double(index) * 0.06)
      let score = (chroma * 0.68 + saturation * 0.32) * prominenceWeight
      if score > bestScore {
        bestScore = score
        bestSwatch = swatch
      }
    }

    return bestSwatch
  }

  /// 将插件图标主色在 OKLCH 空间归一化到可读亮度与色度范围内，同时保持品牌色相与中性色属性。
  public static func normalize(_ color: PluginCardAccentRGB) -> PluginCardAccentRGB {
    let source = oklabToOklch(
      srgbToOklab(
        r: color.redFraction,
        g: color.greenFraction,
        b: color.blueFraction
      )
    )
    let chroma =
      source.chroma < neutralChromaThreshold
      ? source.chroma
      : min(source.chroma, pluginAccentMaxChroma)
    let clampedLightness = clamp(
      source.lightness,
      minValue: pluginAccentMinLightness,
      maxValue: pluginAccentMaxLightness
    )
    let mapped = mapChromaToSrgb(
      Oklch(lightness: clampedLightness, chroma: chroma, hue: source.hue)
    )
    let linear = oklabToLinearSrgb(oklchToOklab(mapped))
    let r = UInt8((clamp(linearToSrgb(linear.0), minValue: 0, maxValue: 1) * 255.0).rounded())
    let g = UInt8((clamp(linearToSrgb(linear.1), minValue: 0, maxValue: 1) * 255.0).rounded())
    let b = UInt8((clamp(linearToSrgb(linear.2), minValue: 0, maxValue: 1) * 255.0).rounded())
    return PluginCardAccentRGB(r: r, g: g, b: b)
  }

  /// 从 RGBA8888（非预乘或已反预乘）像素缓冲提取高饱和品牌主色并归一化。
  public static func extractDominantAccent(
    rgbaPixels: [UInt8],
    width: Int,
    height: Int,
    bytesPerRow: Int? = nil
  ) -> PluginCardAccentRGB? {
    rgbaPixels.withUnsafeBufferPointer { buffer in
      extractDominantAccent(
        rgbaPixels: buffer,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow
      )
    }
  }

  /// 从 RGBA8888 像素缓冲提取最多 6 个代表色簇，优先选取高饱和品牌色并执行 OKLCH 归一化。
  public static func extractDominantAccent(
    rgbaPixels: UnsafeBufferPointer<UInt8>,
    width: Int,
    height: Int,
    bytesPerRow: Int? = nil
  ) -> PluginCardAccentRGB? {
    guard width > 0, height > 0 else { return nil }
    let rowStride = bytesPerRow ?? (width * 4)
    guard rowStride >= width * 4, rgbaPixels.count >= height * rowStride else { return nil }

    // 4-bit/通道量化（4096 桶）快速聚合色簇，兼顾小图标精度与 O(N) 性能。
    var buckets: [Int: ColorBucket] = [:]
    buckets.reserveCapacity(64)

    for y in 0..<height {
      let rowBase = y * rowStride
      for x in 0..<width {
        let offset = rowBase + x * 4
        let a = rgbaPixels[offset + 3]
        if a < minAlphaThreshold { continue }

        let r = Int(rgbaPixels[offset])
        let g = Int(rgbaPixels[offset + 1])
        let b = Int(rgbaPixels[offset + 2])
        let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
        var bucket = buckets[key] ?? ColorBucket()
        bucket.count += 1
        bucket.sumR += r
        bucket.sumG += g
        bucket.sumB += b
        buckets[key] = bucket
      }
    }

    guard !buckets.isEmpty else { return nil }

    let topBuckets = buckets.values
      .sorted { lhs, rhs in
        if lhs.count != rhs.count { return lhs.count > rhs.count }
        return lhs.sumR + lhs.sumG + lhs.sumB > rhs.sumR + rhs.sumG + rhs.sumB
      }
      .prefix(paletteSwatchCount)

    let palette: [PluginCardAccentRGB] = topBuckets.map { bucket in
      PluginCardAccentRGB(
        r: UInt8(min(255, max(0, Int((Double(bucket.sumR) / Double(bucket.count)).rounded())))),
        g: UInt8(min(255, max(0, Int((Double(bucket.sumG) / Double(bucket.count)).rounded())))),
        b: UInt8(min(255, max(0, Int((Double(bucket.sumB) / Double(bucket.count)).rounded()))))
      )
    }

    guard let selected = selectVibrantSwatch(from: palette) ?? palette.first else { return nil }
    return normalize(selected)
  }

  // MARK: - OKLab / OKLCH Color Space Helpers

  private static func clamp(_ value: Double, minValue: Double, maxValue: Double) -> Double {
    min(maxValue, max(minValue, value))
  }

  private static func srgbToLinear(_ channel: Double) -> Double {
    channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
  }

  private static func linearToSrgb(_ channel: Double) -> Double {
    channel <= 0.0031308 ? 12.92 * channel : 1.055 * pow(channel, 1.0 / 2.4) - 0.055
  }

  private static func srgbToOklab(r: Double, g: Double, b: Double) -> Oklab {
    let lr = srgbToLinear(r)
    let lg = srgbToLinear(g)
    let lb = srgbToLinear(b)
    let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
    let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
    let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
    return Oklab(
      lightness: 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
      a: 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
      b: 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
    )
  }

  private static func oklabToLinearSrgb(_ lab: Oklab) -> (Double, Double, Double) {
    let lRoot = lab.lightness + 0.3963377774 * lab.a + 0.2158037573 * lab.b
    let mRoot = lab.lightness - 0.1055613458 * lab.a - 0.0638541728 * lab.b
    let sRoot = lab.lightness - 0.0894841775 * lab.a - 1.291485548 * lab.b
    let l = lRoot * lRoot * lRoot
    let m = mRoot * mRoot * mRoot
    let s = sRoot * sRoot * sRoot
    return (
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s
    )
  }

  private static func oklabToOklch(_ lab: Oklab) -> Oklch {
    Oklch(
      lightness: lab.lightness,
      chroma: hypot(lab.a, lab.b),
      hue: atan2(lab.b, lab.a)
    )
  }

  private static func oklchToOklab(_ lch: Oklch) -> Oklab {
    Oklab(
      lightness: lch.lightness,
      a: lch.chroma * cos(lch.hue),
      b: lch.chroma * sin(lch.hue)
    )
  }

  private static func isInSrgbGamut(_ lch: Oklch) -> Bool {
    let (r, g, b) = oklabToLinearSrgb(oklchToOklab(lch))
    return r >= 0 && r <= 1 && g >= 0 && g <= 1 && b >= 0 && b <= 1
  }

  private static func mapChromaToSrgb(_ lch: Oklch) -> Oklch {
    if isInSrgbGamut(lch) { return lch }
    var lower = 0.0
    var upper = lch.chroma
    for _ in 0..<gamutSearchIterations {
      let mid = (lower + upper) / 2.0
      if isInSrgbGamut(Oklch(lightness: lch.lightness, chroma: mid, hue: lch.hue)) {
        lower = mid
      } else {
        upper = mid
      }
    }
    return Oklch(lightness: lch.lightness, chroma: lower, hue: lch.hue)
  }
}
