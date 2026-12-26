import Foundation

/// 单色通道三元组（sRGB `0...1`），供 `MoviePilotCore` 在无 UIKit/SwiftUI 依赖的环境下进行流光色板推导与单测验证。
public struct AmbientRGBColor: Equatable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double

  /// 使用 sRGB 分量构造颜色，自动钳位至 `[0, 1]` 避免越界。
  public init(red: Double, green: Double, blue: Double) {
    self.red = Self.clamp01(red)
    self.green = Self.clamp01(green)
    self.blue = Self.clamp01(blue)
  }

  /// Rec.709 相对亮度近似值，用于控制深/浅色模式下的文本可读性与流光对比度边界。
  public var luminance: Double {
    0.2126 * red + 0.7152 * green + 0.0722 * blue
  }

  /// 三通道极差（近似色度），用于区分极简石墨等低饱和中性色板与彩色主题色板。
  public var chroma: Double {
    max(red, max(green, blue)) - min(red, min(green, blue))
  }

  /// 与目标颜色按比例 `t` 线性插值。
  public func blended(with other: AmbientRGBColor, ratio t: Double) -> AmbientRGBColor {
    let clamped = Self.clamp01(t)
    return AmbientRGBColor(
      red: red + (other.red - red) * clamped,
      green: green + (other.green - green) * clamped,
      blue: blue + (other.blue - blue) * clamped
    )
  }

  /// 与另一颜色在 sRGB 空间中的最大单通道差值。
  public func maxChannelDistance(to other: AmbientRGBColor) -> Double {
    max(abs(red - other.red), max(abs(green - other.green), abs(blue - other.blue)))
  }

  private static func clamp01(_ value: Double) -> Double {
    guard value.isFinite else { return 0 }
    return min(max(value, 0), 1)
  }
}

/// 归一化二维坐标点（`0...1`），供 `MeshGradient` 与 `LinearGradient` 共享纯数学轨迹。
public struct AmbientNormalizedPoint: Equatable, Sendable {
  public var x: Double
  public var y: Double

  /// 构造归一化坐标点。
  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

/// 可暂停的流光动画连续相位时钟：
/// - 前台活跃时按真实经过时间连续推进，退后台/低电量/关闭动态开关时立即冻结当前相位；
/// - 再次回到前台时从冻结相位无缝衔接，避免退后台重回前台时画面归零或向前跳变。
public struct CinematicAmbientPhaseClock: Equatable, Sendable {
  /// 已累计的有效活跃相位（秒）。
  public private(set) var accumulatedPhase: TimeInterval
  /// 当前连续运行的起始时刻；`nil` 表示处于暂停冻结状态。
  public private(set) var activeSince: Date?

  /// 当前时钟是否处于推进状态。
  public var isRunning: Bool {
    activeSince != nil
  }

  /// 初始化流光相位时钟。
  public init(initialPhase: TimeInterval = 0, runningSince: Date? = nil) {
    self.accumulatedPhase = initialPhase.isFinite ? max(0, initialPhase) : 0
    self.activeSince = runningSince
  }

  /// 在指定时刻查询当前连续相位（秒）；暂停态返回冻结相位，运行态在冻结相位上叠加单调非负增量。
  public func phase(at date: Date) -> TimeInterval {
    guard let activeSince else {
      return accumulatedPhase
    }
    let delta = date.timeIntervalSince(activeSince)
    guard delta.isFinite, delta > 0 else {
      return accumulatedPhase
    }
    return accumulatedPhase + delta
  }

  /// 切换运行/暂停状态：暂停时冻结当前相位，恢复时从冻结相位无缝续播。
  public mutating func setRunning(_ running: Bool, at date: Date) {
    if running {
      if activeSince == nil {
        activeSince = date
      }
    } else if activeSince != nil {
      accumulatedPhase = phase(at: date)
      activeSince = nil
    }
  }
}

/// iOS 动态流光壁纸的纯数学运动与同色系谐波引擎：
/// - 驱动 3×3 网格控制点以有机非共轭频率大范围平滑漂移，确保四角锚定、内部不折叠；
/// - 基于用户当前所选色板推导同色系「暗流 / 柔光波峰」闭合谐波环，使默认极简石墨、浅色模式与自定义三色均可呈现清晰柔和的流动光感；
/// - 全部算法纯函数且无状态，便于在 `MoviePilotCoreTests` 中验证时间演化、色板归属与对比度安全边界。
public enum CinematicAmbientMotion: Sendable {
  /// 动态背景推荐帧率（24fps 兼顾丝滑流动与低 GPU 功耗）。
  public static let preferredFramesPerSecond: Double = 24.0

