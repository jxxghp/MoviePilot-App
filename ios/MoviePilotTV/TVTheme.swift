import MoviePilotCore
import SwiftUI
import UIKit

/// Apple TV 端背景色板预设，直接消费 `shared/design-tokens/palette.json` 生成的 `GeneratedDesignTokens`。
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

  var swatch: Color { stops.count > 1 ? stops[1] : Color(hex: 0x181B24) }
}

/// Apple TV 端强调色预设，与三端 SSOT 强调色保持同源。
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

/// Apple TV 端外观与播放偏好持久化存储（复用现有 `nativeV2.playback.*` 键名）。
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
  }

  var accentColor: Color { accentPreset.color }
  var primaryCanvasColor: Color { backgroundPreset.stops.first ?? Color(hex: 0x101218) }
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

/// 遵守 `aesthetic-optimization-spec.md` §2.1 的高对比度柔底徽标配方。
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
    case .danger: Color(hex: 0xFF8A94, alpha: 0.16)
    case .neutral: Color.white.opacity(0.10)
    case .poster: Color.black.opacity(0.66)
    }
  }

  var foreground: Color {
    switch self {
    case .success: Color(hex: 0x8CF0B4)
    case .info: Color(hex: 0x8FD3FF)
    case .warning: Color(hex: 0xFFD98A)
    case .danger: Color(hex: 0xFFA3AB)
    case .neutral: Color(hex: 0xE6EAF2)
    case .poster: Color.white
    }
  }

  var border: Color {
    switch self {
    case .success: Color(hex: 0x75E6A3, alpha: 0.28)
    case .info: Color(hex: 0x75C7FF, alpha: 0.28)
    case .warning: Color(hex: 0xFFCC6B, alpha: 0.28)
    case .danger: Color(hex: 0xFF8A94, alpha: 0.28)
    case .neutral: Color.white.opacity(0.16)
    case .poster: Color.white.opacity(0.12)
    }
  }
}

/// 客厅 10 英尺可读的高对比度柔底徽标。
struct TVBadge: View {
  let text: String
  var systemImage: String?
  var tone: TVBadgeTone = .neutral

  var body: some View {
    HStack(spacing: 6) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(.system(size: 15, weight: .semibold))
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
        .overlay(Capsule().strokeBorder(tone.border, lineWidth: 1))
    }
  }
}

/// 影院级流光暗色背景，随用户选择的 `palette.json` 预设平滑变化。
struct TVAmbientBackground: View {
  @EnvironmentObject private var prefs: TVPreferencesStore

  var body: some View {
    let stops = prefs.backgroundPreset.stops
    ZStack {
      LinearGradient(
        stops: [
          .init(color: stops[0], location: 0.0),
          .init(color: stops[1], location: 0.34),
          .init(color: stops[2], location: 0.70),
          .init(color: stops[3], location: 1.0),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      RadialGradient(
        colors: [prefs.accentColor.opacity(0.18), .clear],
        center: UnitPoint(x: 0.80, y: 0.14),
        startRadius: 40,
        endRadius: 760
      )
      RadialGradient(
        colors: [Color.white.opacity(0.05), .clear],
        center: UnitPoint(x: 0.16, y: 0.88),
        startRadius: 20,
        endRadius: 560
      )
    }
    .ignoresSafeArea()
  }
}

/// Liquid Glass 通用面板底材（适配 tvOS 焦点空间层级）。
struct TVGlassCardModifier: ViewModifier {
  var cornerRadius: CGFloat = 24
  var opacity: Double = 0.08

  func body(content: Content) -> some View {
    content
      .background {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .fill(Color.white.opacity(opacity))
          .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
              .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
          }
      }
  }
}

extension View {
  func tvGlassCard(cornerRadius: CGFloat = 24, opacity: Double = 0.08) -> some View {
    modifier(TVGlassCardModifier(cornerRadius: cornerRadius, opacity: opacity))
  }
}

/// 海报/宽卡焦点按钮样式：提供 tvOS 经典的缩放抬起、柔和光晕与高对比描边。
struct TVFocusCardStyle: ButtonStyle {
  var cornerRadius: CGFloat = 18
  var focusScale: CGFloat = 1.06

