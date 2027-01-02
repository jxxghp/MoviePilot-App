import CryptoKit
import ImageIO
import MoviePilotAPI
import MoviePilotCore
import SwiftUI
import UIKit

/// Apple TV 端背景色板预设，消费 `shared/design-tokens/palette.json` 生成的 `GeneratedDesignTokens`。
enum TVBackgroundPreset: String, CaseIterable, Identifiable {
  case graphite
  case cinematic
  case ocean
  case forest
  case amber

  var id: String { rawValue }

  var title: String {
    switch self {
    case .graphite: L10n.text("极简石墨")
    case .cinematic: L10n.text("星夜紫玫")
    case .ocean: L10n.text("深海极光")
    case .forest: L10n.text("静谧松林")
    case .amber: L10n.text("暖阳琥珀")
    }
  }

  var stops: [Color] {
    switch self {
    case .graphite: GeneratedDesignTokens.BackgroundStops.graphiteDark
    case .cinematic: GeneratedDesignTokens.BackgroundStops.cinematicDark
    case .ocean: GeneratedDesignTokens.BackgroundStops.oceanDark
    case .forest: GeneratedDesignTokens.BackgroundStops.forestDark
    case .amber: GeneratedDesignTokens.BackgroundStops.amberDark
    }
  }

  /// 更深邃的影院底色，用于与全幅背景图自然羽化衔接。
  var deepCanvas: Color {
    switch self {
    case .graphite: Color(hex: 0x090B10)
    case .cinematic: Color(hex: 0x100E19)
    case .ocean: Color(hex: 0x08121E)
    case .forest: Color(hex: 0x091311)
    case .amber: Color(hex: 0x140E0C)
    }
  }

  var swatch: Color { stops.count > 1 ? stops[1] : Color(hex: 0x181B24) }
}

/// Apple TV 端强调色预设，与三端 SSOT 保持同源。
enum TVAccentPreset: String, CaseIterable, Identifiable {
  case violet
  case azure
  case emerald
  case rose
  case amber

  var id: String { rawValue }

  var title: String {
    switch self {
    case .violet: L10n.text("星耀紫")
    case .azure: L10n.text("极光蓝")
    case .emerald: L10n.text("翡翠绿")
    case .rose: L10n.text("珊瑚粉")
    case .amber: L10n.text("琥珀金")
    }
  }

  var color: Color {
    switch self {
    case .violet: GeneratedDesignTokens.Accents.violet
    case .azure: GeneratedDesignTokens.Accents.azure
    case .emerald: GeneratedDesignTokens.Accents.emerald
    case .rose: GeneratedDesignTokens.Accents.rose
    case .amber: GeneratedDesignTokens.Accents.amber
    }
  }
}

/// Apple TV 端外观与播放偏好持久化存储（复用既有 `nativeV2.playback.*` 键名）。
@MainActor
final class TVPreferencesStore: ObservableObject {
  static let shared = TVPreferencesStore()

  @Published var backgroundPreset: TVBackgroundPreset {
    didSet { UserDefaults.standard.set(backgroundPreset.rawValue, forKey: "tv.appearance.bg") }
  }
  @Published var accentPreset: TVAccentPreset {
    didSet { UserDefaults.standard.set(accentPreset.rawValue, forKey: "tv.appearance.accent") }
  }
  @Published var preferServerDirect: Bool {
    didSet {
      UserDefaults.standard.set(preferServerDirect, forKey: "nativeV2.playback.preferServerDirect")
    }
  }
  @Published var preferStrmDirect: Bool {
    didSet {
      UserDefaults.standard.set(preferStrmDirect, forKey: "nativeV2.playback.preferStrmDirect")
    }
  }
  @Published var autoPlayNextEpisode: Bool {
    didSet { UserDefaults.standard.set(autoPlayNextEpisode, forKey: "tv.playback.autoPlayNext") }
  }
  @Published var preferChineseSubtitle: Bool {
    didSet {
      UserDefaults.standard.set(
        preferChineseSubtitle, forKey: "nativeV2.playback.preferChineseSub")
    }
  }
  @Published var danmakuEnabled: Bool {
    didSet { UserDefaults.standard.set(danmakuEnabled, forKey: "nativeV2.danmaku.enabled") }
  }
  /// 5 档网络预读缓冲配置（自动 / 1 分钟 / 5 分钟 / 10 分钟 / 最大化）。
  @Published var readAheadProfile: PlaybackReadAheadProfile {
    didSet {
      UserDefaults.standard.set(readAheadProfile.rawValue, forKey: "nativeV2.playback.bufferProfile")
      let large = readAheadProfile != .automatic
      if useLargeBuffer != large { useLargeBuffer = large }
    }
  }
  @Published var useLargeBuffer: Bool {
    didSet {
      let target: PlaybackReadAheadProfile = useLargeBuffer ? .fiveMinutes : .automatic
      if readAheadProfile != target && ((useLargeBuffer && readAheadProfile == .automatic) || !useLargeBuffer) {
        readAheadProfile = target
      }
    }
  }
  @Published var allowSelfSignedTLS: Bool {
    didSet { UserDefaults.standard.set(allowSelfSignedTLS, forKey: "tv.network.allowSelfSigned") }
  }
  /// 强制使用软件解码兜底，用于硬解异常的 10-bit H.264 / VC-1 等片源。
  @Published var forceSoftwareDecoding: Bool {
    didSet {
      UserDefaults.standard.set(
        forceSoftwareDecoding ? "sw_force" : "auto",
        forKey: "nativeV2.playback.decodeMode"
      )
    }
  }
  /// SDR 常规画质超分（将 1080p 及以下 SDR 内容高质量缩放至 4K 显示，需 tvOS 26+）。
  @Published var upscalingEnabled: Bool {
    didSet {
      UserDefaults.standard.set(upscalingEnabled, forKey: "nativeV2.playback.upscalingEnabled")
    }
  }
  /// 动漫线稿超分默认模式。
  @Published var upscaleLineArtMode: PlaybackUpscaleLineArtMode {
    didSet {
      UserDefaults.standard.set(
        upscaleLineArtMode.rawValue, forKey: "nativeV2.playback.upscaleLineArtMode")
    }
  }
  /// 动漫线稿超分网络规模。
  @Published var upscaleLineArtSize: PlaybackUpscaleModelSize {
    didSet {
      UserDefaults.standard.set(
        upscaleLineArtSize.rawValue, forKey: "nativeV2.playback.upscaleLineArtSize")
    }
  }
  /// 起播音轨含 Dolby Atmos 时优先保留全景声直通并让出超分路径。
  @Published var upscaleYieldsToAtmos: Bool {
    didSet {
      UserDefaults.standard.set(
        upscaleYieldsToAtmos, forKey: "nativeV2.playback.upscaleYieldsToAtmos")
    }
  }
  /// 将 HDR10+ 动态元数据实时转换为杜比视界 Profile 8.1 输出到支持 DV 的电视。
  @Published var convertsHDR10PlusToDolbyVision: Bool {
    didSet {
      UserDefaults.standard.set(
        convertsHDR10PlusToDolbyVision, forKey: "nativeV2.playback.hdr10PlusToDV")
    }
  }
  /// 杜比视界 Profile 7 FEL 增强层亮度曲线逐场景折叠至 8.1 RPU。
  @Published var foldsDolbyVisionFEL: Bool {
    didSet {
      UserDefaults.standard.set(
        foldsDolbyVisionFEL, forKey: "nativeV2.playback.foldsDolbyVisionFEL")
    }
  }
  /// 桥接环绕声（TrueHD / DTS-HD MA / DTS）采用无损 FLAC 7.1 输出（需 eARC/功放）。
  @Published var losslessSurroundAudio: Bool {
    didSet {
      UserDefaults.standard.set(
        losslessSurroundAudio, forKey: "nativeV2.playback.losslessSurroundAudio")
    }
  }
  /// 快速起播与续播首包界限优化。
  @Published var fastStart: Bool {
    didSet { UserDefaults.standard.set(fastStart, forKey: "nativeV2.playback.fastStart") }
  }
  /// 启用原生 SDR 画面卡顿自动修复。
  @Published var nativeVideoFrameRecovery: Bool {
    didSet {
      UserDefaults.standard.set(
        nativeVideoFrameRecovery, forKey: "nativeV2.playback.nativeVideoFrameRecovery")
    }
  }
  /// 字幕渲染风格（内封富样式与字体 vs Apple 系统字幕样式）。
  @Published var subtitleRenderMode: PlaybackSubtitleRenderMode {
    didSet {
      UserDefaults.standard.set(
        subtitleRenderMode.rawValue, forKey: "nativeV2.playback.subtitleRenderMode")
      UserDefaults.standard.set(
        subtitleRenderMode == .system, forKey: "nativeV2.playback.ignoreAssStyle")
    }
  }
  /// 全局默认片头/片尾跳过策略。
  @Published var defaultIntroSkipPolicy: PlaybackIntroSkipPolicy {
    didSet {
      UserDefaults.standard.set(
        defaultIntroSkipPolicy.rawValue, forKey: "nativeV2.playback.introSkipPolicy")
    }
  }
  /// 高对比度双层焦点强调环开关（浅色海报上提升焦点识别度）。
  @Published var focusEmphasisEnabled: Bool {
    didSet { UserDefaults.standard.set(focusEmphasisEnabled, forKey: "tv.appearance.focusEmphasis") }
  }
  /// Apple TV 桌面 Top Shelf 展示模式。
  @Published var topShelfContentMode: TVTopShelfContentMode {
    didSet { TVTopShelfStore.contentMode = topShelfContentMode }
  }