  /// 全局流光时间缩放系数（相对早期版本放慢至 0.35 倍，使控制点与色环周期处于约 40～52 秒的舒缓呼吸节奏）。
  public static let motionSpeedScale: Double = 0.35

  /// 3×3 网格各顶点在闭合谐波环上的空间初相位，静止态（`phase == 0`）即呈现自然对角光影层次。
  private static let vertexSpatialOffsets: [Double] = [
    0.04, 0.24, 0.46,
    0.20, 0.48, 0.72,
    0.42, 0.68, 0.90,
  ]

  /// 评估当前生命周期和系统状态是否应暂停动态壁纸动画。
  public static func shouldPause(
    animateBackground: Bool,
    reduceMotion: Bool,
    isForegroundActive: Bool,
    isDarkPureBlack: Bool,
    isLowPowerModeEnabled: Bool
  ) -> Bool {
    !animateBackground || reduceMotion || !isForegroundActive || isDarkPureBlack
      || isLowPowerModeEnabled
  }

  /// 计算 3×3 `MeshGradient` 在给定相位（秒）下的 9 个归一化控制点坐标：
  /// 四角固定于边界，四条边中点与中心点在 `[0.18, 0.82]` 内按有机周期缓慢游走。
  public static func meshPoints(at phase: TimeInterval) -> [AmbientNormalizedPoint] {
    let t = scaledPhase(phase)
    let topX = clampInterior(0.50 + 0.30 * sin(t * 0.43 + 0.20))
    let leftY = clampInterior(0.50 + 0.28 * cos(t * 0.37 + 0.90))
    let centerX = clampInterior(0.50 + 0.26 * sin(t * 0.41 + 1.70) + 0.05 * cos(t * 0.67))
    let centerY = clampInterior(0.50 + 0.26 * cos(t * 0.35 + 0.40) + 0.05 * sin(t * 0.59))
    let rightY = clampInterior(0.50 + 0.28 * sin(t * 0.39 + 2.50))
    let bottomX = clampInterior(0.50 + 0.30 * cos(t * 0.45 + 1.30))

    return [
      AmbientNormalizedPoint(x: 0.0, y: 0.0),
      AmbientNormalizedPoint(x: topX, y: 0.0),
      AmbientNormalizedPoint(x: 1.0, y: 0.0),
      AmbientNormalizedPoint(x: 0.0, y: leftY),
      AmbientNormalizedPoint(x: centerX, y: centerY),
      AmbientNormalizedPoint(x: 1.0, y: rightY),
      AmbientNormalizedPoint(x: 0.0, y: 1.0),
      AmbientNormalizedPoint(x: bottomX, y: 1.0),
      AmbientNormalizedPoint(x: 1.0, y: 1.0),
    ]
  }