  func makeBody(configuration: Configuration) -> some View {
    TVFocusCardWrapper(
      configuration: configuration,
      cornerRadius: cornerRadius,
      focusScale: focusScale
    )
  }

  private struct TVFocusCardWrapper: View {
    let configuration: Configuration
    let cornerRadius: CGFloat
    let focusScale: CGFloat
    @Environment(\.isFocused) private var isFocused
    @EnvironmentObject private var prefs: TVPreferencesStore

    var body: some View {
      configuration.label
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
              isFocused ? Color.white.opacity(0.95) : Color.white.opacity(0.08),
              lineWidth: isFocused ? 4 : 1
            )
        }
        .scaleEffect(configuration.isPressed ? focusScale * 0.97 : (isFocused ? focusScale : 1.0))
        .shadow(
          color: isFocused ? prefs.accentColor.opacity(0.40) : Color.black.opacity(0.28),
          radius: isFocused ? 28 : 10,
          y: isFocused ? 14 : 6
        )
        .animation(.spring(response: 0.24, dampingFraction: 0.80), value: isFocused)
        .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
  }
}

/// 胶囊操作按钮样式：聚焦时转为实心高对比亮白底配深色文字，确保 10 英尺外焦点一目了然。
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

    private var backgroundColor: Color {
      if isFocused {
        return variant == .destructive ? Color(hex: 0xFF6B78) : Color(hex: 0xF5F7FA)
      }
      switch variant {
      case .primary: return Color(hex: 0xF0F2F7)
      case .selected: return Color.white.opacity(0.24)
      case .destructive: return Color(hex: 0xFF8A94, alpha: 0.20)
      case .glass: return Color.white.opacity(0.11)
      }
    }

    private var foregroundColor: Color {
      if isFocused {
        return variant == .destructive ? .white : Color(hex: 0x0C0F16)
      }
      switch variant {
      case .primary: return Color(hex: 0x0C0F16)
      case .destructive: return Color(hex: 0xFFA3AB)
      case .selected, .glass: return .white
      }
    }

    var body: some View {
      configuration.label
        .font(.system(size: 21, weight: .semibold))
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background {
          Capsule()
            .fill(backgroundColor)
            .overlay {
              Capsule()
                .strokeBorder(
                  isFocused ? Color.white : Color.white.opacity(variant == .primary ? 0 : 0.16),
                  lineWidth: isFocused ? 2 : 1
                )
            }
        }
        .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1.0))
        .shadow(
          color: isFocused ? Color.black.opacity(0.45) : .clear,
          radius: 18,
          y: 8
        )
        .animation(.spring(response: 0.20, dampingFraction: 0.80), value: isFocused)
        .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
  }
}

/// 内存缓存的远程认证图片加载器（复用 MoviePilot 同源代理并隔离跨源凭据）。
@MainActor
final class TVImageCache {
  static let shared = TVImageCache()
  private let cache = NSCache<NSURL, UIImage>()

  private init() {
    cache.countLimit = 280
    cache.totalCostLimit = 180 * 1024 * 1024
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

  var estimatedBytes: Int {
    // NSCache 不直接暴露字节统计，返回近似上限提示或实际缓存计数估算。
    0
  }
}

/// 带占位渐变与同源 Bearer 鉴权的 TV 海报/背景图组件。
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
        colors: [Color(hex: 0x222636), Color(hex: 0x151822)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      if let img = loadedImage, loadedURL == url {
        Image(uiImage: img)
          .resizable()
          .aspectRatio(contentMode: contentMode)
      } else {
        Image(systemName: fallbackIcon)
          .font(.system(size: 32, weight: .light))
          .foregroundStyle(Color.white.opacity(0.22))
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
    // 严格遵守安全边界：仅当目标地址与当前 MoviePilot 实例同源时才附带 Bearer Token 与资源 Cookie。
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

/// 数字格式化工具：消除 `.0` 并在 `>= 1000` 时添加千分位逗号。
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
    } else if days < 0 {
      return (String(raw.prefix(10)), .neutral)
    }
    return (String(raw.prefix(10)), .neutral)
  }
}