  private init() {
    let ud = UserDefaults.standard
    backgroundPreset =
      TVBackgroundPreset(rawValue: ud.string(forKey: "tv.appearance.bg") ?? "") ?? .graphite
    accentPreset =
      TVAccentPreset(rawValue: ud.string(forKey: "tv.appearance.accent") ?? "") ?? .violet
    preferServerDirect =
      ud.object(forKey: "nativeV2.playback.preferServerDirect") as? Bool ?? true
    preferStrmDirect = ud.object(forKey: "nativeV2.playback.preferStrmDirect") as? Bool ?? true
    autoPlayNextEpisode = ud.object(forKey: "tv.playback.autoPlayNext") as? Bool ?? true
    preferChineseSubtitle =
      ud.object(forKey: "nativeV2.playback.preferChineseSub") as? Bool ?? true
    danmakuEnabled = ud.object(forKey: "nativeV2.danmaku.enabled") as? Bool ?? true
    let initialReadAhead = PlaybackReadAheadProfile.fromStored(
      ud.string(forKey: "nativeV2.playback.bufferProfile"))
    readAheadProfile = initialReadAhead
    useLargeBuffer = initialReadAhead != .automatic
    allowSelfSignedTLS = ud.object(forKey: "tv.network.allowSelfSigned") as? Bool ?? true
    forceSoftwareDecoding = ud.string(forKey: "nativeV2.playback.decodeMode") == "sw_force"
    upscalingEnabled = ud.bool(forKey: "nativeV2.playback.upscalingEnabled")
    upscaleLineArtMode =
      PlaybackUpscaleLineArtMode(
        rawValue: ud.string(forKey: "nativeV2.playback.upscaleLineArtMode") ?? "") ?? .off
    upscaleLineArtSize =
      PlaybackUpscaleModelSize(
        rawValue: ud.string(forKey: "nativeV2.playback.upscaleLineArtSize") ?? "") ?? .small
    upscaleYieldsToAtmos =
      ud.object(forKey: "nativeV2.playback.upscaleYieldsToAtmos") as? Bool ?? true
    convertsHDR10PlusToDolbyVision = ud.bool(forKey: "nativeV2.playback.hdr10PlusToDV")
    foldsDolbyVisionFEL =
      ud.object(forKey: "nativeV2.playback.foldsDolbyVisionFEL") as? Bool ?? true
    losslessSurroundAudio = ud.bool(forKey: "nativeV2.playback.losslessSurroundAudio")
    fastStart = ud.object(forKey: "nativeV2.playback.fastStart") as? Bool ?? true
    nativeVideoFrameRecovery =
      ud.object(forKey: "nativeV2.playback.nativeVideoFrameRecovery") as? Bool ?? true
    subtitleRenderMode = PlaybackEnginePreferences.subtitleRenderMode
    defaultIntroSkipPolicy = PlaybackEnginePreferences.defaultIntroSkipPolicy
    focusEmphasisEnabled = ud.object(forKey: "tv.appearance.focusEmphasis") as? Bool ?? true
    topShelfContentMode = TVTopShelfStore.contentMode
  }

  var accentColor: Color { accentPreset.color }
  var primaryCanvasColor: Color { backgroundPreset.deepCanvas }
}

extension Color {
  init(hex: UInt32, alpha: Double = 1.0) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255.0,
      green: Double((hex >> 8) & 0xFF) / 255.0,
      blue: Double(hex & 0xFF) / 255.0,
      opacity: alpha
    )
  }
}

/// 遵守 `aesthetic-optimization-spec.md` §2.1 的高对比度柔底微标配色。
enum TVBadgeTone {
  case success
  case info
  case warning
  case danger
  case neutral
  case poster

  var background: Color {
    switch self {
    case .success: Color(hex: 0x75E6A3, alpha: 0.16)
    case .info: Color(hex: 0x75C7FF, alpha: 0.16)
    case .warning: Color(hex: 0xFFCC6B, alpha: 0.16)
    case .danger: Color(hex: 0xFF8A94, alpha: 0.18)
    case .neutral: Color.white.opacity(0.11)
    case .poster: Color.black.opacity(0.56)
    }
  }