  /// 基于当前主题色板构造 6 节点闭合谐波色环，在严格尊重原色系的前提下补足流光所需的明暗纵深。
  public static func harmonicRing(
    palette: [AmbientRGBColor],
    accent: AmbientRGBColor?,
    isLight: Bool
  ) -> [AmbientRGBColor] {
    let base = normalizedFourStops(from: palette, isLight: isLight)
    let c0 = base[0]
    let c1 = base[1]
    let c2 = base[2]
    let c3 = base[3]

    let maxChroma = base.map(\.chroma).max() ?? 0
    // 极简石墨或纯灰自定义色板本身极度中性，融入克制的主题强调色微光（8%～11%）以呈现优雅金属流光而不喧宾夺主。
    let neutralFactor = min(max((0.08 - maxChroma) / 0.08, 0), 1)

    if isLight {
      let darkest = base.min { $0.luminance < $1.luminance } ?? c3
      let secondaryBase = c1.maxChannelDistance(to: darkest) > 0.01 ? c1 : c2
      let brightest = base.max { $0.luminance < $1.luminance } ?? c0

      var deepWave = deepenPastelWave(darkest, darkenScale: 0.855, saturationBoost: 1.85)
      var secondWave = deepenPastelWave(secondaryBase, darkenScale: 0.885, saturationBoost: 1.65)
      if let accent, neutralFactor > 0.01 {
        let pastelAccent = accent.blended(
          with: AmbientRGBColor(red: 0.90, green: 0.92, blue: 0.97), ratio: 0.68)
        deepWave = deepWave.blended(with: pastelAccent, ratio: 0.26 * neutralFactor)
        secondWave = secondWave.blended(with: pastelAccent, ratio: 0.16 * neutralFactor)
      }
      let pearlCrest = brightest.blended(
        with: AmbientRGBColor(red: 0.99, green: 0.99, blue: 1.0), ratio: 0.48)
      return [deepWave, c0, secondWave, c1, pearlCrest, c2]
    }

    let darkest = base.min { $0.luminance < $1.luminance } ?? c3
    let brightest = base.max { $0.luminance < $1.luminance } ?? c1
    let secondarySource =
      c3.maxChannelDistance(to: brightest) >= c2.maxChannelDistance(to: brightest) ? c3 : c2

    let deepTrough = AmbientRGBColor(
      red: max(darkest.red * 0.62, 0.025),
      green: max(darkest.green * 0.62, 0.028),
      blue: max(darkest.blue * 0.62, 0.036)
    )

    var primaryCrest = liftDarkSilk(brightest, gain: 1.48, additiveLift: 0.045, maxLuminance: 0.37)
    var secondaryCrest = liftDarkSilk(
      secondarySource, gain: 1.34, additiveLift: 0.032, maxLuminance: 0.32)

    if let accent, neutralFactor > 0.01 {
      // 对石墨等极低饱和中性色板补足细腻冷银蓝与轻度主题微光，确保暗场下清晰可见丝绸流光。
      let metallicSilk = liftDarkSilk(
        brightest, gain: 1.92, additiveLift: 0.048, maxLuminance: 0.26)
      let tonedAccent = accent.blended(with: metallicSilk, ratio: 0.72)
      primaryCrest = metallicSilk.blended(with: tonedAccent, ratio: 0.34 * neutralFactor)
      secondaryCrest = liftDarkSilk(
        secondarySource, gain: 1.55, additiveLift: 0.030, maxLuminance: 0.21
      )
      .blended(with: tonedAccent, ratio: 0.18 * neutralFactor)
    }

    return [deepTrough, c0, secondaryCrest, primaryCrest, c1, c3]
  }

  /// 计算 3×3 `MeshGradient` 在当前相位下的 9 个流动顶点色：
  /// 柔光波峰与深邃暗谷沿屏幕斜向缓步穿梭，同时附带轻微波纹相位差避免机械平移感。
  public static func meshColors(
    palette: [AmbientRGBColor],
    accent: AmbientRGBColor?,
    isLight: Bool,
    phase: TimeInterval
  ) -> [AmbientRGBColor] {
    let ring = harmonicRing(palette: palette, accent: accent, isLight: isLight)
    let t = scaledPhase(phase)
    // 经 motionSpeedScale 舒缓缩放后约 52 秒完成一次完整谐波流转，柔和流动不喧宾夺主。
    let drift = t * 0.055

    return vertexSpatialOffsets.enumerated().map { index, baseOffset in
      let ripple = 0.055 * sin(t * 0.34 + Double(index) * 0.95)
      return sampleRing(ring, at: baseOffset + drift + ripple)
    }
  }

  /// 为 iOS 16/17 线性渐变降级路径生成随相位流动的 4 段色标。
  public static func linearColors(
    palette: [AmbientRGBColor],
    accent: AmbientRGBColor?,
    isLight: Bool,
    phase: TimeInterval
  ) -> [AmbientRGBColor] {
    let ring = harmonicRing(palette: palette, accent: accent, isLight: isLight)
    let t = scaledPhase(phase)
    let drift = t * 0.055
    let offsets: [Double] = [0.06, 0.36, 0.64, 0.92]
    return offsets.enumerated().map { index, baseOffset in
      let ripple = 0.045 * sin(t * 0.31 + Double(index) * 1.15)
      return sampleRing(ring, at: baseOffset + drift + ripple)
    }
  }

  /// 为 iOS 16/17 线性渐变降级路径计算大范围柔和摆动的起止锚点。
  public static func linearEndpoints(at phase: TimeInterval) -> (
    start: AmbientNormalizedPoint, end: AmbientNormalizedPoint
  ) {
    let t = scaledPhase(phase)
    let startX = 0.14 + 0.24 * sin(t * 0.37)
    let startY = 0.08 + 0.16 * cos(t * 0.29 + 0.4)
    let endX = 0.86 + 0.20 * cos(t * 0.33 + 1.1)
    let endY = 0.92 + 0.16 * sin(t * 0.39 + 0.8)
    return (
      AmbientNormalizedPoint(x: startX, y: startY),
      AmbientNormalizedPoint(x: endX, y: endY)
    )
  }

