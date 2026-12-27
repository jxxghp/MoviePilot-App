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
    case .graphite: "极简石墨"
    case .cinematic: "星夜紫玫"
    case .ocean: "深海极光"
    case .forest: "静谧松林"
    case .amber: "暖阳琥珀"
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
    case .violet: "星耀紫"
    case .azure: "极光蓝"
    case .emerald: "翡翠绿"
    case .rose: "珊瑚粉"
    case .amber: "琥珀金"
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
  @Published var useLargeBuffer: Bool {
    didSet {
      UserDefaults.standard.set(
        useLargeBuffer ? "large" : "standard", forKey: "nativeV2.playback.bufferProfile")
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
    useLargeBuffer = ud.string(forKey: "nativeV2.playback.bufferProfile") == "large"
    allowSelfSignedTLS = ud.object(forKey: "tv.network.allowSelfSigned") as? Bool ?? true
    forceSoftwareDecoding = ud.string(forKey: "nativeV2.playback.decodeMode") == "sw_force"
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
            fallbackIcon: ""
          )
          .frame(width: geo.size.width, height: geo.size.height)
          .clipped()
          .blur(radius: blurRadius)
          .saturation(blurRadius > 0 ? 1.35 : 1.06)
          .opacity(1.0 - dimAmount)
          .transition(.opacity)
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

        // 底部宽幅 6 段羽化融合至画布底色，彻底杜绝水平分割线
        LinearGradient(
          stops: [
            .init(color: .clear, location: bottomFeatherStart),
            .init(color: canvas.opacity(0.28), location: min(0.98, bottomFeatherStart + 0.14)),
            .init(color: canvas.opacity(0.68), location: min(0.99, bottomFeatherStart + 0.28)),
            .init(color: canvas.opacity(0.93), location: min(0.995, bottomFeatherStart + 0.42)),
            .init(color: canvas, location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      }
      .animation(.easeInOut(duration: 0.55), value: imageURL)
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
/// - 未聚焦：完全无边框，仅自然投影，画面干净纯粹；
/// - 聚焦：平滑悬浮放大（1.08x）+ 电影级深阴影 + 左上角微光扫过的光学反射边（无笨重 4pt 白框）。
struct TVArtworkFocusStyle: ButtonStyle {
  var cornerRadius: CGFloat = 16
  var focusScale: CGFloat = 1.08

  func makeBody(configuration: Configuration) -> some View {
    TVArtworkFocusWrapper(
      configuration: configuration,
      cornerRadius: cornerRadius,
      focusScale: focusScale
    )
  }

  private struct TVArtworkFocusWrapper: View {
    let configuration: Configuration
    let cornerRadius: CGFloat
    let focusScale: CGFloat
    @Environment(\.isFocused) private var isFocused

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      configuration.label
        .clipShape(shape)
        .overlay {
          if isFocused {
            // 顶部微光扫光 + 极细 1.5pt 光学折射高光边
            ZStack {
              shape.fill(
                LinearGradient(
                  colors: [Color.white.opacity(0.22), Color.white.opacity(0.03), .clear],
                  startPoint: .topLeading,
                  endPoint: UnitPoint(x: 0.72, y: 0.58)
                )
              )
              shape.strokeBorder(
                LinearGradient(
                  colors: [
                    Color.white.opacity(0.72),
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.32),
                  ],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                ),
                lineWidth: 1.5
              )
            }
            .allowsHitTesting(false)
          }
        }
        .scaleEffect(configuration.isPressed ? focusScale * 0.96 : (isFocused ? focusScale : 1.0))
        .shadow(
          color: Color.black.opacity(isFocused ? 0.68 : 0.34),
          radius: isFocused ? 34 : 14,
          y: isFocused ? 22 : 8
        )
        .animation(.spring(response: 0.26, dampingFraction: 0.80), value: isFocused)
        .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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
        .scaleEffect(configuration.isPressed ? 0.98 : (isFocused ? focusScale : 1.0))
        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isFocused)
        .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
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
        .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.05 : 1.0))
        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isFocused)
        .animation(.easeInOut(duration: 0.18), value: isSelected)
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

  func makeBody(configuration: Configuration) -> some View {
    TVPillWrapper(
      configuration: configuration,
      variant: variant,
      horizontalPadding: horizontalPadding,
      verticalPadding: verticalPadding
    )
  }

  private struct TVPillWrapper: View {
    let configuration: Configuration
    let variant: Variant
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    @Environment(\.isFocused) private var isFocused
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
          if isFocused {
            Capsule()
              .fill(variant == .destructive ? Color(hex: 0xFF5A68) : Color.white)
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
        .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.07 : 1.0))
        .animation(.spring(response: 0.22, dampingFraction: 0.80), value: isFocused)
        .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
  }
}

/// 内存缓存的远程认证图片加载器。
@MainActor
final class TVImageCache {
  static let shared = TVImageCache()
  private let cache = NSCache<NSURL, UIImage>()

  private init() {
    cache.countLimit = 320
    cache.totalCostLimit = 220 * 1024 * 1024
  }

  func image(for url: URL) -> UIImage? {
    cache.object(forKey: url as NSURL)
  }

  func set(_ image: UIImage, for url: URL) {
    let cost = Int(image.size.width * image.size.height * 4)
    cache.setObject(image, forKey: url as NSURL, cost: max(1, cost))
  }

  func removeAll() {
    cache.removeAllObjects()
  }
}

/// 带自然深色占位与同源 Bearer + Cookie 鉴权的 TV 图片组件。
struct TVRemoteImage: View {
  let url: URL?
  var authToken: String?
  var instanceOrigin: WebOrigin?
  var contentMode: ContentMode = .fill
  var fallbackIcon: String = "film"

  @State private var loadedImage: UIImage?
  @State private var loadedURL: URL?

  var body: some View {
    ZStack {
      LinearGradient(
        colors: [Color(hex: 0x1A1D28), Color(hex: 0x11131B)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      if let img = loadedImage, loadedURL == url {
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
    if let cached = TVImageCache.shared.image(for: url) {
      loadedImage = cached
      loadedURL = url
      return
    }
    var req = URLRequest(url: url)
    req.timeoutInterval = 15
    if let authToken, !authToken.isEmpty,
      let origin = instanceOrigin,
      let targetOrigin = WebOrigin(url: url),
      targetOrigin == origin
    {
      req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
      if let cookie = TVSessionManager.shared.currentResourceCookieHeader(for: url), !cookie.isEmpty {
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
      }
    }
    do {
      let (data, response) = try await TVNetworkSession.shared.data(for: req)
      guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
        let image = UIImage(data: data)
      else { return }
      guard !Task.isCancelled else { return }
      TVImageCache.shared.set(image, for: url)
      loadedImage = image
      loadedURL = url
    } catch {
      return
    }
  }
}

/// 全局共享 TV 网络会话，支持局域网自签名 HTTPS 证书开关。
final class TVInsecureTLSDelegate: NSObject, URLSessionDelegate, Sendable {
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

  static let shared: URLSession = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 20
    config.timeoutIntervalForResource = 45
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