  var foreground: Color {
    switch self {
    case .success: Color(hex: 0x8CF0B4)
    case .info: Color(hex: 0x8FD3FF)
    case .warning: Color(hex: 0xFFD98A)
    case .danger: Color(hex: 0xFFA3AB)
    case .neutral: Color(hex: 0xECEFF5)
    case .poster: Color.white
    }
  }
}

/// 轻量化无重边框的 Apple TV 玻璃态微标。
struct TVBadge: View {
  let text: String
  var systemImage: String?
  var tone: TVBadgeTone = .neutral

  var body: some View {
    HStack(spacing: 6) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(.system(size: 16, weight: .semibold))
      }
      Text(text)
        .font(.system(size: 16, weight: .semibold))
        .lineLimit(1)
    }
    .foregroundStyle(tone.foreground)
    .padding(.horizontal, 14)
    .padding(.vertical, 6)
    .background {
      Capsule()
        .fill(tone.background)
        .background(.ultraThinMaterial, in: Capsule())
    }
  }
}

/// 影院级暗夜流光基础底幕（当页面没有全幅动态剧照背景时托底）。
struct TVAmbientBackground: View {
  @EnvironmentObject private var prefs: TVPreferencesStore

  var body: some View {
    let stops = prefs.backgroundPreset.stops
    ZStack {
      prefs.primaryCanvasColor
      LinearGradient(
        stops: [
          .init(color: stops[0].opacity(0.65), location: 0.0),
          .init(color: stops[1].opacity(0.42), location: 0.38),
          .init(color: prefs.primaryCanvasColor, location: 1.0),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      RadialGradient(
        colors: [prefs.accentColor.opacity(0.14), .clear],
        center: UnitPoint(x: 0.82, y: 0.12),
        startRadius: 30,
        endRadius: 820
      )
    }
    .ignoresSafeArea()
  }
}

/// 真正的 Apple TV 全屏沉浸式动态背景层：
/// 100% 铺满 1920×1080 屏幕，通过多段羽化渐隐 + 顶部和左侧保护暗角自然融进暗色底幕，彻底消除硬裁切边界线。
struct TVCinematicBackdrop: View {
  let imageURL: String?
  var blurRadius: CGFloat = 0
  var dimAmount: Double = 0.22
  var bottomFeatherStart: Double = 0.36

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  var body: some View {
    let canvas = prefs.primaryCanvasColor
    GeometryReader { geo in
      ZStack {
        TVAmbientBackground()

        if let imageURL, !imageURL.isEmpty {
          TVRemoteImage(
            url: TVMediaAPI.imageURL(raw: imageURL, maxWidth: 1600),
            authToken: session.activeToken,
            instanceOrigin: session.activeOrigin,
            fallbackIcon: "",
            maxPixelSize: 1920
          )
          .frame(width: geo.size.width, height: geo.size.height)
          .clipped()
          .blur(radius: blurRadius)
          .saturation(blurRadius > 0 ? 1.35 : 1.06)
          .opacity(1.0 - dimAmount)
          .transition(reduceMotion ? .identity : .opacity)
          .id(imageURL)
        }

        // 顶部柔和暗角（保证悬浮玻璃顶栏清晰悬浮，绝无突兀黑条）
        LinearGradient(
          stops: [
            .init(color: Color.black.opacity(0.54), location: 0.0),
            .init(color: Color.black.opacity(0.18), location: 0.14),
            .init(color: .clear, location: 0.30),
          ],
          startPoint: .top,
          endPoint: .bottom
        )

        // 左侧柔和阅读保护层（让标题/简介在任意亮暗海报上自然清晰）
        LinearGradient(
          stops: [
            .init(color: canvas.opacity(0.92), location: 0.0),
            .init(color: canvas.opacity(0.66), location: 0.28),
            .init(color: canvas.opacity(0.24), location: 0.52),
            .init(color: .clear, location: 0.76),
          ],
          startPoint: .leading,
          endPoint: .trailing
        )

        // 左下径向影院护眼暗角，确保浅色剧照左下文字区依然具备充足对比度
        RadialGradient(
          colors: [canvas.opacity(0.72), canvas.opacity(0.32), .clear],
          center: UnitPoint(x: 0.16, y: 0.84),
          startRadius: 60,
          endRadius: 920
        )

        // 底部 8 段平滑羽化融合至画布底色，彻底杜绝水平分割线
        LinearGradient(
          stops: [
            .init(color: .clear, location: bottomFeatherStart),
            .init(color: canvas.opacity(0.12), location: min(0.95, bottomFeatherStart + 0.08)),
            .init(color: canvas.opacity(0.30), location: min(0.96, bottomFeatherStart + 0.16)),
            .init(color: canvas.opacity(0.54), location: min(0.97, bottomFeatherStart + 0.25)),
            .init(color: canvas.opacity(0.76), location: min(0.98, bottomFeatherStart + 0.34)),
            .init(color: canvas.opacity(0.92), location: min(0.99, bottomFeatherStart + 0.44)),
            .init(color: canvas.opacity(0.98), location: min(0.996, bottomFeatherStart + 0.52)),
            .init(color: canvas, location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: imageURL)
    }
    .ignoresSafeArea()
  }
}

/// Apple TV 光学 Liquid Glass 表面修饰器：
/// 采用 `.ultraThinMaterial` + 极细定向高光反射边（0.75pt，左上亮、右下柔），拒绝生硬实线边框。
struct TVLiquidGlassModifier: ViewModifier {
  var cornerRadius: CGFloat = 28
  var tintOpacity: Double = 0.06
  var rimOpacity: Double = 0.24
  var shadowOpacity: Double = 0.34

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    content
      .background {
        ZStack {
          shape.fill(.ultraThinMaterial)
          shape.fill(
            LinearGradient(
              colors: [Color.white.opacity(tintOpacity + 0.05), Color.white.opacity(tintOpacity * 0.4)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
        }
        .overlay {
          shape.strokeBorder(
            LinearGradient(
              colors: [
                Color.white.opacity(rimOpacity),
                Color.white.opacity(rimOpacity * 0.18),
                Color.white.opacity(rimOpacity * 0.42),
              ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            ),
            lineWidth: 0.75
          )
        }
        .shadow(color: Color.black.opacity(shadowOpacity), radius: 26, y: 12)
      }
  }
}

extension View {
  /// 光学玻璃面板（用于顶栏、Action Sheet、Info Shelf、连接二维码面板等真正需要玻璃层次的浮层）。
  func tvLiquidGlass(
    cornerRadius: CGFloat = 28,
    tintOpacity: Double = 0.06,
    rimOpacity: Double = 0.24,
    shadowOpacity: Double = 0.34
  ) -> some View {
    modifier(
      TVLiquidGlassModifier(
        cornerRadius: cornerRadius,
        tintOpacity: tintOpacity,
        rimOpacity: rimOpacity,
        shadowOpacity: shadowOpacity
      )
    )
  }

  /// 兼容旧调用点，统一映射到更通透的 Liquid Glass。
  func tvGlassCard(cornerRadius: CGFloat = 24, opacity: Double = 0.06) -> some View {
    modifier(
      TVLiquidGlassModifier(
        cornerRadius: cornerRadius,
        tintOpacity: opacity,
        rimOpacity: 0.18,
        shadowOpacity: 0.28
      )
    )
  }
}

/// 无边框 Apple TV 艺术品焦点样式：
/// - 固定物理像素外扩（默认每边约 14pt）：无论 2:3 竖卡还是 16:9 宽卡，放大外延完全一致，绝不互相挤压；
/// - 光学扫光与双层高对比度焦点强调环常驻视图树（仅做透明度过渡），高速滚动零插入/移除抖动；
/// - 焦点离开时自动复位按压态，防止长按弹出上下文菜单关闭后卡片卡在缩小状态。
struct TVArtworkFocusStyle: ButtonStyle {
  var cornerRadius: CGFloat = 16
  var focusScale: CGFloat = 1.08
  var cardSize: CGSize? = nil
  var expandPoints: CGFloat = 14

  func makeBody(configuration: Configuration) -> some View {
    TVArtworkFocusWrapper(
      configuration: configuration,
      cornerRadius: cornerRadius,
      focusScale: focusScale,
      cardSize: cardSize,
      expandPoints: expandPoints
    )
  }

  private struct TVArtworkFocusWrapper: View {
    let configuration: Configuration
    let cornerRadius: CGFloat
    let focusScale: CGFloat
    let cardSize: CGSize?
    let expandPoints: CGFloat
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ObservedObject private var prefs = TVPreferencesStore.shared

    private var computedScale: CGFloat {
      guard !reduceMotion else { return 1.0 }
      if let cardSize {
        return TVFocusGeometry.fixedExpansionScale(for: cardSize, expandPoints: expandPoints)
      }
      return focusScale
    }

    private var usesEmphasisRing: Bool {
      prefs.focusEmphasisEnabled || colorSchemeContrast == .increased || reduceMotion
    }

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      let activeScale = computedScale
      // 仅在仍持焦点时响应按压缩小，焦点移出后立即复位，避免长按菜单退回卡顿。
      let effectivePressed = configuration.isPressed && isFocused
      let scale: CGFloat =
        effectivePressed ? (reduceMotion ? 0.99 : activeScale * 0.965) : (isFocused ? activeScale : 1.0)

      configuration.label
        .clipShape(shape)
        .overlay {
          ZStack {
            // 顶部微光扫光 + 极细光学折射高光边（常驻视图树，仅驱动 opacity）
            shape.fill(
              LinearGradient(
                colors: [Color.white.opacity(0.20), Color.white.opacity(0.03), .clear],
                startPoint: .topLeading,
                endPoint: UnitPoint(x: 0.72, y: 0.58)
              )
            )
            .opacity(isFocused ? 1 : 0)

            shape.strokeBorder(
              LinearGradient(
                colors: [
                  Color.white.opacity(0.76),
                  Color.white.opacity(0.20),
                  Color.white.opacity(0.34),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: 1.5
            )
            .opacity(isFocused && !usesEmphasisRing ? 1 : 0)

            TVFocusEmphasisRing(
              cornerRadius: cornerRadius,
              isVisible: isFocused && usesEmphasisRing
            )
          }
          .allowsHitTesting(false)
        }
        .scaleEffect(scale)
        .shadow(
          color: Color.black.opacity(isFocused ? 0.68 : 0.34),
          radius: isFocused ? 34 : 14,
          y: isFocused ? 22 : 8
        )
        .animation(
          reduceMotion ? .easeInOut(duration: 0.12) : .easeOut(duration: 0.22),
          value: isFocused
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: effectivePressed)
    }
  }
}

/// 无边框玻璃行/轻卡片焦点样式（用于设置项、日历项、局域网实例行、弹窗菜单行）：
/// 未聚焦仅柔和微透底面（无外框），聚焦时浮起并泛起通透玻璃高光。
struct TVGlassRowButtonStyle: ButtonStyle {
  var cornerRadius: CGFloat = 20
  var isSelected: Bool = false
  var focusScale: CGFloat = 1.03

  func makeBody(configuration: Configuration) -> some View {
    TVGlassRowWrapper(
      configuration: configuration,
      cornerRadius: cornerRadius,
      isSelected: isSelected,
      focusScale: focusScale
    )
  }

  private struct TVGlassRowWrapper: View {
    let configuration: Configuration
    let cornerRadius: CGFloat
    let isSelected: Bool
    let focusScale: CGFloat
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      configuration.label
        .foregroundStyle(isFocused ? Color(hex: 0x0A0C12) : .white)
        .background {
          if isFocused {
            shape
              .fill(Color.white.opacity(0.95))
              .shadow(color: Color.black.opacity(0.48), radius: 24, y: 12)
          } else {
            ZStack {
              shape.fill(.ultraThinMaterial)
              shape.fill(Color.white.opacity(isSelected ? 0.14 : 0.045))
            }
            .overlay {
              shape.strokeBorder(
                LinearGradient(
                  colors: [
                    Color.white.opacity(isSelected ? 0.26 : 0.12),
                    Color.white.opacity(0.02),
                  ],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                ),
                lineWidth: 0.75
              )
            }
          }
        }
        .scaleEffect(configuration.isPressed ? (reduceMotion ? 1.0 : 0.98) : (isFocused && !reduceMotion ? focusScale : 1.0))
        .animation(reduceMotion ? .easeInOut(duration: 0.10) : .spring(response: 0.22, dampingFraction: 0.82), value: isFocused)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
  }
}

/// 顶栏与二级分段导航专用的“无嵌套边框”液态玻璃标签样式：
/// 未聚焦且未选中时完全透明无底框；选中时柔和玻璃托底；聚焦时转为晶莹纯白胶囊。
struct TVTabItemButtonStyle: ButtonStyle {
  var isSelected: Bool
  var horizontalPadding: CGFloat = 22
  var verticalPadding: CGFloat = 10

  func makeBody(configuration: Configuration) -> some View {
    TVTabItemWrapper(
      configuration: configuration,
      isSelected: isSelected,
      horizontalPadding: horizontalPadding,
      verticalPadding: verticalPadding
    )
  }

  private struct TVTabItemWrapper: View {
    let configuration: Configuration
    let isSelected: Bool
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      configuration.label
        .font(.system(size: 20, weight: (isSelected || isFocused) ? .semibold : .medium))
        .foregroundStyle(
          isFocused
            ? Color(hex: 0x0A0C12)
            : (isSelected ? Color.white : Color.white.opacity(0.68))
        )
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background {
          if isFocused {
            Capsule()
              .fill(Color.white.opacity(0.96))
              .shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)
          } else if isSelected {
            Capsule()
              .fill(Color.white.opacity(0.16))
              .overlay {
                Capsule()
                  .strokeBorder(
                    LinearGradient(
                      colors: [Color.white.opacity(0.28), Color.white.opacity(0.04)],
                      startPoint: .top,
                      endPoint: .bottom
                    ),
                    lineWidth: 0.75
                  )
              }
          }
        }
        .scaleEffect(configuration.isPressed ? (reduceMotion ? 1.0 : 0.96) : (isFocused && !reduceMotion ? 1.05 : 1.0))
        .animation(reduceMotion ? .easeInOut(duration: 0.10) : .spring(response: 0.22, dampingFraction: 0.82), value: isFocused)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isSelected)
    }
  }
}

/// 兼容并升级版胶囊操作按钮（用于详情页、播放器、弹窗主/次动作）：
/// 去除了厚重描边，强化光学玻璃质感与纯白焦点抬升。
struct TVPillButtonStyle: ButtonStyle {
  enum Variant {
    case primary
    case glass
    case destructive
    case selected
  }

  var variant: Variant = .glass
  var horizontalPadding: CGFloat = 28
  var verticalPadding: CGFloat = 14
  var progressFraction: Double = 0

  func makeBody(configuration: Configuration) -> some View {
    TVPillWrapper(
      configuration: configuration,
      variant: variant,
      horizontalPadding: horizontalPadding,
      verticalPadding: verticalPadding,
      progressFraction: progressFraction
    )
  }

  private struct TVPillWrapper: View {
    let configuration: Configuration
    let variant: Variant
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let progressFraction: Double
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var prefs = TVPreferencesStore.shared

    /// 解耦 Primary 与 Focused：未聚焦主按钮呈现品牌高亮玻璃态，纯白高亮与外发光独占给聚焦态。
    private var foregroundColor: Color {
      if isFocused {
        return variant == .destructive ? .white : Color(hex: 0x0A0C12)
      }
      switch variant {
      case .primary: return .white
      case .destructive: return Color(hex: 0xFFB0B7)
      case .selected, .glass: return .white
      }
    }

    var body: some View {
      configuration.label
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background {
          let clampedProgress = min(max(progressFraction, 0), 1)
          if isFocused {
            ZStack {
              Capsule()
                .fill(variant == .destructive ? Color(hex: 0xFF5A68) : Color.white)
              if clampedProgress > 0 && variant == .primary {
                GeometryReader { geo in
                  Rectangle()
                    .fill(Color.black.opacity(0.11))
                    .frame(width: geo.size.width * clampedProgress)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .clipShape(Capsule())
                .allowsHitTesting(false)
              }
            }
            .shadow(
              color: (variant == .destructive ? Color(hex: 0xFF5A68) : Color.white).opacity(0.38),
              radius: 16,
              y: 0
            )
            .shadow(color: Color.black.opacity(0.50), radius: 24, y: 12)
          } else {
            switch variant {
            case .primary:
              ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(
                  LinearGradient(
                    colors: [prefs.accentColor.opacity(0.92), prefs.accentColor.opacity(0.68)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                  )
                )
                if clampedProgress > 0 {
                  GeometryReader { geo in
                    Rectangle()
                      .fill(Color.white.opacity(0.22))
                      .frame(width: geo.size.width * clampedProgress)
                      .frame(maxWidth: .infinity, alignment: .leading)
                  }
                  .clipShape(Capsule())
                  .allowsHitTesting(false)
                }
              }
              .overlay {
                Capsule()
                  .strokeBorder(
                    LinearGradient(
                      colors: [Color.white.opacity(0.45), Color.white.opacity(0.12)],
                      startPoint: .topLeading,
                      endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                  )
              }
              .shadow(color: prefs.accentColor.opacity(0.28), radius: 14, y: 6)
            case .destructive:
              Capsule()
                .fill(Color(hex: 0xFF707E, alpha: 0.18))
                .background(.ultraThinMaterial, in: Capsule())
            case .selected:
              Capsule()
                .fill(Color.white.opacity(0.22))
                .background(.ultraThinMaterial, in: Capsule())
            case .glass:
              ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.white.opacity(0.10))
              }
              .overlay {
                Capsule()
                  .strokeBorder(
                    LinearGradient(
                      colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                      startPoint: .topLeading,
                      endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                  )
              }
            }
          }
        }
        .scaleEffect(configuration.isPressed ? (reduceMotion ? 1.0 : 0.96) : (isFocused && !reduceMotion ? 1.07 : 1.0))
        .animation(reduceMotion ? .easeInOut(duration: 0.10) : .spring(response: 0.22, dampingFraction: 0.80), value: isFocused)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
  }
}

/// 详情页次级图标圆钮样式（从头播放 / 已看 / 收藏）：未聚焦呈克制通透圆玻璃，聚焦抬升为纯白光学圆钮。
struct TVIconCircleButtonStyle: ButtonStyle {
  var activeTint: Color? = nil
  var focusedActiveTint: Color? = nil
  var diameter: CGFloat = 58

  func makeBody(configuration: Configuration) -> some View {
    Wrapper(
      configuration: configuration,
      activeTint: activeTint,
      focusedActiveTint: focusedActiveTint,
      diameter: diameter
    )
  }

  private struct Wrapper: View {
    let configuration: Configuration
    let activeTint: Color?
    let focusedActiveTint: Color?
    let diameter: CGFloat
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var iconForeground: Color {
      if isFocused {
        return focusedActiveTint ?? Color(hex: 0x0A0C12)
      }
      return activeTint ?? Color.white.opacity(0.90)
    }

    var body: some View {
      configuration.label
        .font(.system(size: 22, weight: .semibold))
        .foregroundStyle(iconForeground)
        .frame(width: diameter, height: diameter)
        .background {
          if isFocused {
            Circle()
              .fill(Color.white)
              .shadow(color: Color.white.opacity(0.36), radius: 16, y: 0)
              .shadow(color: Color.black.opacity(0.50), radius: 22, y: 10)
          } else {
            ZStack {
              Circle().fill(.ultraThinMaterial)
              Circle().fill(
                activeTint != nil ? (activeTint!.opacity(0.18)) : Color.white.opacity(0.10)
              )
            }
            .overlay {
              Circle()
                .strokeBorder(
                  activeTint != nil ? activeTint!.opacity(0.42) : Color.white.opacity(0.24),
                  lineWidth: 0.75
                )
            }
          }
        }
        .contentShape(Circle())
        .scaleEffect(
          configuration.isPressed
            ? (reduceMotion ? 1.0 : 0.94)
            : (isFocused && !reduceMotion ? 1.10 : 1.0)
        )
        .animation(
          reduceMotion ? .easeInOut(duration: 0.10) : .spring(response: 0.22, dampingFraction: 0.80),
          value: isFocused
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
  }
}

/// 二级图片缓存（L1 内存 + L2 有界磁盘 `Caches/MoviePilotTVImageCache` + 并发去重 + 按主机直连熔断），
/// 所有图片解码与降采样均在后台执行，避免阻塞 `@MainActor` 遥控器焦点响应。
@MainActor
final class TVImageCache {
  static let shared = TVImageCache()
  private let cache = NSCache<NSURL, UIImage>()
  private var inFlight: [URL: Task<UIImage?, Never>] = [:]
  private var writesSincePrune = 0
  let directHostBreaker = ExternalImageHostCircuitBreaker(
    failureThreshold: 2, cooldownSeconds: 300)
  nonisolated static let maxDiskBytes: Int64 = 150 * 1024 * 1024
  nonisolated static let targetDiskBytes: Int64 = 110 * 1024 * 1024

  private init() {
    cache.countLimit = 320
    cache.totalCostLimit = 220 * 1024 * 1024
  }

  /// 同步查询 L1 内存缓存。
  func image(for url: URL) -> UIImage? {
    cache.object(forKey: url as NSURL)
  }

  /// 写入 L1 内存缓存（兼容既有调用点）。
  func set(_ image: UIImage, for url: URL) {
    let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    cache.setObject(image, forKey: url as NSURL, cost: max(1, cost))
  }

  /// 写入 L1 内存缓存，并将原始压缩字节异步落盘至有界磁盘缓存目录。
  func store(_ image: UIImage, rawData: Data?, for url: URL) {
    set(image, for: url)
    guard let rawData, !rawData.isEmpty else { return }
    writesSincePrune += 1
    let shouldPrune = writesSincePrune >= 24
    if shouldPrune { writesSincePrune = 0 }
    Task.detached(priority: .utility) {
      if let fileURL = Self.diskFileURL(for: url) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? rawData.write(to: fileURL, options: .atomic)
      }
      if shouldPrune {
        Self.pruneDiskCacheIfNeeded()
      }
    }
  }

  /// 从 L2 磁盘缓存异步读取并按目标像素上限在后台降采样解码，命中后回填 L1 内存缓存。
  func loadDiskImage(for url: URL, maxPixelSize: Int) async -> UIImage? {
    let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
      guard let fileURL = Self.diskFileURL(for: url),
        let data = try? Data(contentsOf: fileURL), !data.isEmpty
      else { return nil }
      return Self.decodeDownsampled(data, maxPixelSize: maxPixelSize)
    }.value
    if let decoded {
      set(decoded, for: url)
    }
    return decoded
  }

  /// 合并同一 URL 的并发图片加载请求，防止焦点卡片与全屏 Hero 背景重复下载同一海报。
  func coalesce(
    url: URL,
    loader: @escaping @MainActor () async -> UIImage?
  ) async -> UIImage? {
    if let cached = image(for: url) {
      return cached
    }
    if let existing = inFlight[url] {
      return await existing.value
    }
    let task = Task<UIImage?, Never> { @MainActor in
      defer { self.inFlight.removeValue(forKey: url) }
      return await loader()
    }
    inFlight[url] = task
    return await task.value
  }

  /// 在后台线程通过 ImageIO 按最大边长安全降采样解码，避免 4K 原图在主线程瞬时暴涨内存。
  nonisolated static func decodeDownsampled(_ data: Data, maxPixelSize: Int) -> UIImage? {
    let limit = max(maxPixelSize, 120)
    if let source = CGImageSourceCreateWithData(data as CFData, nil) {
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: limit,
      ]
      if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
        return UIImage(cgImage: cgImage)
      }
    }
    return UIImage(data: data)
  }

  /// 重置外部图源主机的直连熔断状态。
  func resetCircuitBreaker() {
    directHostBreaker.reset()
  }

  /// 切换账号、登出或图片策略变更时清空内存、在途任务、熔断器与磁盘缓存。
  func removeAll() {
    cache.removeAllObjects()
    for task in inFlight.values { task.cancel() }
    inFlight.removeAll()
    directHostBreaker.reset()
    Task.detached(priority: .utility) {
      if let dir = Self.cacheDirectory() {
        try? FileManager.default.removeItem(at: dir)
      }
    }
  }

  nonisolated static func cacheDirectory() -> URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("MoviePilotTVImageCache", isDirectory: true)
  }

  nonisolated static func diskFileURL(for url: URL) -> URL? {
    guard let dir = cacheDirectory() else { return nil }
    let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return dir.appendingPathComponent("\(hex).img")
  }

  nonisolated private static func pruneDiskCacheIfNeeded() {
    guard let dir = cacheDirectory(),
      let items = try? FileManager.default.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
        options: [.skipsHiddenFiles]
      )
    else { return }
    var entries: [(url: URL, size: Int64, mtime: Date)] = []
    var total: Int64 = 0
    for url in items {
      guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
      else { continue }
      let size = Int64(values.fileSize ?? 0)
      let mtime = values.contentModificationDate ?? .distantPast
      entries.append((url, size, mtime))
      total += size
    }
    guard total > maxDiskBytes else { return }
    entries.sort { $0.mtime < $1.mtime }
    for entry in entries where total > targetDiskBytes {
      try? FileManager.default.removeItem(at: entry.url)
      total -= entry.size
    }
  }
}

/// 带自然深色占位、二级缓存、直连熔断与同源 Bearer + Cookie 鉴权的 TV 图片组件。
struct TVRemoteImage: View {
  let url: URL?
  var authToken: String?
  var instanceOrigin: WebOrigin?
  var contentMode: ContentMode = .fill
  var fallbackIcon: String = "film"
  var maxPixelSize: Int = 1280

  @State private var loadedImage: UIImage?
  @State private var loadedURL: URL?

  var body: some View {
    let resolvedImage: UIImage? =
      if loadedURL == url, let img = loadedImage {
        img
      } else if let url, TVSessionManager.shared.hasLoadedImageSettingsForActiveServer {
        TVImageCache.shared.image(for: url)
      } else {
        nil
      }
    ZStack {
      LinearGradient(
        colors: [Color(hex: 0x1A1D28), Color(hex: 0x11131B)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      if let img = resolvedImage {
        Image(uiImage: img)
          .resizable()
          .aspectRatio(contentMode: contentMode)
      } else if !fallbackIcon.isEmpty {
        Image(systemName: fallbackIcon)
          .font(.system(size: 30, weight: .light))
          .foregroundStyle(Color.white.opacity(0.18))
      }
    }
    .clipped()
    .task(id: url) {
      await fetchImage()
    }
  }

  private func fetchImage() async {
    guard let url else {
      loadedImage = nil
      loadedURL = nil
      return
    }
    // 图片配置已就绪且内存缓存直接命中时，免 await 直出。
    if TVSessionManager.shared.hasLoadedImageSettingsForActiveServer,
      let cached = TVImageCache.shared.image(for: url)
    {
      loadedImage = cached
      loadedURL = url
      return
    }

    let settings: APIImageSettings
    if TVSessionManager.shared.hasLoadedImageSettingsForActiveServer {
      settings = TVSessionManager.shared.imageSettings
    } else {
      settings = await TVSessionManager.shared.ensureImageSettingsLoaded()
    }
    guard !Task.isCancelled else { return }
    let address = TVSessionManager.shared.activeServerAddress
    let effectiveURL: URL
    if let address {
      effectiveURL = TVMediaAPI.upgradedImageURL(for: url, address: address, settings: settings)
    } else {
      effectiveURL = url
    }
    if let cached = TVImageCache.shared.image(for: effectiveURL)
      ?? TVImageCache.shared.image(for: url)
    {
      loadedImage = cached
      loadedURL = url
      return
    }

    let pixelLimit = maxPixelSize
    if let diskImage = await TVImageCache.shared.loadDiskImage(
      for: effectiveURL, maxPixelSize: pixelLimit)
    {
      guard !Task.isCancelled else { return }
      if effectiveURL != url {
        TVImageCache.shared.set(diskImage, for: url)
      }
      loadedImage = diskImage
      loadedURL = url
      return
    }

    let token = authToken
    let origin = instanceOrigin
    let fetchedImage = await TVImageCache.shared.coalesce(url: effectiveURL) {
      await Self.downloadAndDecodeImage(
        effectiveURL: effectiveURL,
        originalURL: url,
        address: address,
        settings: settings,
        authToken: token,
        instanceOrigin: origin,
        maxPixelSize: pixelLimit
      )
    }
    guard !Task.isCancelled, let fetchedImage else { return }
    if effectiveURL != url {
      TVImageCache.shared.set(fetchedImage, for: url)
    }
    loadedImage = fetchedImage
    loadedURL = url
  }

  /// 执行含按主机熔断与后端代理回退的图片拉取，并在后台线程完成降采样解码与落盘。
  @MainActor
  private static func downloadAndDecodeImage(
    effectiveURL: URL,
    originalURL: URL,
    address: ServerAddress?,
    settings: APIImageSettings,
    authToken: String?,
    instanceOrigin: WebOrigin?,
    maxPixelSize: Int
  ) async -> UIImage? {
    let isSameOrigin = address != nil && WebOrigin(url: effectiveURL) == address?.origin
    let proxyFallback: URL? =
      (!isSameOrigin && address != nil)
      ? TVMediaAPI.fallbackProxyURL(for: effectiveURL, address: address!, settings: settings)
      : nil
    let directHost = (!isSameOrigin) ? effectiveURL.host?.lowercased() : nil

    var imageData: Data?
    if let directHost, let proxyFallback,
      TVImageCache.shared.directHostBreaker.shouldBypassDirect(for: directHost)
    {
      // 外部主机处于直连熔断冷却窗口内，直接跳过直连超时探测并走后端代理。
      imageData = await fetchImageBytes(
        from: proxyFallback, address: address, authToken: authToken,
        instanceOrigin: instanceOrigin, timeout: 15
      ).data
    } else {
      let directTimeout: TimeInterval = (proxyFallback != nil) ? 5 : 15
      let primary = await fetchImageBytes(
        from: effectiveURL, address: address, authToken: authToken,
        instanceOrigin: instanceOrigin, timeout: directTimeout
      )
      guard !Task.isCancelled else { return nil }
      if let data = primary.data {
        if let directHost {
          TVImageCache.shared.directHostBreaker.recordSuccess(for: directHost)
        }
        imageData = data
      } else {
        if let directHost, primary.statusCode == nil {
          TVImageCache.shared.directHostBreaker.recordFailure(for: directHost)
        }
        if let proxyFallback {
          imageData = await fetchImageBytes(
            from: proxyFallback, address: address, authToken: authToken,
            instanceOrigin: instanceOrigin, timeout: 15
          ).data
        } else if isSameOrigin, primary.statusCode != 401, let address,
          let directFallback = TVMediaAPI.directFallbackURL(
            for: effectiveURL, address: address)
        {
          imageData = await fetchImageBytes(
            from: directFallback, address: nil, authToken: nil,
            instanceOrigin: nil, timeout: 10
          ).data
        }
      }
    }

    guard !Task.isCancelled, let rawData = imageData, !rawData.isEmpty else { return nil }
    let decoded = await Task.detached(priority: .userInitiated) {
      TVImageCache.decodeDownsampled(rawData, maxPixelSize: maxPixelSize)
    }.value
    guard !Task.isCancelled, let decoded else { return nil }
    TVImageCache.shared.store(decoded, rawData: rawData, for: effectiveURL)
    if effectiveURL != originalURL {
      TVImageCache.shared.set(decoded, for: originalURL)
    }
    return decoded
  }

  /// 执行单次图片字节拉取（使用独立图片连接池 `imageSession`）；同源受保护图片接口返回 401 时自动续签一次资源 Cookie 并重试，跨源绝不附带凭据。
  @MainActor
  private static func fetchImageBytes(
    from targetURL: URL,
    address: ServerAddress?,
    authToken: String?,
    instanceOrigin: WebOrigin?,
    timeout: TimeInterval
  ) async -> (data: Data?, statusCode: Int?) {
    let origin = instanceOrigin ?? address?.origin
    let isSameOrigin = origin != nil && WebOrigin(url: targetURL) == origin
    let requiresResourceCookie =
      isSameOrigin
      && (targetURL.path.contains("/api/v1/system/img/")
        || targetURL.path.contains("/api/v1/system/cache/image")
        || targetURL.path.contains("/api/v1/mediaserver/"))

    func makeRequest() -> URLRequest {
      var req = URLRequest(url: targetURL)
      req.timeoutInterval = timeout
      if isSameOrigin {
        if let authToken, !authToken.isEmpty {
          req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        if let cookie = TVSessionManager.shared.currentResourceCookieHeader(for: targetURL),
          !cookie.isEmpty
        {
          req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let address {
          CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &req, for: address)
        }
      }
      return req
    }

    do {
      let (data, response) = try await TVNetworkSession.imageSession.data(for: makeRequest())
      guard let http = response as? HTTPURLResponse else { return (nil, nil) }
      if (200...299).contains(http.statusCode) {
        return (data, http.statusCode)
      }
      if http.statusCode == 401, requiresResourceCookie,
        let address, let authToken, !authToken.isEmpty
      {
        _ = await TVSessionManager.shared.refreshResourceCookie(for: address, token: authToken)
        guard !Task.isCancelled else { return (nil, 401) }
        let (retryData, retryResponse) = try await TVNetworkSession.imageSession.data(
          for: makeRequest())
        guard let retryHTTP = retryResponse as? HTTPURLResponse else { return (nil, nil) }
        if (200...299).contains(retryHTTP.statusCode) {
          return (retryData, retryHTTP.statusCode)
        }
        return (nil, retryHTTP.statusCode)
      }
      return (nil, http.statusCode)
    } catch {
      return (nil, nil)
    }
  }
}

/// 全局共享 TV 网络会话代理：支持局域网自签名 HTTPS 证书开关，并在跨源重定向时剥离敏感认证头。
final class TVInsecureTLSDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, Sendable {
  /// 跨源重定向时剥离 `Authorization`、`Cookie` 与 `cf-access-token`，严防凭据泄露到第三方域。
  static func sanitizedRedirectRequest(
    from originalURL: URL?,
    redirectRequest: URLRequest
  ) -> URLRequest {
    var sanitized = redirectRequest
    guard let originalURL,
      let nextURL = redirectRequest.url,
      let origOrigin = WebOrigin(url: originalURL),
      let nextOrigin = WebOrigin(url: nextURL),
      origOrigin == nextOrigin
    else {
      sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
      sanitized.setValue(nil, forHTTPHeaderField: "Cookie")
      sanitized.setValue(nil, forHTTPHeaderField: "cf-access-token")
      return sanitized
    }
    return sanitized
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    let sanitized = Self.sanitizedRedirectRequest(
      from: task.originalRequest?.url ?? response.url,
      redirectRequest: request
    )
    completionHandler(sanitized)
  }

  func urlSession(
    _ session: URLSession,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    let allow = UserDefaults.standard.object(forKey: "tv.network.allowSelfSigned") as? Bool ?? true
    if allow,
      challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let trust = challenge.protectionSpace.serverTrust
    {
      completionHandler(.useCredential, URLCredential(trust: trust))
      return
    }
    completionHandler(.performDefaultHandling, nil)
  }
}

enum TVNetworkSession {
  private static let delegate = TVInsecureTLSDelegate()

  /// 专用 JSON 业务会话，与图片连接池隔离避免海报墙阻塞接口响应。
  static let shared: URLSession = {
    let config = URLSessionConfiguration.default
    config.httpMaximumConnectionsPerHost = 10
    config.timeoutIntervalForRequest = 20
    config.timeoutIntervalForResource = 45
    config.waitsForConnectivity = false
    return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
  }()

  /// 专用图片下载会话，12 并发连接池隔离大屏海报墙流量。
  static let imageSession: URLSession = {
    let config = URLSessionConfiguration.default
    config.httpMaximumConnectionsPerHost = 12
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 30
    config.waitsForConnectivity = false
    return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
  }()

  /// 共享无 Cookie 临时会话，供局域网探测与认证请求复用连接并避免重复创建泄漏 `URLSession`。
  static let ephemeral: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpMaximumConnectionsPerHost = 12
    config.timeoutIntervalForRequest = 18
    config.timeoutIntervalForResource = 35
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.waitsForConnectivity = false
    return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
  }()

  static func makeEphemeral() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 18
    config.timeoutIntervalForResource = 35
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
  }
}

extension Notification.Name {
  static let moviePilotPlaybackDidStop = Notification.Name("MoviePilot.PlaybackDidStop")
  static let moviePilotFavoritesDidChange = Notification.Name("MoviePilot.FavoritesDidChange")
}

/// 数字与文案格式化工具：消除 `.0` 并在 `>= 1000` 时添加千分位逗号。
enum TVFormatters {
  static func mediaTypeLabel(_ raw: String?) -> String {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return ""
    }
    switch raw.lowercased() {
    case "movie": return "电影"
    case "series", "show", "tv", "tvshow": return "电视剧"
    case "season": return "季"
    case "episode": return "剧集"
    case "boxset", "collection": return "合集"
    case "musicalbum", "album": return "音乐专辑"
    case "audio", "track", "song": return "音乐"
    default: return raw
    }
  }

  static func count(_ value: Int) -> String {
    let fmt = NumberFormatter()
    fmt.numberStyle = .decimal
    return fmt.string(from: NSNumber(value: value)) ?? "\(value)"
  }

  static func duration(seconds: Int) -> String {
    guard seconds > 0 else { return "00:00" }
    let h = seconds / 3600
    let m = (seconds % 3600) / 60
    let s = seconds % 60
    if h > 0 {
      return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
  }

  static func clockTime(addingSeconds offset: Int = 0) -> String {
    let date = Date().addingTimeInterval(TimeInterval(max(0, offset)))
    let fmt = DateFormatter()
    fmt.dateFormat = "HH:mm"
    return fmt.string(from: date)
  }

  static func rating(_ value: Double?) -> String? {
    guard let value, value > 0 else { return nil }
    return String(format: "%.1f", value)
  }

  static func airDateCountdown(from rawDate: String?) -> (text: String, tone: TVBadgeTone) {
    guard let raw = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return ("待定", .neutral)
    }
    let fmt = DateFormatter()
    fmt.calendar = Calendar(identifier: .gregorian)
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "yyyy-MM-dd"
    guard let target = fmt.date(from: String(raw.prefix(10))) else {
      return (raw, .neutral)
    }
    let cal = Calendar(identifier: .gregorian)
    let today = cal.startOfDay(for: Date())
    let days = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: target)).day ?? 0
    if days == 0 {
      return ("今天更新", .warning)
    } else if days > 0 && days <= 30 {
      return ("\(days) 天后", .info)
    }
    return (String(raw.prefix(10)), .neutral)
  }

  /// 仅解析真实今天/未来的播出倒计时，过去日期或空值返回 `nil`，避免将创建日期误标在海报角标上。
  static func futureAirDateCountdown(from rawDate: String?) -> (text: String, tone: TVBadgeTone)? {
    guard let raw = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    let fmt = DateFormatter()
    fmt.calendar = Calendar(identifier: .gregorian)
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "yyyy-MM-dd"
    guard let target = fmt.date(from: String(raw.prefix(10))) else {
      return nil
    }
    let cal = Calendar(identifier: .gregorian)
    let today = cal.startOfDay(for: Date())
    let days = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: target)).day ?? -1
    if days < 0 {
      return nil
    } else if days == 0 {
      return ("今天更新", .warning)
    } else if days <= 30 {
      return ("\(days) 天后", .info)
    }
    return (String(raw.prefix(10)), .info)
  }
}