  /// 在闭合色环上使用三次平滑插值采样连续颜色。
  static func sampleRing(_ ring: [AmbientRGBColor], at position: Double) -> AmbientRGBColor {
    guard !ring.isEmpty else {
      return AmbientRGBColor(red: 0.14, green: 0.15, blue: 0.20)
    }
    if ring.count == 1 { return ring[0] }
    let wrapped = position - floor(position)
    let scaled = wrapped * Double(ring.count)
    let lowerIndex = Int(floor(scaled)) % ring.count
    let upperIndex = (lowerIndex + 1) % ring.count
    let fraction = scaled - floor(scaled)
    let smooth = fraction * fraction * (3.0 - 2.0 * fraction)
    return ring[lowerIndex].blended(with: ring[upperIndex], ratio: smooth)
  }

  private static func scaledPhase(_ phase: TimeInterval) -> Double {
    sanitizePhase(phase) * motionSpeedScale
  }

  private static func sanitizePhase(_ phase: TimeInterval) -> Double {
    guard phase.isFinite else { return 0 }
    // 对极大相位值按极长周期安全限幅，防止长期运行后三角函数精度退化。
    let wrapPeriod = 86_400.0 / motionSpeedScale
    return phase.truncatingRemainder(dividingBy: wrapPeriod)
  }

  private static func clampInterior(_ value: Double) -> Double {
    min(max(value, 0.18), 0.82)
  }

  private static func normalizedFourStops(
    from palette: [AmbientRGBColor],
    isLight: Bool
  ) -> [AmbientRGBColor] {
    let fallback =
      isLight
      ? AmbientRGBColor(red: 0.94, green: 0.94, blue: 0.97)
      : AmbientRGBColor(red: 0.10, green: 0.11, blue: 0.15)
    guard !palette.isEmpty else {
      return [fallback, fallback, fallback, fallback]
    }
    let c0 = palette[0]
    let c1 = palette.count > 1 ? palette[1] : c0
    var c2 = palette.count > 2 ? palette[2] : c1
    let c3 = palette.count > 3 ? palette[3] : c2
    // 自定义三色色板可能传入重复的中间色 [start, mid, mid, end]，自动补出中间过渡色避免层次塌陷。
    if c2.maxChannelDistance(to: c1) < 0.005, c3.maxChannelDistance(to: c1) > 0.01 {
      c2 = c1.blended(with: c3, ratio: 0.45)
    }
    return [c0, c1, c2, c3]
  }

  /// 深色模式同色系流光提亮：保持原色相比例并限制最大亮度，确保前景浅色文字始终具备充足对比度。
  private static func liftDarkSilk(
    _ color: AmbientRGBColor,
    gain: Double,
    additiveLift: Double,
    maxLuminance: Double
  ) -> AmbientRGBColor {
    var r = color.red * gain + additiveLift
    var g = color.green * gain + additiveLift
    var b = color.blue * gain + additiveLift

    // 轻微提升色度以避免提亮后发灰。
    let avg = (r + g + b) / 3.0
    let chromaBoost = 1.14
    r = avg + (r - avg) * chromaBoost
    g = avg + (g - avg) * chromaBoost
    b = avg + (b - avg) * chromaBoost

    var candidate = AmbientRGBColor(red: r, green: g, blue: b)
    if candidate.luminance > maxLuminance, candidate.luminance > 0.001 {
      let scale = maxLuminance / candidate.luminance
      candidate = AmbientRGBColor(
        red: candidate.red * scale,
        green: candidate.green * scale,
        blue: candidate.blue * scale
      )
    }
    return candidate
  }

  /// 浅色模式粉彩波谷增强：适度压低明度并放大色相饱和度，使柔和丝绸流光在浅底上清晰可辨且保持深字高对比。
  private static func deepenPastelWave(
    _ color: AmbientRGBColor,
    darkenScale: Double,
    saturationBoost: Double
  ) -> AmbientRGBColor {
    let baseR = color.red * darkenScale
    let baseG = color.green * darkenScale
    let baseB = color.blue * darkenScale
    let avg = (baseR + baseG + baseB) / 3.0
    return AmbientRGBColor(
      red: avg + (baseR - avg) * saturationBoost,
      green: avg + (baseG - avg) * saturationBoost,
      blue: avg + (baseB - avg) * saturationBoost
    )
  }
}
