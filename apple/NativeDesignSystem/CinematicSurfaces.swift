import Combine
import MoviePilotCore
import SwiftUI
import UIKit

/// 存储可见卡片的窗口坐标，滚动时合并同一帧的布局回调。
@MainActor
enum NativePetCardEdges {
  static let changes = PassthroughSubject<Void, Never>()
  private static var frames: [UUID: CGRect] = [:]

  /// 视图退出时移除原有支撑面。
  static func update(_ id: UUID, _ frame: CGRect?) {
    guard frames[id] != frame else { return }
    frames[id] = frame
    changes.send(())
  }

  /// 全屏舞台和主窗口共用逻辑点坐标，仅传递卡片矩形，供主动跳跃采样。
  static func snapshot(size: CGSize) -> [[Any]] {
    frames.compactMap { id, rect -> [Any]? in
      guard !rect.isEmpty, rect.minY >= 0, rect.minY < size.height,
        rect.maxX > 0, rect.minX < size.width
      else { return nil }
      return [id.uuidString, rect.minX, rect.minY, rect.width, rect.height]
    }
  }
}

/// 背景探针不参与布局或手势命中。
private struct NativePetCardProbe: View {
  @State private var id = UUID()

  var body: some View {
    GeometryReader { proxy in
      let frame = proxy.frame(in: .global)
      Color.clear
        .onAppear { NativePetCardEdges.update(id, frame) }
        .onChange(of: frame) { NativePetCardEdges.update(id, $0) }
        .onDisappear { NativePetCardEdges.update(id, nil) }
    }
    .allowsHitTesting(false)
  }
}

extension View {
  /// 标记可供全屏助手站立的原生卡片。
  func petCardEdge(_ enabled: Bool = true) -> some View {
    background { if enabled { NativePetCardProbe() } }
  }
}

/// 全局自适应语义色彩体系：基于 iOS UIColor 动态 trait 自动响应深色/浅色主题，统一保障导航栏底色、角标、胶囊、状态色与输入框的高对比可读性。
enum NativeTheme {
  /// 构造自动响应深/浅色环境的动态 SwiftUI Color。
  static func adaptive(light: UIColor, dark: UIColor) -> Color {
    Color(
      uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? dark : light
      })
  }

  // MARK: - 语义状态文字与图标色（由 GeneratedDesignTokens.Semantic 单一事实源驱动，浅色对比度 >= 5.0:1）
  static let success = GeneratedDesignTokens.Semantic.success
  static let warning = GeneratedDesignTokens.Semantic.warning
  static let danger = GeneratedDesignTokens.Semantic.danger
  static let info = GeneratedDesignTokens.Semantic.info
  static let brand = GeneratedDesignTokens.Semantic.brand
  static let pink = GeneratedDesignTokens.Semantic.pink
  static let cyan = GeneratedDesignTokens.Semantic.cyan

  // MARK: - 胶囊 / 角标 / 输入框 / 次级文案
  static let chipFill = GeneratedDesignTokens.Semantic.chipFill
  static let chipBorder = GeneratedDesignTokens.Semantic.chipBorder
  static let chipText = GeneratedDesignTokens.Semantic.chipText
  static let badgeFill = GeneratedDesignTokens.Semantic.badgeFill
  static let badgeMutedText = GeneratedDesignTokens.Semantic.badgeMutedText
  static let fieldFill = GeneratedDesignTokens.Semantic.fieldFill
  static let fieldBorder = GeneratedDesignTokens.Semantic.fieldBorder
  static let primaryButtonBackground = GeneratedDesignTokens.Semantic.primaryButtonBackground
  static let primaryButtonForeground = GeneratedDesignTokens.Semantic.primaryButtonForeground
  static let divider = GeneratedDesignTokens.Semantic.divider

  /// 根据给定底色在当前色彩模式下的 sRGB 相对亮度自动派生高对比前景色（纯白或深墨色），保障实色徽章/胶囊/主按钮满足 WCAG AA 可读性。
  static func onAccentForeground(for background: Color, colorScheme: ColorScheme) -> Color {
    let traits = UITraitCollection(
      userInterfaceStyle: colorScheme == .dark ? .dark : .light)
    let resolved = UIColor(background).resolvedColor(with: traits)
    let luminance = relativeLuminance(of: resolved)
    let contrastWithWhite = (1.0 + 0.05) / (luminance + 0.05)
    // 深墨色 #0C0E14 相对亮度约 0.0033
    let contrastWithInk = (luminance + 0.05) / (0.0033 + 0.05)
    return contrastWithWhite >= contrastWithInk
      ? Color.white
      : Color(red: 0.05, green: 0.055, blue: 0.08)
  }

  /// 计算 UIKit 颜色在 sRGB 空间下的 WCAG 2.1 相对亮度（0.0 ~ 1.0）。
  private static func relativeLuminance(of color: UIColor) -> Double {
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 1
    if let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
      let converted = color.cgColor.converted(
        to: sRGB, intent: .defaultIntent, options: nil),
      let components = converted.components, components.count >= 3
    {
      r = components[0]
      g = components[1]
      b = components[2]
    } else {
      color.getRed(&r, green: &g, blue: &b, alpha: &a)
    }
    /// 将 sRGB 通道还原到线性空间以计算相对亮度。
    func linearize(_ channel: CGFloat) -> Double {
      let c = min(max(Double(channel), 0), 1)
      return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
  }

  /// 根据当前外观与背景色板计算顶部状态栏安全区柔和遮罩色（浅色模式无缝贴合浅色底，深色模式无缝贴合深色底）。
  @MainActor
  static func topVeilColor(for colorScheme: ColorScheme, appearance: NativeAppearanceStore) -> Color
  {
    if let first = appearance.backgroundStops(for: colorScheme).first?.color {
      return first
    }
    return colorScheme == .light
      ? Color(red: 0.94, green: 0.93, blue: 0.99)
      : Color(red: 0.17, green: 0.15, blue: 0.21)
  }
}

/// 沉浸式头图顶部护读渐变层：克制压暗顶部状态栏与导航按钮区域，确保白底/浅色海报下图标与时间仍清晰可读。
@MainActor
struct NativeHeroTopScrim: View {
  let height: CGFloat
  let colorScheme: ColorScheme

  var body: some View {
    let isLight = colorScheme == .light
    LinearGradient(
      stops: isLight
        ? [
          .init(color: Color.black.opacity(0.28), location: 0),
          .init(color: Color.black.opacity(0.10), location: 0.56),
          .init(color: .clear, location: 1),
        ]
        : [
          .init(color: Color.black.opacity(0.48), location: 0),
          .init(color: Color.black.opacity(0.18), location: 0.56),
          .init(color: .clear, location: 1),
        ],
      startPoint: .top,
      endPoint: .bottom
    )
    .frame(height: max(height, 64))
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// 统一自适应小角标组件：深浅色主题下均保证高对比度与柔和边框层次。
@MainActor
struct NativeAdaptiveBadge: View {
  let text: String
  let tint: Color?
  let filled: Bool
  @Environment(\.colorScheme) private var colorScheme

  init(_ text: String, tint: Color? = nil, filled: Bool = false) {
    self.text = text
    self.tint = tint
    self.filled = filled
  }

  var body: some View {
    let fillColor = tint ?? NativeTheme.primaryButtonBackground
    Text(text)
      .font(.caption2.weight(.semibold))
      .foregroundStyle(
        filled
          ? NativeTheme.onAccentForeground(for: fillColor, colorScheme: colorScheme)
          : (tint ?? NativeTheme.chipText)
      )
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background {
        if filled {
          Capsule().fill(fillColor)
        } else if let tint {
          Capsule()
            .fill(tint.opacity(0.14))
            .overlay { Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 0.6) }
        } else {
          Capsule()
            .fill(NativeTheme.chipFill)
            .overlay { Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.6) }
        }
      }
  }
}

/// 免配置多来源媒体评分微标数据（统一承载 IMDb / TMDB / 烂番茄新鲜度 / 豆瓣 / Bangumi / AniList）。
struct NativeMediaRatingBadge: Identifiable, Hashable, Sendable {
  /// 受支持的评分来源标识及固定展示优先级顺序。
  enum Source: String, CaseIterable, Hashable, Sendable {
    case imdb
    case tmdb
    case rottenTomatoes = "rottentomatoes"
    case douban
    case bangumi
    case anilist
    case community
  }

  let source: Source
  let displayText: String

  var id: String { source.rawValue }

  /// 将 10 分制浮点分数格式化为单小数位文本；无有效正分时返回 `nil`。
  static func formatTenScale(_ value: Double?) -> String? {
    guard let value, value.isFinite, value > 0 else { return nil }
    return String(format: "%.1f", min(value, 10.0))
  }

  /// 将百分制新鲜度格式化为整数百分比文本；无有效正值时返回 `nil`。
  static func formatPercent(_ value: Double?) -> String? {
    guard let value, value.isFinite, value > 0 else { return nil }
    return "\(Int(min(max(value, 1), 100).rounded()))%"
  }

  /// 将后端 `media_source` 或媒体服务器 `ratings[].source` 归一化为标准评分来源枚举。
  static func mapSource(_ raw: String?) -> Source? {
    switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "imdb": .imdb
    case "themoviedb", "tmdb": .tmdb
    case "rottentomatoes", "rotten_tomatoes", "rt", "critic": .rottenTomatoes
    case "douban", "douban_movie": .douban
    case "bangumi", "bgm": .bangumi
    case "anilist": .anilist
    case "community": .community
    default: nil
    }
  }
}

/// 发现页主视觉与影视/媒体库详情页共用的紧凑多元评分微标横排（品牌小图标 + 等宽粗体分数）。
@MainActor
struct NativeMediaRatingsRow: View {
  let badges: [NativeMediaRatingBadge]
  var textColor: Color = .primary
  var compact: Bool = false

  var body: some View {
    if !badges.isEmpty {
      HStack(spacing: compact ? 9 : 12) {
        ForEach(badges) { badge in
          HStack(spacing: 4.5) {
            sourceMicroIcon(for: badge.source)
            Text(badge.displayText)
              .font((compact ? Font.caption2 : Font.caption).monospacedDigit().weight(.bold))
              .foregroundStyle(textColor)
              .lineLimit(1)
          }
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel(accessibilitySummary)
    }
  }

  private var accessibilitySummary: String {
    badges.map { badge in
      let name: String =
        switch badge.source {
        case .imdb: "IMDb"
        case .tmdb: "TMDB"
        case .rottenTomatoes: "烂番茄"
        case .douban: "豆瓣"
        case .bangumi: "Bangumi"
        case .anilist: "AniList"
        case .community: "评分"
        }
      return "\(name) \(badge.displayText)"
    }.joined(separator: "，")
  }

  @ViewBuilder
  private func sourceMicroIcon(for source: NativeMediaRatingBadge.Source) -> some View {
    let iconSide: CGFloat = compact ? 14 : 15.5
    switch source {
    case .imdb:
      Text("IMDb")
        .font(.system(size: compact ? 8.5 : 9.5, weight: .black, design: .rounded))
        .tracking(-0.3)
        .foregroundStyle(Color(red: 0.08, green: 0.08, blue: 0.08))
        .padding(.horizontal, compact ? 4 : 4.8)
        .padding(.vertical, compact ? 1.2 : 1.6)
        .background(
          Color(red: 0.96, green: 0.77, blue: 0.09),
          in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)
        )
    case .tmdb:
      Image("logo-tmdb")
        .resizable()
        .scaledToFit()
        .frame(width: iconSide, height: iconSide)
        .clipShape(RoundedRectangle(cornerRadius: 3.8, style: .continuous))
    case .rottenTomatoes:
      ZStack(alignment: .top) {
        Circle()
          .fill(
            LinearGradient(
              colors: [
                Color(red: 1.00, green: 0.28, blue: 0.14),
                Color(red: 0.88, green: 0.12, blue: 0.05),
              ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
          .frame(width: iconSide - 1.5, height: iconSide - 1.5)
          .offset(y: 1)
        Capsule()
          .fill(Color(red: 0.18, green: 0.72, blue: 0.30))
          .frame(width: 6.5, height: 2.6)
      }
      .frame(width: iconSide, height: iconSide)
    case .douban:
      Image("logo-douban")
        .resizable()
        .scaledToFit()
        .frame(width: iconSide, height: iconSide)
        .clipShape(RoundedRectangle(cornerRadius: 3.8, style: .continuous))
    case .bangumi:
      Image("logo-bangumi")
        .resizable()
        .scaledToFit()
        .frame(width: iconSide, height: iconSide)
        .clipShape(RoundedRectangle(cornerRadius: 3.8, style: .continuous))
    case .anilist:
      Text("AL")
        .font(.system(size: compact ? 8.5 : 9.5, weight: .black, design: .rounded))
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .padding(.vertical, 1.5)
        .background(
          Color(red: 0.01, green: 0.66, blue: 1.00),
          in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)
        )
    case .community:
      Image(systemName: "star.fill")
        .font(.system(size: compact ? 10.5 : 12, weight: .bold))
        .foregroundStyle(NativeTheme.warning)
    }
  }
}

/// 统一 38 点分区大胶囊页签：供词表管理、规则测试与媒体库一级切换复用，保持相同高度、字号与选中态。
@MainActor
struct NativeSectionTabPill: View {
  let title: String
  let symbol: String?
  let isSelected: Bool
  let minimumWidth: CGFloat?

  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  init(
    _ title: String, symbol: String? = nil, isSelected: Bool, minimumWidth: CGFloat? = nil
  ) {
    self.title = title
    self.symbol = symbol
    self.isSelected = isSelected
    self.minimumWidth = minimumWidth
  }

  var body: some View {
    HStack(spacing: 6) {
      if let symbol {
        Image(systemName: symbol)
      }
      Text(title)
        .lineLimit(1)
    }
    .font(.subheadline.weight(isSelected ? .semibold : .medium))
    .foregroundStyle(.primary.opacity(isSelected ? 0.98 : 0.78))
    .padding(.horizontal, 16)
    .frame(minWidth: minimumWidth, maxWidth: minimumWidth == nil ? .infinity : nil, minHeight: 38)
    .background {
      Capsule()
        .fill(
          isSelected
            ? appearance.accentColor.opacity(colorScheme == .light ? 0.16 : 0.24)
            : NativeTheme.chipFill
        )
        .overlay {
          Capsule()
            .strokeBorder(
              isSelected ? appearance.accentColor.opacity(0.45) : NativeTheme.chipBorder,
              lineWidth: 0.7
            )
        }
    }
  }
}

/// 统一自适应筛选/切换胶囊按钮：选中态自动派生高对比前景，未选态自适应磨砂底与清晰边框文字。
@MainActor
struct NativeAdaptivePill: View {
  let title: String
  let symbol: String?
  let isSelected: Bool
  let tint: Color?

  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  init(_ title: String, symbol: String? = nil, isSelected: Bool, tint: Color? = nil) {
    self.title = title
    self.symbol = symbol
    self.isSelected = isSelected
    self.tint = tint
  }

  var body: some View {
    let activeColor = tint ?? appearance.accentColor
    HStack(spacing: 5) {
      if let symbol {
        Image(systemName: symbol)
          .font(.caption2.weight(.semibold))
      }
      Text(title)
        .font(.caption.weight(.semibold))
        .lineLimit(1)
    }
    .foregroundStyle(
      isSelected
        ? NativeTheme.onAccentForeground(for: activeColor, colorScheme: colorScheme)
        : NativeTheme.chipText
    )
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background {
      if isSelected {
        Capsule().fill(activeColor)
      } else {
        Capsule()
          .fill(NativeTheme.chipFill)
          .overlay { Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7) }
      }
    }
  }
}

/// 标记当前视图树是否处于原生模态弹窗（`.sheet`）中，用于抑制二次渐变背景并清理导航容器实底。
private struct NativeIsSheetPresentationKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// 当前视图是否位于模态弹窗容器中。
  var nativeIsSheetPresentation: Bool {
    get { self[NativeIsSheetPresentationKey.self] }
    set { self[NativeIsSheetPresentationKey.self] = newValue }
  }
}

/// 弹窗原生通透玻璃底面：完整保留系统原生 Sheet 弹性手势、分档吸附、拖拽指示条与同心圆角，
/// 彻底移除发灰的 `.ultraThinMaterial` 与 iOS 26 大面片深灰雾底，
/// 直接以半透明主界面同源流光渐变 + 极轻透色光泽与玻璃高光边呈现与主界面一致的通透质感。
@MainActor
private struct NativeSheetGlassBackdrop: View {
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  var body: some View {
    let isLight = colorScheme == .light
    ZStack {
      // 主界面同源流光渐变以高保真透色铺底：既保留背后画面的通透层次，又绝不发灰发黑。
      CinematicAmbientGradient()
        .opacity(isLight ? 0.84 : 0.88)

      // 纯净中性白色镜面玻璃提亮层，不叠加彩色颜料雾，保持清澈玻璃通透感。
      LinearGradient(
        colors: isLight
          ? [Color.white.opacity(0.26), .clear, appearance.accentColor.opacity(0.05)]
          : [
            Color.white.opacity(0.072),
            Color.white.opacity(0.024),
            Color.white.opacity(0.042),
          ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      // iOS 26 原生同心圆角细高光边，突出通透玻璃器皿边界而不产生灰雾遮罩。
      if #available(iOS 26, *) {
        ConcentricRectangle()
          .stroke(
            LinearGradient(
              colors: isLight
                ? [
                  .white.opacity(0.85), .black.opacity(0.06), appearance.accentColor.opacity(0.16),
                ]
                : [.white.opacity(0.28), .white.opacity(0.08), .white.opacity(0.14)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            ),
            lineWidth: 1.2
          )
      }
    }
    .ignoresSafeArea()
    .preferredColorScheme(appearance.preferredColorScheme)
  }
}

/// 原生透明玻璃弹窗修饰器：移除二次渐变叠加，统一以原生液态玻璃底面透出主页面背景层次。
@MainActor
struct NativeGlassSheetModifier: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ViewBuilder
  func body(content: Content) -> some View {
    let themed =
      content
      .environment(\.nativeIsSheetPresentation, true)
      .nativeAppearanceRoot()
    if reduceTransparency {
      themed
    } else if #available(iOS 16.4, *) {
      themed.presentationBackground {
        NativeSheetGlassBackdrop()
      }
    } else {
      themed
    }
  }
}

extension View {
  /// 为原生弹窗应用系统通透玻璃底面，并自动抑制内部 `CinematicBackground` 重复渲染渐变背景。
  func nativeGlassSheet() -> some View {
    modifier(NativeGlassSheetModifier())
  }

  /// 多选菜单项点选后保持菜单展开，便于连续勾选多项；iOS 16.4 以下系统无对应能力，沿用点选即收起。
  @ViewBuilder
  func nativeKeepsMenuOpen() -> some View {
    if #available(iOS 16.4, *) {
      menuActionDismissBehavior(.disabled)
    } else {
      self
    }
  }
}

/// 跨系统版本顶部导航栏模糊修饰器：iOS 26+ 保持全透液态玻璃与软边过渡；旧系统首屏顶边全透，向上滚动离顶后自动启用超薄毛玻璃覆盖状态栏与标题栏。
@MainActor
struct NativeTopNavigationBarModifier: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26, *) {
      content.toolbarBackground(.hidden, for: .navigationBar)
    } else if reduceTransparency {
      content.toolbarBackground(.visible, for: .navigationBar)
    } else {
      content
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.automatic, for: .navigationBar)
    }
  }
}

/// 全幅海报详情页顶部导航栏修饰器：iOS 26+ 保持全透液态玻璃；旧系统在首屏海报区隐藏底色，上滚越过阈值后平滑显示毛玻璃导航栏与标题。
@MainActor
struct NativeHeroNavigationBarModifier: ViewModifier {
  let scrollProgress: CGFloat
  let scrolledTitle: String
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ViewBuilder
  func body(content: Content) -> some View {
    let showBar = scrollProgress > 0.52
    let activeBarScheme: ColorScheme = showBar ? colorScheme : .dark
    if #available(iOS 26, *) {
      content
        .navigationTitle("")
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(activeBarScheme, for: .navigationBar)
    } else {
      let showTitle = scrollProgress > 0.62
      if reduceTransparency {
        content
          .navigationTitle(showTitle ? scrolledTitle : "")
          .toolbarBackground(showBar ? .visible : .hidden, for: .navigationBar)
          .toolbarColorScheme(activeBarScheme, for: .navigationBar)
      } else {
        content
          .navigationTitle(showTitle ? scrolledTitle : "")
          .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
          .toolbarBackground(showBar ? .visible : .hidden, for: .navigationBar)
          .toolbarColorScheme(activeBarScheme, for: .navigationBar)
      }
    }
  }
}

/// 为海报/封面卡片绑定 iOS 18+ 系统原生缩放转场源锚点（匹配系统相册式卡片放大与收起动效）。
/// 在 iOS 18 以下或开启“减弱动态效果”时自动退回默认导航转场。
@MainActor
private struct NativeMediaZoomSourceModifier<ID: Hashable>: ViewModifier {
  let id: ID?
  let namespace: Namespace.ID?
  let cornerRadius: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18.0, *), !reduceMotion, let id, let namespace {
      content.matchedTransitionSource(id: id, in: namespace) { source in
        source.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      }
    } else {
      content
    }
  }
}

/// 为媒体与媒体库详情页启用 iOS 18+ 系统原生缩放转场：
/// 打开时由海报卡片平滑放大至全屏，快速下滑、边缘右滑或双指合并时交互式缩小回原海报卡片。
@MainActor
private struct NativeMediaZoomDestinationModifier<ID: Hashable>: ViewModifier {
  let sourceID: ID?
  let namespace: Namespace.ID?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18.0, *), !reduceMotion, let sourceID, let namespace {
      content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
    } else {
      content
    }
  }
}

extension View {
  /// 为普通滚动页配置跨版本自适应顶部导航栏（首屏全透，iOS 26 以下上滚自动浮现毛玻璃）。
  func nativeTopNavigationBar() -> some View {
    modifier(NativeTopNavigationBarModifier())
  }

  /// 为全幅海报详情页配置按滚动进度平滑激活的顶部导航栏与内联标题。
  func nativeHeroNavigationBar(scrollProgress: CGFloat, scrolledTitle: String) -> some View {
    modifier(
      NativeHeroNavigationBarModifier(
        scrollProgress: scrollProgress, scrolledTitle: scrolledTitle))
  }

  /// 将当前海报/封面视图注册为 iOS 18+ 原生缩放转场源卡片。
  func nativeMediaZoomSource<ID: Hashable>(
    id: ID?,
    in namespace: Namespace.ID?,
    cornerRadius: CGFloat = 13
  ) -> some View {
    modifier(
      NativeMediaZoomSourceModifier(id: id, namespace: namespace, cornerRadius: cornerRadius))
  }

  /// 为当前详情页绑定对应的 iOS 18+ 原生缩放转场源标识。
  func nativeMediaZoomDestination<ID: Hashable>(
    sourceID: ID?,
    in namespace: Namespace.ID?
  ) -> some View {
    modifier(NativeMediaZoomDestinationModifier(sourceID: sourceID, namespace: namespace))
  }
}

/// Cinematic 单一视觉体系的基础常量；不读取旧版主题、主色或壁纸偏好。
@MainActor
enum CinematicStyle {
  static let margin: CGFloat = GeneratedDesignTokens.Metrics.marginCompact
  static let radius: CGFloat = GeneratedDesignTokens.Metrics.panelCornerRadius
  static let background = GeneratedDesignTokens.Semantic.fallbackBackground
  static let solidSurface = GeneratedDesignTokens.Semantic.solidSurface
  static let separator = GeneratedDesignTokens.Semantic.divider
}

/// 动态壁纸的前台活跃态与低电量模式观察器：
/// 应用由 UIKit `UIWindowSceneDelegate` + `UIHostingController` 承载，SwiftUI `@Environment(\.scenePhase)`
/// 不保证同步为 `.active`，且 `ProcessInfo.isLowPowerModeEnabled` 变化不会自动触发视图刷新；
/// 此观察器统一监听系统场景与低电量通知，保证前台稳定流动、退后台或低电量时立即静止零耗电。
@MainActor
private final class CinematicAmbientLifecycle: ObservableObject {
  static let shared = CinematicAmbientLifecycle()

  @Published private(set) var isForegroundActive: Bool
  @Published private(set) var isLowPowerModeEnabled: Bool

  /// 所有流光背景实例共享的连续相位时钟，保证退后台冻结、回前台无缝衔接且多页面相位一致。
  private var phaseClock: CinematicAmbientPhaseClock
  private var cancellables: Set<AnyCancellable> = []

  /// 当前共享相位时钟是否处于运行推进状态。
  var isClockRunning: Bool {
    phaseClock.isRunning
  }

  /// 当前冻结相位（暂停态用于静态渲染，避免归零跳变）。
  var frozenPhase: TimeInterval {
    phaseClock.accumulatedPhase
  }

  /// 查询指定时间点对应的连续动画相位（秒）。
  func phase(at date: Date) -> TimeInterval {
    phaseClock.phase(at: date)
  }

  private init() {
    let active = Self.detectForegroundActive(excluding: nil)
    let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    let animateEnabled = NativeAppearanceStore.shared.animateBackground
    isForegroundActive = active
    isLowPowerModeEnabled = lowPower
    let shouldRun = active && !lowPower && animateEnabled
    phaseClock = CinematicAmbientPhaseClock(
      initialPhase: 0,
      runningSince: shouldRun ? Date() : nil
    )
    let center = NotificationCenter.default

    center.publisher(for: UIScene.didActivateNotification)
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        self?.setForegroundActive(true)
      }
      .store(in: &cancellables)

    center.publisher(for: UIApplication.didBecomeActiveNotification)
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        self?.setForegroundActive(true)
      }
      .store(in: &cancellables)

    center.publisher(for: UIScene.willDeactivateNotification)
      .receive(on: RunLoop.main)
      .sink { [weak self] notification in
        let leaving = notification.object as? UIScene
        self?.setForegroundActive(Self.detectForegroundActive(excluding: leaving))
      }
      .store(in: &cancellables)

    center.publisher(for: UIScene.didEnterBackgroundNotification)
      .receive(on: RunLoop.main)
      .sink { [weak self] notification in
        let leaving = notification.object as? UIScene
        self?.setForegroundActive(Self.detectForegroundActive(excluding: leaving))
      }
      .store(in: &cancellables)

    center.publisher(for: UIApplication.willResignActiveNotification)
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        self?.setForegroundActive(false)
      }
      .store(in: &cancellables)

    center.publisher(for: UIApplication.didEnterBackgroundNotification)
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        self?.setForegroundActive(false)
      }
      .store(in: &cancellables)

    center.publisher(for: .NSProcessInfoPowerStateDidChange)
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        self?.refreshPowerState()
      }
      .store(in: &cancellables)

    NativeAppearanceStore.shared.$animateBackground
      .receive(on: RunLoop.main)
      .sink { [weak self] enabled in
        self?.syncClock(animateEnabled: enabled)
      }
      .store(in: &cancellables)
  }

  /// 视图挂载时核对一次前台与低电量状态，兜底冷启动早期尚未收到激活通知的窗口。
  func refresh() {
    setForegroundActive(Self.detectForegroundActive(excluding: nil))
    refreshPowerState()
    syncClock()
  }

  private func setForegroundActive(_ active: Bool) {
    let changed = isForegroundActive != active
    if changed {
      isForegroundActive = active
    }
    syncClock()
  }

  private func refreshPowerState() {
    let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    if isLowPowerModeEnabled != lowPower {
      isLowPowerModeEnabled = lowPower
    }
    syncClock()
  }

  private func syncClock(animateEnabled: Bool? = nil) {
    let enabled = animateEnabled ?? NativeAppearanceStore.shared.animateBackground
    let shouldRun = isForegroundActive && !isLowPowerModeEnabled && enabled
    phaseClock.setRunning(shouldRun, at: Date())
  }

  private static func detectForegroundActive(excluding scene: UIScene?) -> Bool {
    let activeSceneExists = UIApplication.shared.connectedScenes.contains { candidate in
      if let scene, candidate === scene { return false }
      return candidate.activationState == .foregroundActive
    }
    if activeSceneExists { return true }
    if scene != nil { return false }
    return UIApplication.shared.applicationState == .active
  }
}

/// 同色系动态流光渐变背景：严格围绕用户当前所选渐变色板缓慢穿梭流动（iOS 18+ 使用 GPU 加速 `MeshGradient`，
/// 旧版使用动态多段渐变与柔和漂移光晕），在减弱动态效果、低电量模式、后台态、OLED 纯黑或关闭开关时自动静止，零额外耗电且不偏离设定色调。
@MainActor
struct CinematicAmbientGradient: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @ObservedObject private var lifecycle = CinematicAmbientLifecycle.shared
  @State private var localFrozenPhase: TimeInterval?

  /// 仅在前台活跃、启用动态背景、未开启减弱动态、非纯黑模式与非低电量模式下缓慢流动。
  private var isPaused: Bool {
    CinematicAmbientMotion.shouldPause(
      animateBackground: appearance.animateBackground,
      reduceMotion: reduceMotion,
      isForegroundActive: lifecycle.isForegroundActive,
      isDarkPureBlack: colorScheme == .dark && appearance.pureBlackDark,
      isLowPowerModeEnabled: lifecycle.isLowPowerModeEnabled
    )
  }

  var body: some View {
    Group {
      if colorScheme == .dark && appearance.pureBlackDark {
        Color.black
      } else if isPaused {
        // 静态状态不创建动画时钟，并保留停驻前的连续相位，避免退后台或切换开关时跳回起点。
        let staticPhase =
          lifecycle.isClockRunning
          ? (localFrozenPhase ?? lifecycle.frozenPhase)
          : lifecycle.frozenPhase
        gradientView(at: staticPhase)
      } else {
        TimelineView(
          .animation(minimumInterval: 1.0 / CinematicAmbientMotion.preferredFramesPerSecond)
        ) { timeline in
          gradientView(at: lifecycle.phase(at: timeline.date))
        }
      }
    }
    .onAppear {
      lifecycle.refresh()
      if isPaused && lifecycle.isClockRunning {
        localFrozenPhase = lifecycle.phase(at: Date())
      }
    }
    .onChange(of: isPaused) { paused in
      if paused {
        localFrozenPhase = lifecycle.phase(at: Date())
      } else {
        localFrozenPhase = nil
      }
    }
  }

  /// 按当前相位绘制 3×3 网格流光或温和线性流光，所有色点严格由当前主题色板与克制强调微光推导。
  @ViewBuilder
  private func gradientView(at phase: TimeInterval) -> some View {
    let isLight = colorScheme == .light
    let traits = UITraitCollection(userInterfaceStyle: isLight ? .light : .dark)
    let rgbPalette = appearance.backgroundPalette(for: colorScheme).map {
      Self.ambientRGB(from: $0, traits: traits)
    }
    let accentRGB = Self.ambientRGB(from: appearance.accentColor, traits: traits)

    if #available(iOS 18.0, *) {
      let points = CinematicAmbientMotion.meshPoints(at: phase).map {
        SIMD2<Float>(Float($0.x), Float($0.y))
      }
      let colors = CinematicAmbientMotion.meshColors(
        palette: rgbPalette,
        accent: accentRGB,
        isLight: isLight,
        phase: phase
      ).map { Color(red: $0.red, green: $0.green, blue: $0.blue) }

      MeshGradient(
        width: 3,
        height: 3,
        points: points,
        colors: colors,
        smoothsColors: true
      )
    } else {
      let endpoints = CinematicAmbientMotion.linearEndpoints(at: phase)
      let flowColors = CinematicAmbientMotion.linearColors(
        palette: rgbPalette,
        accent: accentRGB,
        isLight: isLight,
        phase: phase
      ).map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
      let stops: [Gradient.Stop] = [
        .init(color: flowColors[0], location: 0.0),
        .init(color: flowColors[1], location: 0.34),
        .init(color: flowColors[2], location: 0.68),
        .init(color: flowColors[3], location: 1.0),
      ]
      let mesh = CinematicAmbientMotion.meshPoints(at: phase)
      let glowCenter = UnitPoint(x: mesh[4].x, y: mesh[4].y)

      ZStack {
        LinearGradient(
          stops: stops,
          startPoint: UnitPoint(x: endpoints.start.x, y: endpoints.start.y),
          endPoint: UnitPoint(x: endpoints.end.x, y: endpoints.end.y)
        )
        RadialGradient(
          colors: [
            flowColors[1].opacity(isLight ? 0.34 : 0.42),
            .clear,
          ],
          center: glowCenter,
          startRadius: 20,
          endRadius: 360
        )
      }
    }
  }

  /// 将 SwiftUI `Color` 解析为当前深/浅色特征下的 sRGB 分量，供纯数学流光谐波计算使用。
  private static func ambientRGB(from color: Color, traits: UITraitCollection) -> AmbientRGBColor {
    let resolved = UIColor(color).resolvedColor(with: traits)
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    if resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
      return AmbientRGBColor(red: Double(red), green: Double(green), blue: Double(blue))
    }
    var white: CGFloat = 0
    if resolved.getWhite(&white, alpha: &alpha) {
      return AmbientRGBColor(red: Double(white), green: Double(white), blue: Double(white))
    }
    return AmbientRGBColor(red: 0.22, green: 0.16, blue: 0.20)
  }
}

/// 所有原生页面共用连续背景渐变，随用户选择的深/浅色主题与背景过渡配色缓慢微弱流动；在模态弹窗中自动透明并透出原生玻璃底面。
@MainActor
struct CinematicBackground: View {
  @Environment(\.nativeIsSheetPresentation) private var isSheetPresentation

  /// 弹窗内仅清理导航容器实底而不二次叠渐变；主页面渲染同色系缓慢动态流光背景。
  @ViewBuilder
  var body: some View {
    if isSheetPresentation {
      if #available(iOS 18.0, *) {
        Color.clear
          .allowsHitTesting(false)
          .containerBackground(.clear, for: .navigation)
      } else {
        Color.clear.allowsHitTesting(false)
      }
    } else {
      CinematicAmbientGradient()
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
  }
}

/// 面板视觉层级：`.glass` 用于主角卡片（身份卡、勋章展柜、总览卡），`.subtle` 用于高密度列表项与工具磁贴以减弱重复线框感。
enum CinematicPanelStyle: Sendable {
  case glass
  case subtle
}

/// 海报主色提取器：从海报/剧照下半部极速采样并调和为深邃丝绒电影底色，使详情页与发现页融底自然呼应画面情绪。
@MainActor
enum NativePosterToneExtractor {
  private static let cache = NSCache<NSString, UIColor>()

  /// 提取图片下半部的深邃电影融底色（高饱和微调 + 深暗明度），保障前景白色标题对比度始终充裕。
  static func velvetFadeColor(for image: UIImage, cacheKey: String) -> Color {
    let nsKey = cacheKey as NSString
    if let cached = cache.object(forKey: nsKey) {
      return Color(uiColor: cached)
    }
    let extracted = computeVelvetColor(from: image)
    cache.setObject(extracted, forKey: nsKey)
    return Color(uiColor: extracted)
  }

  private static func computeVelvetColor(from image: UIImage) -> UIColor {
    let fallback = UIColor(red: 14 / 255, green: 16 / 255, blue: 24 / 255, alpha: 1)
    guard let cgImage = image.cgImage else { return fallback }
    let width = 8
    let height = 4
    let cropY = Int(Double(cgImage.height) * 0.52)
    let cropHeight = max(cgImage.height - cropY, 1)
    let cropRect = CGRect(x: 0, y: cropY, width: cgImage.width, height: cropHeight)
    let sampleSource = cgImage.cropping(to: cropRect) ?? cgImage

    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard
      let ctx = CGContext(
        data: &bytes,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else { return fallback }
    ctx.interpolationQuality = .low
    ctx.draw(sampleSource, in: CGRect(x: 0, y: 0, width: width, height: height))

    var totalR: CGFloat = 0
    var totalG: CGFloat = 0
    var totalB: CGFloat = 0
    var totalWeight: CGFloat = 0
    for idx in 0..<(width * height) {
      let base = idx * 4
      let r = CGFloat(bytes[base]) / 255.0
      let g = CGFloat(bytes[base + 1]) / 255.0
      let b = CGFloat(bytes[base + 2]) / 255.0
      let maxC = max(r, max(g, b))
      let minC = min(r, min(g, b))
      let sat = maxC > 0.001 ? (maxC - minC) / maxC : 0
      // 偏向采集有色相倾向的中景像素，避免纯黑或过曝高光主导色调。
      let weight = 0.35 + sat * 1.15
      totalR += r * weight
      totalG += g * weight
      totalB += b * weight
      totalWeight += weight
    }
    guard totalWeight > 0 else { return fallback }
    let avgColor = UIColor(
      red: totalR / totalWeight,
      green: totalG / totalWeight,
      blue: totalB / totalWeight,
      alpha: 1
    )
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 1
    guard avgColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return fallback }
    let velvetSat = min(max(s * 0.72, 0.14), 0.46)
    let velvetBright = min(max(b * 0.24, 0.065), 0.115)
    return UIColor(hue: h, saturation: velvetSat, brightness: velvetBright, alpha: 1)
  }
}

/// Cinematic 透明玻璃分组；在深色下透出渐变底色，在浅色下呈现通透磨砂白玻璃层次。
@MainActor
struct CinematicPanel<Content: View>: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  private let padding: CGFloat
  private let cornerRadius: CGFloat
  private let style: CinematicPanelStyle
  private let showsShadow: Bool
  private let content: Content

  /// 统一边距、圆角与视觉层级，同时允许表单行使用零内边距或禁用阴影避免在 Form 单元格内被裁切。
  init(
    padding: CGFloat = 18,
    cornerRadius: CGFloat = CinematicStyle.radius,
    style: CinematicPanelStyle = .glass,
    showsShadow: Bool = true,
    @ViewBuilder content: () -> Content
  ) {
    self.padding = padding
    self.cornerRadius = cornerRadius
    self.style = style
    self.showsShadow = showsShadow
    self.content = content()
  }

  /// 降低透明度时换为同色系实底，浅色与深色自动匹配边框高光与投影深度。
  var body: some View {
    let isLight = colorScheme == .light
    let isSubtle = style == .subtle
    let borderColors: [Color] =
      isLight
      ? [
        .white.opacity(isSubtle ? 0.65 : 0.85),
        .black.opacity(contrast == .increased ? 0.20 : (isSubtle ? 0.055 : 0.08)),
        appearance.accentColor.opacity(isSubtle ? 0.08 : 0.16),
      ]
      : [
        .white.opacity(contrast == .increased ? 0.40 : (isSubtle ? 0.085 : 0.145)),
        .white.opacity(contrast == .increased ? 0.24 : (isSubtle ? 0.032 : 0.055)),
        .white.opacity(contrast == .increased ? 0.32 : (isSubtle ? 0.055 : 0.095)),
      ]
    content
      .padding(padding)
      .petCardEdge()
      .clipShape(shape)
      .modifier(
        CinematicPanelSurface(
          reduceTransparency: reduceTransparency,
          contrast: contrast,
          colorScheme: colorScheme,
          accentColor: appearance.accentColor,
          pureBlackDark: appearance.pureBlackDark,
          cornerRadius: cornerRadius,
          style: style,
          showsShadow: showsShadow && !isSubtle
        )
      )
      .overlay(
        shape.strokeBorder(
          LinearGradient(colors: borderColors, startPoint: .topLeading, endPoint: .bottomTrailing),
          lineWidth: contrast == .increased ? 1 : (isSubtle ? 0.55 : 0.72)
        ).allowsHitTesting(false)
      )
  }

  /// 相关卡片、表单与状态面板采用连续圆角，并允许按同心规则指定外圆角。
  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
  }
}

/// 正文以轻系统材质和主题强调色染色透出底色；支持深色暗透玻璃、OLED 纯黑轻层叠与浅色磨砂白玻璃。
/// 投影只挂在背景里的单个填充形状上，而不是整张卡片内容上，避免滚动时逐帧离屏合成整棵子树。
@MainActor
private struct CinematicPanelSurface: ViewModifier {
  let reduceTransparency: Bool
  let contrast: ColorSchemeContrast
  let colorScheme: ColorScheme
  let accentColor: Color
  let pureBlackDark: Bool
  let cornerRadius: CGFloat
  let style: CinematicPanelStyle
  let showsShadow: Bool

  @ViewBuilder
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let isLight = colorScheme == .light
    let increased = contrast == .increased
    let isSubtle = style == .subtle
    let shadowRadius: CGFloat = showsShadow ? (isLight ? 8 : 10) : 0
    let shadowY: CGFloat = showsShadow ? (isLight ? 3 : 5) : 0
    if reduceTransparency {
      // 实底卡片本身不透明，投影颜色沿用原值。
      content.background {
        shape
          .fill(
            isLight
              ? Color(red: 0.97, green: 0.97, blue: 0.99)
              : (pureBlackDark
                ? Color(red: 0.08, green: 0.09, blue: 0.12) : CinematicStyle.solidSurface)
          )
          .shadow(
            color: shadowColor(isLight ? 0.055 : 0.08), radius: shadowRadius, y: shadowY)
      }
    } else if isLight {
      // 投影由半透明白色填充层投射，强度随投射层不透明度衰减；
      // 颜色不透明度按改动前后截图实测校准，使投影深浅与原先整卡投影一致。
      content.background {
        ZStack {
          shape.fill(.ultraThinMaterial).opacity(increased ? 0.92 : (isSubtle ? 0.64 : 0.76))
          shape.fill(Color.white.opacity(increased ? 0.78 : (isSubtle ? 0.48 : 0.56)))
            .shadow(
              color: shadowColor(increased ? 0.085 : 0.13), radius: shadowRadius, y: shadowY)
          if !isSubtle {
            shape.fill(
              LinearGradient(
                colors: [accentColor.opacity(0.05), .clear, accentColor.opacity(0.03)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
          }
        }
      }
    } else if pureBlackDark {
      // OLED 纯黑画布下采用深石墨微浮表面，保持层级清晰且零发灰雾感。
      content.background {
        shape.fill(
          Color(red: 0.075, green: 0.082, blue: 0.105)
            .opacity(increased ? 0.96 : (isSubtle ? 0.78 : 0.90))
        )
      }
    } else {
      // 深色采用纯净中性白色镜面玻璃提亮，彻底移除重色颜料染色与浓重黑影，使底层渐变清澈透出并呈现轻盈玻璃边界。
      content.background {
        ZStack {
          shape.fill(Color.white.opacity(increased ? 0.095 : (isSubtle ? 0.036 : 0.048)))
          shape.fill(
            LinearGradient(
              stops: [
                .init(
                  color: .white.opacity(increased ? 0.038 : (isSubtle ? 0.012 : 0.022)),
                  location: 0),
                .init(color: .white.opacity(0.004), location: 0.48),
                .init(
                  color: .white.opacity(increased ? 0.020 : (isSubtle ? 0.006 : 0.010)),
                  location: 1),
              ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
          .shadow(color: shadowColor(0.04), radius: showsShadow ? 5 : 0, y: showsShadow ? 2 : 0)
        }
      }
    }
  }

  /// 关闭投影时返回透明色，保持与原 `showsShadow` 语义一致。
  private func shadowColor(_ opacity: Double) -> Color {
    showsShadow ? .black.opacity(opacity) : .clear
  }
}

/// 成组悬浮交互共享原生玻璃容器；iOS 16–25 保留相同布局与系统材质降级。
@MainActor
struct CinematicGlassGroup<Content: View>: View {
  private let content: Content

  /// 调用方只提供真正的导航或动作控件，不把不可交互内容标成交互玻璃。
  init(@ViewBuilder content: () -> Content) { self.content = content() }

  /// 可用性隔离使 App 的最低系统保持 iOS 16。
  var body: some View {
    if #available(iOS 26, *) {
      GlassEffectContainer(spacing: 16) { content }
    } else {
      content
    }
  }
}

/// 圆形原生悬浮动作；效果位于尺寸/外观修饰之后并且仅应用于真实按钮。
@MainActor
struct CinematicCircleButton: View {
  let title: String
  let symbol: String
  let action: () -> Void
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  /// 复用系统玻璃按钮，旧系统使用受支持的材质，而非手写模糊滤镜。
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
        .frame(width: 46, height: 46)
    }
    .buttonStyle(.plain)
    .foregroundStyle(.primary)
    .modifier(CinematicInteractiveGlass(reduceTransparency: reduceTransparency))
    .accessibilityLabel(title)
  }
}

/// 私有修饰器统一玻璃可用性与降级，不向静态卡片添加触摸变形效果。
@MainActor
private struct CinematicInteractiveGlass: ViewModifier {
  let reduceTransparency: Bool
  @Environment(\.colorScheme) private var colorScheme

  /// 布局已由按钮定义，最后再附着玻璃以匹配指定技能的修饰器顺序。
  @ViewBuilder
  func body(content: Content) -> some View {
    if reduceTransparency {
      content.background(
        colorScheme == .light ? Color.white : CinematicStyle.solidSurface, in: Circle())
    } else if #available(iOS 26, *) {
      content.glassEffect(.regular.interactive(), in: .circle)
    } else {
      content.background(.ultraThinMaterial, in: Circle())
        .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.7))
    }
  }
}

/// 主要动作保持清楚的胶囊层级，使用原生玻璃突出按钮及早期系统回退。
@MainActor
struct CinematicPrimaryAction: View {
  let title: String
  let symbol: String
  let action: () -> Void
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  /// 按钮本身保留原生语义和动态字体，深色白底深墨字、浅色主题强调色底自动派生高对比前景色。
  var body: some View {
    let buttonTint: Color = colorScheme == .light ? appearance.accentColor : .white
    let enabledForeground = NativeTheme.onAccentForeground(
      for: buttonTint, colorScheme: colorScheme)
    let labelColor: Color =
      isEnabled ? enabledForeground : Color.primary.opacity(0.55)
    if #available(iOS 26, *), !reduceTransparency {
      button.buttonStyle(.glassProminent).tint(buttonTint)
        .foregroundStyle(labelColor)
    } else {
      button.buttonStyle(.borderedProminent).tint(buttonTint)
        .foregroundStyle(labelColor)
    }
  }

  /// 最小触控高度与文字大小独立，辅助功能字号下允许按钮自然增高。
  private var button: some View {
    Button(action: action) {
      Label(title, systemImage: symbol).font(.body.weight(.semibold))
        .frame(maxWidth: .infinity, minHeight: 40).padding(.vertical, 4)
    }.buttonBorderShape(.capsule)
  }
}

/// 高透液态玻璃弹层与悬浮输入容器表面：iOS 26+ 使用原生 `.glassEffect(.regular.interactive())`，旧系统回退高透毛玻璃加镜面描边。
@MainActor
struct NativeLiquidGlassPopoverSurface: ViewModifier {
  let cornerRadius: CGFloat
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorScheme) private var colorScheme

  @ViewBuilder
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    if reduceTransparency {
      content
        .background(
          colorScheme == .light ? Color.white : CinematicStyle.solidSurface, in: shape
        )
        .overlay {
          shape.strokeBorder(
            colorScheme == .light ? Color.black.opacity(0.12) : Color.white.opacity(0.20),
            lineWidth: 0.7)
        }
        .shadow(
          color: colorScheme == .light ? .black.opacity(0.12) : .black.opacity(0.32),
          radius: 14, y: 8)
    } else if #available(iOS 26, *) {
      content
        .glassEffect(.regular.interactive(), in: shape)
        .shadow(
          color: colorScheme == .light ? .black.opacity(0.08) : .black.opacity(0.24),
          radius: 14, y: 8)
    } else {
      content
        .background {
          shape
            .fill(.ultraThinMaterial)
            .overlay {
              shape.fill(
                LinearGradient(
                  colors: [
                    Color.white.opacity(colorScheme == .light ? 0.42 : 0.14),
                    Color.white.opacity(colorScheme == .light ? 0.18 : 0.04),
                  ],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                ))
            }
            .overlay {
              shape.strokeBorder(
                LinearGradient(
                  colors: [
                    Color.white.opacity(colorScheme == .light ? 0.65 : 0.34),
                    Color.white.opacity(colorScheme == .light ? 0.18 : 0.08),
                  ],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                ),
                lineWidth: 0.8)
            }
        }
        .shadow(
          color: colorScheme == .light ? .black.opacity(0.12) : .black.opacity(0.32),
          radius: 14, y: 8)
    }
  }
}

// MARK: - 全局占位骨架屏（Skeleton）加载过渡体系

/// 轻量呼吸动效修饰符：单层统一驱动整个骨架屏区块的明暗过渡，自动尊重系统「减弱动态效果」设置。
@MainActor
struct NativeSkeletonShimmerModifier: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pulsing = false

  func body(content: Content) -> some View {
    content
      .opacity(reduceMotion ? 0.84 : (pulsing ? 0.50 : 1.0))
      .onAppear {
        guard !reduceMotion, !pulsing else { return }
        withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
          pulsing = true
        }
      }
      .accessibilityHidden(true)
  }
}

extension View {
  /// 为骨架屏容器附加统一的柔和呼吸占位动效。
  func nativeSkeletonShimmer() -> some View {
    modifier(NativeSkeletonShimmerModifier())
  }
}

/// 轻透平面玻璃占位骨架色块：不叠加立体凸起边框，仅以中性轻透微光透出背景色。
@MainActor
struct NativeSkeletonBlock: View {
  var width: CGFloat? = nil
  var height: CGFloat
  var cornerRadius: CGFloat = 8
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let isLight = colorScheme == .light
    let isGlassTile = height >= 36 && cornerRadius > 0
    Group {
      if isGlassTile {
        shape
          .fill(
            LinearGradient(
              colors: isLight
                ? [Color.white.opacity(0.36), Color.white.opacity(0.14), Color.white.opacity(0.24)]
                : [
                  Color.white.opacity(0.085), Color.white.opacity(0.025),
                  Color.white.opacity(0.048),
                ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
          .overlay {
            shape.strokeBorder(
              isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.10),
              lineWidth: 0.5
            )
          }
      } else {
        shape
          .fill(
            LinearGradient(
              colors: isLight
                ? [Color.black.opacity(0.075), Color.black.opacity(0.045)]
                : [Color.white.opacity(0.10), Color.white.opacity(0.055)],
              startPoint: .leading,
              endPoint: .trailing
            )
          )
      }
    }
    .frame(width: width, height: height)
    .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    .accessibilityHidden(true)
  }
}

/// 全幅首屏沉浸式主视觉占位背景：铺满安全区并与详情页/发现页真实头图共用相同的底部融底渐变过渡。
@MainActor
struct NativeHeroBackdropSkeletonView: View {
  let width: CGFloat
  let height: CGFloat
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  var body: some View {
    let isLight = colorScheme == .light
    let fadeBase =
      isLight
      ? NativeTheme.topVeilColor(for: .light, appearance: appearance)
      : Color(red: 10 / 255, green: 10 / 255, blue: 22 / 255)
    ZStack(alignment: .bottom) {
      LinearGradient(
        colors: isLight
          ? [
            Color.white.opacity(0.42),
            appearance.accentColor.opacity(0.08),
            Color.white.opacity(0.18),
          ]
          : [
            Color.white.opacity(0.095),
            appearance.accentColor.opacity(0.10),
            Color.white.opacity(0.03),
          ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .frame(width: width, height: height)

      LinearGradient(
        stops: isLight
          ? [
            .init(color: .clear, location: 0.44),
            .init(color: fadeBase.opacity(0.46), location: 0.66),
            .init(color: fadeBase.opacity(0.90), location: 0.85),
            .init(color: fadeBase, location: 1),
          ]
          : [
            .init(color: .clear, location: 0.44),
            .init(color: fadeBase.opacity(0.40), location: 0.66),
            .init(color: fadeBase.opacity(0.86), location: 0.86),
            .init(color: fadeBase, location: 1),
          ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(width: width, height: height)
    }
    .mask(alignment: .top) {
      LinearGradient(
        stops: [
          .init(color: .white, location: 0),
          .init(color: .white, location: 0.56),
          .init(color: .white.opacity(0.86), location: 0.72),
          .init(color: .white.opacity(0.38), location: 0.86),
          .init(color: .clear, location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(height: height)
    }
    .nativeSkeletonShimmer()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// 发现页占位骨架布局：1:1 对齐居中主视觉标题/简介/评分微标/轮播圆点、8 张居中字幕 2:3 海报横栏与 5 张 16:9 横幅横栏。
@MainActor
struct NativeDiscoverSkeletonView: View {
  var heroHeight: CGFloat = 460
  var posterWidth: CGFloat = 112
  var cardWidth: CGFloat = 238
  var horizontalMargin: CGFloat = CinematicStyle.margin
  var isCompactLandscape: Bool = false
  var rendersHeroBackdrop: Bool = true
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let isLight = colorScheme == .light
    VStack(alignment: .leading, spacing: isCompactLandscape ? 16 : 24) {
      ZStack(alignment: .bottom) {
        if rendersHeroBackdrop {
          LinearGradient(
            colors: isLight
              ? [Color.white.opacity(0.28), Color.white.opacity(0.10), .clear]
              : [Color.white.opacity(0.08), Color.white.opacity(0.025), .clear],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: heroHeight)
          .frame(maxWidth: .infinity)
        } else {
          Color.clear
            .frame(height: heroHeight)
            .frame(maxWidth: .infinity)
        }

        VStack(alignment: .center, spacing: isCompactLandscape ? 5 : 8) {
          NativeSkeletonBlock(
            width: isCompactLandscape ? 180 : 220,
            height: isCompactLandscape ? 32 : 44,
            cornerRadius: 10
          )
          NativeSkeletonBlock(width: 164, height: 14, cornerRadius: 6)
          NativeSkeletonBlock(width: min(posterWidth * 2.35, 272), height: 12, cornerRadius: 5)
          if !isCompactLandscape {
            NativeSkeletonBlock(width: min(posterWidth * 1.85, 212), height: 12, cornerRadius: 5)
          }
          HStack(spacing: 12) {
            NativeSkeletonBlock(width: 86, height: 18, cornerRadius: 5)
            NativeSkeletonBlock(width: 62, height: 14, cornerRadius: 5)
          }
          .padding(.top, isCompactLandscape ? 0 : 2)

          HStack(spacing: 7) {
            ForEach(0..<5, id: \.self) { idx in
              Circle()
                .fill(
                  isLight
                    ? Color.primary.opacity(idx == 0 ? 0.42 : 0.16)
                    : Color.white.opacity(idx == 0 ? 0.52 : 0.20)
                )
                .frame(width: idx == 0 ? 6.5 : 5.5, height: idx == 0 ? 6.5 : 5.5)
            }
          }
          .padding(.top, 2)
        }
        .padding(.horizontal, CinematicStyle.margin + 4)
        .padding(.bottom, isCompactLandscape ? 6 : 12)
      }

      VStack(alignment: .leading, spacing: 26) {
        ForEach(0..<2, id: \.self) { _ in
          VStack(alignment: .leading, spacing: 12) {
            NativeSkeletonBlock(width: 112, height: 22, cornerRadius: 6)
              .padding(.horizontal, horizontalMargin)
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(alignment: .top, spacing: 11) {
                ForEach(0..<8, id: \.self) { _ in
                  VStack(alignment: .center, spacing: 6) {
                    NativeSkeletonBlock(
                      width: posterWidth, height: posterWidth * 1.5, cornerRadius: 13)
                    NativeSkeletonBlock(width: posterWidth * 0.78, height: 12, cornerRadius: 5)
                    NativeSkeletonBlock(width: posterWidth * 0.42, height: 10, cornerRadius: 5)
                  }
                  .frame(width: posterWidth)
                }
              }
              .padding(.horizontal, horizontalMargin)
            }
            .allowsHitTesting(false)
          }
        }

        VStack(alignment: .leading, spacing: 12) {
          NativeSkeletonBlock(width: 122, height: 22, cornerRadius: 6)
            .padding(.horizontal, horizontalMargin)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 13) {
              ForEach(0..<5, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 7) {
                  NativeSkeletonBlock(
                    width: cardWidth, height: cardWidth * 9.0 / 16.0, cornerRadius: 15)
                  NativeSkeletonBlock(width: cardWidth * 0.72, height: 13, cornerRadius: 5)
                  NativeSkeletonBlock(width: cardWidth * 0.46, height: 11, cornerRadius: 5)
                }
                .frame(width: cardWidth, alignment: .leading)
              }
            }
            .padding(.horizontal, horizontalMargin)
          }
          .allowsHitTesting(false)
        }
      }
    }
    .nativeSkeletonShimmer()
  }
}

/// 海报/方卡多列网格占位骨架：用于探索页、音乐榜单、合集详情、媒体库与订阅广场。
@MainActor
struct NativePosterGridSkeletonView: View {
  var columns: Int = 3
  var count: Int = 9
  var aspectRatio: CGFloat = 2.0 / 3.0
  var cornerRadius: CGFloat = 13
  var horizontalSpacing: CGFloat = 12
  var verticalSpacing: CGFloat = 16
  var centeredCaption: Bool = false
  var inPanel: Bool = false
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let gridColumns = Array(
      repeating: GridItem(.flexible(), spacing: horizontalSpacing, alignment: .top),
      count: max(columns, 1)
    )
    let effectiveVerticalSpacing: CGFloat = inPanel && verticalSpacing == 16 ? 14 : verticalSpacing
    LazyVGrid(columns: gridColumns, spacing: effectiveVerticalSpacing) {
      ForEach(0..<max(count, 1), id: \.self) { _ in
        if inPanel {
          CinematicPanel(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
              tileSurface
              NativeSkeletonBlock(height: 15, cornerRadius: 5)
              HStack(spacing: 6) {
                NativeSkeletonBlock(width: 68, height: 11, cornerRadius: 5)
                Spacer(minLength: 4)
                NativeSkeletonBlock(width: 34, height: 10, cornerRadius: 5)
              }
            }
          }
        } else if centeredCaption {
          VStack(alignment: .center, spacing: 6) {
            tileSurface
            NativeSkeletonBlock(width: 78, height: 12, cornerRadius: 5)
            NativeSkeletonBlock(width: 44, height: 10, cornerRadius: 5)
          }
          .frame(maxWidth: .infinity, alignment: .top)
        } else {
          VStack(alignment: .leading, spacing: 6) {
            tileSurface
            NativeSkeletonBlock(height: 12, cornerRadius: 5)
            NativeSkeletonBlock(width: 52, height: 10, cornerRadius: 5)
          }
          .frame(maxWidth: .infinity, alignment: .top)
        }
      }
    }
    .nativeSkeletonShimmer()
  }

  private var tileSurface: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let isLight = colorScheme == .light
    return Color.clear
      .aspectRatio(aspectRatio, contentMode: .fit)
      .background {
        shape
          .fill(
            LinearGradient(
              colors: isLight
                ? [
                  Color.white.opacity(0.36), Color.white.opacity(0.14),
                  Color.white.opacity(0.24),
                ]
                : [
                  Color.white.opacity(0.085), Color.white.opacity(0.025),
                  Color.white.opacity(0.048),
                ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
          .overlay {
            shape.strokeBorder(
              isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.10),
              lineWidth: 0.5
            )
          }
      }
  }
}

/// 影视详情页占位骨架布局：1:1 对齐底部居中头图信息区、双 48pt 胶囊操作栏、剧情简介、可选剧集分季、8 人演职员、7 张相似海报与作品资料卡。
@MainActor
struct NativeMediaDetailSkeletonView: View {
  var heroHeight: CGFloat = 520
  var horizontalMargin: CGFloat = CinematicStyle.margin
  var isCompactLandscape: Bool = false
  var isTelevision: Bool = false
  var seasonColumns: Int = 1
  var seedTitle: String? = nil
  var rendersHeroBackdrop: Bool = false
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let isLight = colorScheme == .light
    VStack(alignment: .leading, spacing: 0) {
      ZStack(alignment: .bottom) {
        if rendersHeroBackdrop {
          LinearGradient(
            colors: isLight
              ? [Color.white.opacity(0.26), Color.white.opacity(0.10), .clear]
              : [Color.white.opacity(0.075), Color.white.opacity(0.025), .clear],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: heroHeight)
          .frame(maxWidth: .infinity)
        }

        VStack(alignment: .center, spacing: isCompactLandscape ? 5 : 10) {
          Spacer(minLength: isCompactLandscape ? 44 : 0)
          if let seedTitle, !seedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(seedTitle)
              .font(isCompactLandscape ? .title2.weight(.bold) : .largeTitle.weight(.bold))
              .foregroundStyle(isLight ? Color.primary : Color.white)
              .multilineTextAlignment(.center)
              .lineLimit(2)
          } else {
            NativeSkeletonBlock(
              width: isCompactLandscape ? 180 : 220,
              height: isCompactLandscape ? 32 : 46,
              cornerRadius: 10
            )
          }
          NativeSkeletonBlock(width: 44, height: 16, cornerRadius: 4)
          NativeSkeletonBlock(width: 210, height: 13, cornerRadius: 5)
          NativeSkeletonBlock(width: 128, height: 12, cornerRadius: 5)
        }
        .padding(.horizontal, horizontalMargin)
        .padding(.bottom, isCompactLandscape ? 8 : 14)
        .frame(maxWidth: 1020, minHeight: heroHeight, alignment: .bottom)
        .frame(maxWidth: .infinity)
      }

      VStack(alignment: .leading, spacing: isCompactLandscape ? 16 : 24) {
        VStack(spacing: isCompactLandscape ? 8 : 10) {
          NativeSkeletonBlock(height: isCompactLandscape ? 44 : 50, cornerRadius: 25)
            .frame(maxWidth: 460)
          HStack(spacing: 22) {
            NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
            NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
            NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
          }
        }
        .frame(maxWidth: .infinity)

        VStack(alignment: .leading, spacing: 8) {
          NativeSkeletonBlock(width: 76, height: 16, cornerRadius: 5)
          NativeSkeletonBlock(height: 13, cornerRadius: 5)
          NativeSkeletonBlock(height: 13, cornerRadius: 5)
          NativeSkeletonBlock(width: 220, height: 13, cornerRadius: 5)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)

        if isTelevision {
          VStack(alignment: .leading, spacing: 14) {
            HStack {
              Text("剧集分季")
                .font(.title3.weight(.bold))
              Spacer()
              NativeSkeletonBlock(width: 48, height: 12, cornerRadius: 5)
            }
            let gridColumns = Array(
              repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
              count: max(seasonColumns, 1)
            )
            LazyVGrid(columns: gridColumns, spacing: 12) {
              ForEach(0..<2, id: \.self) { _ in
                CinematicPanel(padding: 12) {
                  HStack(alignment: .top, spacing: 12) {
                    NativeSkeletonBlock(width: 62, height: 93, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 6) {
                      NativeSkeletonBlock(width: 108, height: 15, cornerRadius: 5)
                      NativeSkeletonBlock(width: 82, height: 12, cornerRadius: 5)
                      NativeSkeletonBlock(width: 84, height: 36, cornerRadius: 18)
                        .padding(.top, 2)
                    }
                    Spacer(minLength: 0)
                  }
                }
              }
            }
          }
        }

        VStack(alignment: .leading, spacing: 14) {
          Text("演职员")
            .font(.title3.weight(.bold))
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
              ForEach(0..<8, id: \.self) { _ in
                VStack(spacing: 7) {
                  NativeSkeletonBlock(width: 72, height: 72, cornerRadius: 36)
                  NativeSkeletonBlock(width: 56, height: 11, cornerRadius: 5)
                  NativeSkeletonBlock(width: 42, height: 10, cornerRadius: 5)
                }
                .frame(width: 80)
              }
            }
          }
          .allowsHitTesting(false)
        }

        VStack(alignment: .leading, spacing: 14) {
          Text("你可能也喜欢")
            .font(.title3.weight(.bold))
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
              ForEach(0..<7, id: \.self) { _ in
                VStack(spacing: 6) {
                  NativeSkeletonBlock(width: 108, height: 162, cornerRadius: 13)
                  NativeSkeletonBlock(width: 78, height: 12, cornerRadius: 5)
                  NativeSkeletonBlock(width: 40, height: 10, cornerRadius: 5)
                }
                .frame(width: 108)
              }
            }
          }
          .allowsHitTesting(false)
        }

        CinematicPanel(padding: 18) {
          VStack(alignment: .leading, spacing: 12) {
            Text("作品资料")
              .font(.headline)
            ForEach(0..<4, id: \.self) { idx in
              if idx > 0 {
                Divider().overlay(NativeTheme.divider)
              }
              HStack(spacing: 12) {
                NativeSkeletonBlock(width: 64, height: 14, cornerRadius: 5)
                Spacer(minLength: 12)
                NativeSkeletonBlock(width: 116, height: 14, cornerRadius: 5)
              }
            }
          }
        }
      }
      .frame(maxWidth: 1020, alignment: .leading)
      .padding(.horizontal, horizontalMargin)
      .padding(.top, 8)
      .padding(.bottom, 36)
      .frame(maxWidth: .infinity)
    }
    .nativeSkeletonShimmer()
  }
}

/// 仪表盘（「我的」页）占位骨架布局：包含顶部用户身份卡占位，并按实时容器宽度自适应 1×4 / 2×2 媒体库指标、宽屏双列 Bento 与窄屏单列排布。
@MainActor
struct NativeDashboardSkeletonView: View {
  var containerWidth: CGFloat = 0
  var horizontalMargin: CGFloat = CinematicStyle.margin
  var showsUserCard: Bool = true
  var isEmbeddedInScroll: Bool = false
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let useTwoColumns = containerWidth >= 820 && !dynamicTypeSize.isAccessibilitySize
    if isEmbeddedInScroll {
      skeletonSections(useTwoColumns: useTwoColumns)
        .allowsHitTesting(false)
        .nativeSkeletonShimmer()
    } else {
      ScrollView {
        skeletonSections(useTwoColumns: useTwoColumns)
          .frame(maxWidth: useTwoColumns ? 1200 : 820, alignment: .leading)
          .padding(.horizontal, horizontalMargin)
          .padding(.top, 8)
          .padding(.bottom, 36)
          .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .allowsHitTesting(false)
      .nativeSkeletonShimmer()
    }
  }

  @ViewBuilder
  private func skeletonSections(useTwoColumns: Bool) -> some View {
    let metricColumnsCount: Int =
      dynamicTypeSize.isAccessibilitySize ? 1 : (containerWidth >= 740 ? 4 : 2)
    let metricColumns = Array(
      repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
      count: metricColumnsCount
    )
    VStack(alignment: .leading, spacing: 20) {
      if showsUserCard {
        userProfileCardSkeleton
      }

      VStack(alignment: .leading, spacing: 10) {
        sectionHeaderSkeleton(width: 104, detailWidth: 52)
        LazyVGrid(columns: metricColumns, alignment: .leading, spacing: 12) {
          ForEach(0..<4, id: \.self) { _ in
            CinematicPanel(padding: 15) {
              VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                  VStack(alignment: .leading, spacing: 5) {
                    NativeSkeletonBlock(width: 72, height: 28, cornerRadius: 7)
                    NativeSkeletonBlock(width: 48, height: 13, cornerRadius: 5)
                  }
                  Spacer(minLength: 6)
                  NativeSkeletonBlock(width: 32, height: 32, cornerRadius: 16)
                }
                Spacer(minLength: 0)
                NativeSkeletonBlock(width: 86, height: 20, cornerRadius: 10)
              }
              .frame(maxWidth: .infinity, minHeight: 106, alignment: .leading)
            }
          }
        }
      }

      if useTwoColumns {
        LazyVGrid(
          columns: [
            GridItem(.flexible(), spacing: 18, alignment: .top),
            GridItem(.flexible(), spacing: 18, alignment: .top),
          ],
          alignment: .leading,
          spacing: 18
        ) {
          storageCardSkeleton
          recentImportsSkeleton
          chartCardSkeleton
          servicesCardSkeleton
        }
      } else {
        storageCardSkeleton
        recentImportsSkeleton
        chartCardSkeleton
        servicesCardSkeleton
      }
    }
  }

  private var userProfileCardSkeleton: some View {
    CinematicPanel(padding: 16) {
      HStack(alignment: .center, spacing: 14) {
        NativeSkeletonBlock(width: 60, height: 60, cornerRadius: 30)
        VStack(alignment: .leading, spacing: 7) {
          NativeSkeletonBlock(width: 124, height: 20, cornerRadius: 6)
          HStack(spacing: 6) {
            NativeSkeletonBlock(width: 68, height: 20, cornerRadius: 10)
            NativeSkeletonBlock(width: 44, height: 20, cornerRadius: 10)
          }
          NativeSkeletonBlock(width: 156, height: 12, cornerRadius: 5)
        }
        Spacer(minLength: 0)
      }
    }
  }

  private func sectionHeaderSkeleton(width: CGFloat, detailWidth: CGFloat) -> some View {
    HStack(alignment: .firstTextBaseline) {
      NativeSkeletonBlock(width: width, height: 22, cornerRadius: 6)
      Spacer(minLength: 8)
      NativeSkeletonBlock(width: detailWidth, height: 12, cornerRadius: 5)
    }
    .padding(.horizontal, 2)
  }

  private var storageCardSkeleton: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionHeaderSkeleton(width: 86, detailWidth: 42)
      CinematicPanel(padding: 16) {
        HStack(alignment: .center, spacing: 18) {
          NativeSkeletonBlock(width: 70, height: 70, cornerRadius: 35)
          VStack(alignment: .leading, spacing: 6) {
            NativeSkeletonBlock(width: 148, height: 18, cornerRadius: 6)
            NativeSkeletonBlock(width: 84, height: 12, cornerRadius: 5)
            NativeSkeletonBlock(width: 96, height: 12, cornerRadius: 5)
          }
          Spacer(minLength: 0)
        }
      }
    }
  }

  private var recentImportsSkeleton: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionHeaderSkeleton(width: 86, detailWidth: 38)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          ForEach(0..<3, id: \.self) { idx in
            if idx > 0 { CinematicFormDivider() }
            HStack(spacing: 12) {
              NativeSkeletonBlock(width: 36, height: 50, cornerRadius: 7)
              VStack(alignment: .leading, spacing: 5) {
                NativeSkeletonBlock(width: 136, height: 14, cornerRadius: 5)
                NativeSkeletonBlock(width: 96, height: 11, cornerRadius: 5)
              }
              Spacer(minLength: 4)
              NativeSkeletonBlock(width: 48, height: 20, cornerRadius: 10)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
          }
        }
      }
    }
  }

  private var chartCardSkeleton: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionHeaderSkeleton(width: 92, detailWidth: 64)
      CinematicPanel(padding: 15) {
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .firstTextBaseline) {
            NativeSkeletonBlock(width: 82, height: 28, cornerRadius: 7)
            Spacer()
            HStack(spacing: 8) {
              NativeSkeletonBlock(width: 38, height: 14, cornerRadius: 5)
              NativeSkeletonBlock(width: 38, height: 14, cornerRadius: 5)
            }
          }
          NativeSkeletonBlock(height: 64, cornerRadius: 10)
        }
      }
    }
  }

  private var servicesCardSkeleton: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionHeaderSkeleton(width: 88, detailWidth: 44)
      CinematicPanel(padding: 16) {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(0..<3, id: \.self) { idx in
            if idx > 0 { Divider().overlay(NativeTheme.divider) }
            HStack(spacing: 12) {
              NativeSkeletonBlock(width: 26, height: 26, cornerRadius: 8)
              VStack(alignment: .leading, spacing: 5) {
                NativeSkeletonBlock(width: 132, height: 13, cornerRadius: 5)
                NativeSkeletonBlock(width: 92, height: 11, cornerRadius: 5)
              }
              Spacer()
              NativeSkeletonBlock(width: 44, height: 18, cornerRadius: 9)
            }
          }
        }
      }
    }
  }
}

/// 通用卡片与表单占位骨架集合：覆盖订阅、下载、整理历史、站点、插件、工作流、消息、设置与会话等全部列表/表单形态，支持自适应多列排布。
@MainActor
struct NativeCardListSkeletonView: View {
  enum Style {
    /// 左海报 + 右标题/标签/两行摘要（追剧日历、合集等通用竖海报行）
    case posterRow
    /// 左方形图标 + 右标题/副标题/尾标（通用图标行）
    case iconRow
    /// 原生分组列表面板：单块 `CinematicPanel(padding: 0)` 内含 `CinematicFormDivider` 行（用户、下载器、媒体服务器、渠道授权、历史会话）
    case groupedIconList
    /// 订阅卡片：`68×102` 2:3 海报 + 标题/状态角标/元信息 + 刻度进度条 + 底部双 32pt 操作胶囊
    case subscribeCard
    /// 下载任务卡：`92×56` 16:9 剧照缩略图 + 双行标题 + 标签胶囊 + 速率进度条 + 底栏 32pt 操作按钮与圆形删除键
    case downloadCard
    /// 种子资源卡：无海报 `CinematicPanel(padding: 13)` + 顶部徽章排 + 双行种子标题 + 底部体积/做种/时间指标栏
    case torrentCard
    /// 站点卡片：`42×42` 站点图标 + 名称/域名 + 右侧 34pt 测试胶囊 + 底部上传/下载双色流量条
    case siteCard
    /// 文件管理器行：`CinematicPanel(padding: 12)` 内含 `32×32` 图标 + 文件名/元信息 + 右侧指示符
    case fileRow
    /// 整理历史卡：`58×86` 竖版海报 + 状态与元数据 + 底部源→目标链式路径框
    case historyCard
    /// 音乐曲目列表：`CinematicPanel(padding: 0)` 编号曲目行
    case trackList
    /// 紧凑结构化日志行：级别角标 + 模块名 + 时间戳 + 等宽日志正文
    case logLines
    /// 双层插件卡：上区标题描述+右图标，下区作者头像与指标（我的插件、插件市场、插件目录）
    case pluginCard
    /// 工作流卡：标题+状态徽章+描述+统计行+底栏 34pt 操作胶囊（我的工作流、社区工作流分享）
    case workflowCard
    /// 消息卡片：顶栏标签+时间+标题+正文多行（消息中心）
    case messageCard
    /// 舒朗分组表单面板：多行键值对/开关占位（设置子页、系统设置、插件表单）
    case formPanel
    /// 交替气泡会话占位（智能助手对话）
    case chatBubbles
    /// 连接节点画布占位（工作流画布）
    case workflowCanvas
  }

  var count: Int = 5
  var style: Style = .iconRow
  var columns: Int = 1
  var horizontalSpacing: CGFloat = 14
  var spacing: CGFloat? = nil
  var showsHeader: Bool = false
  var showsIcon: Bool = true
  var isCompactCanvas: Bool = false

  private var resolvedVerticalSpacing: CGFloat {
    if let spacing { return spacing }
    switch style {
    case .formPanel: return 16
    case .fileRow: return 10
    case .logLines: return 8
    default: return 12
    }
  }

  var body: some View {
    Group {
      switch style {
      case .groupedIconList:
        groupedIconListBody
      case .trackList:
        trackListBody
      case .formPanel:
        formPanelBody
      case .chatBubbles:
        chatBubblesBody
      case .workflowCanvas:
        workflowCanvasBody
      default:
        if columns > 1 {
          let gridColumns = Array(
            repeating: GridItem(.flexible(), spacing: horizontalSpacing, alignment: .top),
            count: columns
          )
          LazyVGrid(columns: gridColumns, spacing: resolvedVerticalSpacing) {
            ForEach(0..<max(count, 1), id: \.self) { index in
              cardItem(at: index)
            }
          }
        } else {
          VStack(alignment: .leading, spacing: resolvedVerticalSpacing) {
            ForEach(0..<max(count, 1), id: \.self) { index in
              cardItem(at: index)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .nativeSkeletonShimmer()
  }

  @ViewBuilder
  private func cardItem(at index: Int) -> some View {
    switch style {
    case .posterRow:
      CinematicPanel(padding: 13) {
        HStack(alignment: .top, spacing: 12) {
          NativeSkeletonBlock(width: 58, height: 86, cornerRadius: 10)
          VStack(alignment: .leading, spacing: 8) {
            NativeSkeletonBlock(height: 15, cornerRadius: 6)
            HStack(spacing: 6) {
              NativeSkeletonBlock(width: 48, height: 18, cornerRadius: 9)
              NativeSkeletonBlock(width: 56, height: 18, cornerRadius: 9)
              NativeSkeletonBlock(width: 42, height: 18, cornerRadius: 9)
            }
            NativeSkeletonBlock(height: 12, cornerRadius: 5)
            NativeSkeletonBlock(width: 128, height: 11, cornerRadius: 5)
          }
        }
      }

    case .iconRow:
      CinematicPanel(padding: 14) {
        HStack(spacing: 13) {
          if showsIcon {
            NativeSkeletonBlock(width: 40, height: 40, cornerRadius: 10)
          }
          VStack(alignment: .leading, spacing: 7) {
            NativeSkeletonBlock(width: 146, height: 15, cornerRadius: 6)
            NativeSkeletonBlock(height: 12, cornerRadius: 5)
          }
          Spacer(minLength: 8)
          NativeSkeletonBlock(
            width: 52, height: showsIcon ? 22 : 32, cornerRadius: showsIcon ? 11 : 16)
        }
      }

    case .subscribeCard:
      CinematicPanel(padding: 13) {
        HStack(alignment: .top, spacing: 13) {
          NativeSkeletonBlock(width: 76, height: 114, cornerRadius: 11)
          VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
              NativeSkeletonBlock(height: 17, cornerRadius: 6)
              Spacer(minLength: 4)
              NativeSkeletonBlock(width: 50, height: 20, cornerRadius: 10)
            }
            HStack(spacing: 8) {
              NativeSkeletonBlock(width: 38, height: 12, cornerRadius: 5)
              NativeSkeletonBlock(width: 42, height: 12, cornerRadius: 5)
              NativeSkeletonBlock(width: 34, height: 12, cornerRadius: 5)
            }
            VStack(alignment: .leading, spacing: 5) {
              NativeSkeletonBlock(width: 104, height: 11, cornerRadius: 5)
              NativeSkeletonBlock(height: 8, cornerRadius: 3.5)
            }
            .padding(.top, 2)
            HStack(spacing: 8) {
              NativeSkeletonBlock(width: 62, height: 34, cornerRadius: 17)
              NativeSkeletonBlock(width: 62, height: 34, cornerRadius: 17)
              NativeSkeletonBlock(width: 62, height: 34, cornerRadius: 17)
              Spacer(minLength: 0)
            }
            .padding(.top, 2)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

    case .downloadCard:
      CinematicPanel(padding: 13) {
        VStack(alignment: .leading, spacing: 11) {
          HStack(alignment: .top, spacing: 12) {
            NativeSkeletonBlock(width: 92, height: 56, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 6) {
              NativeSkeletonBlock(height: 15, cornerRadius: 6)
              NativeSkeletonBlock(width: 148, height: 14, cornerRadius: 6)
              HStack(spacing: 6) {
                NativeSkeletonBlock(width: 74, height: 20, cornerRadius: 10)
                NativeSkeletonBlock(width: 58, height: 12, cornerRadius: 5)
              }
            }
          }
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              NativeSkeletonBlock(width: 124, height: 12, cornerRadius: 5)
              Spacer(minLength: 6)
              NativeSkeletonBlock(width: 44, height: 14, cornerRadius: 5)
            }
            NativeSkeletonBlock(height: 5.5, cornerRadius: 3)
          }
          HStack(alignment: .center, spacing: 8) {
            NativeSkeletonBlock(width: 116, height: 12, cornerRadius: 5)
            Spacer(minLength: 6)
            NativeSkeletonBlock(width: 64, height: 32, cornerRadius: 16)
            NativeSkeletonBlock(width: 32, height: 32, cornerRadius: 16)
          }
        }
      }

    case .torrentCard:
      CinematicPanel(padding: 13) {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 6) {
            NativeSkeletonBlock(width: 54, height: 20, cornerRadius: 10)
            NativeSkeletonBlock(width: 44, height: 20, cornerRadius: 10)
            NativeSkeletonBlock(width: 48, height: 20, cornerRadius: 10)
            NativeSkeletonBlock(width: 56, height: 20, cornerRadius: 10)
            Spacer(minLength: 0)
          }
          NativeSkeletonBlock(height: 15, cornerRadius: 6)
          NativeSkeletonBlock(width: 210, height: 13, cornerRadius: 5)
          HStack(spacing: 14) {
            NativeSkeletonBlock(width: 58, height: 12, cornerRadius: 5)
            NativeSkeletonBlock(width: 36, height: 12, cornerRadius: 5)
            NativeSkeletonBlock(width: 48, height: 12, cornerRadius: 5)
            Spacer()
            NativeSkeletonBlock(width: 56, height: 11, cornerRadius: 5)
          }
          .padding(.top, 2)
        }
      }

    case .siteCard:
      CinematicPanel(padding: 13) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .center, spacing: 12) {
            NativeSkeletonBlock(width: 42, height: 42, cornerRadius: 11)
            VStack(alignment: .leading, spacing: 5) {
              HStack(spacing: 6) {
                NativeSkeletonBlock(width: 96, height: 16, cornerRadius: 6)
                NativeSkeletonBlock(width: 46, height: 18, cornerRadius: 9)
              }
              NativeSkeletonBlock(width: 138, height: 12, cornerRadius: 5)
            }
            Spacer(minLength: 4)
            NativeSkeletonBlock(width: 62, height: 34, cornerRadius: 17)
          }
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
              NativeSkeletonBlock(width: 64, height: 12, cornerRadius: 5)
              NativeSkeletonBlock(width: 64, height: 12, cornerRadius: 5)
              Spacer(minLength: 4)
              NativeSkeletonBlock(width: 58, height: 11, cornerRadius: 5)
            }
            HStack(spacing: 2) {
              NativeSkeletonBlock(height: 5, cornerRadius: 2.5)
              NativeSkeletonBlock(width: 72, height: 5, cornerRadius: 2.5)
            }
          }
          .padding(.top, 2)
        }
      }

    case .fileRow:
      CinematicPanel(padding: 12) {
        HStack(spacing: 12) {
          NativeSkeletonBlock(width: 32, height: 32, cornerRadius: 8)
          VStack(alignment: .leading, spacing: 4) {
            NativeSkeletonBlock(
              width: index.isMultiple(of: 2) ? 168 : 138, height: 15, cornerRadius: 5)
            NativeSkeletonBlock(width: 92, height: 11, cornerRadius: 4)
          }
          Spacer(minLength: 4)
          NativeSkeletonBlock(width: 10, height: 14, cornerRadius: 4)
        }
      }

    case .historyCard:
      CinematicPanel(padding: 12) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .top, spacing: 11) {
            NativeSkeletonBlock(width: 58, height: 86, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .top, spacing: 6) {
                NativeSkeletonBlock(height: 15, cornerRadius: 6)
                Spacer(minLength: 4)
                NativeSkeletonBlock(width: 48, height: 18, cornerRadius: 9)
              }
              HStack(spacing: 6) {
                NativeSkeletonBlock(width: 44, height: 18, cornerRadius: 9)
                NativeSkeletonBlock(width: 52, height: 12, cornerRadius: 5)
                NativeSkeletonBlock(width: 48, height: 12, cornerRadius: 5)
              }
            }
          }
          VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<2, id: \.self) { row in
              HStack(spacing: 7) {
                NativeSkeletonBlock(width: 7, height: 7, cornerRadius: 3.5)
                NativeSkeletonBlock(width: 36, height: 15, cornerRadius: 5)
                NativeSkeletonBlock(width: row == 0 ? 184 : 210, height: 12, cornerRadius: 4)
                Spacer(minLength: 0)
              }
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(NativeTheme.chipFill.opacity(0.85))
              .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.5)
              }
          }
        }
      }

    case .logLines:
      if showsIcon {
        CinematicPanel(padding: 11) {
          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
              NativeSkeletonBlock(width: 42, height: 16, cornerRadius: 8)
              NativeSkeletonBlock(width: 84, height: 12, cornerRadius: 4)
              Spacer(minLength: 4)
              NativeSkeletonBlock(width: 96, height: 10, cornerRadius: 4)
            }
            NativeSkeletonBlock(height: 12, cornerRadius: 4)
            if index.isMultiple(of: 2) {
              NativeSkeletonBlock(width: 196, height: 12, cornerRadius: 4)
            }
          }
        }
      } else {
        NativeSkeletonBlock(
          width: index % 3 == 0 ? nil : (index % 3 == 1 ? 260 : 210),
          height: 12,
          cornerRadius: 4
        )
      }

    case .pluginCard:
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 8) {
                NativeSkeletonBlock(width: 126, height: 16, cornerRadius: 6)
                NativeSkeletonBlock(width: 44, height: 14, cornerRadius: 5)
              }
              NativeSkeletonBlock(height: 12, cornerRadius: 5)
              NativeSkeletonBlock(width: 170, height: 12, cornerRadius: 5)
            }
            Spacer(minLength: 8)
            NativeSkeletonBlock(width: 46, height: 46, cornerRadius: 12)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 13)
          Divider().overlay(NativeTheme.divider)
          HStack(spacing: 8) {
            NativeSkeletonBlock(width: 18, height: 18, cornerRadius: 9)
            NativeSkeletonBlock(width: 78, height: 11, cornerRadius: 5)
            Spacer()
            NativeSkeletonBlock(width: 52, height: 11, cornerRadius: 5)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
        }
      }

    case .workflowCard:
      CinematicPanel(padding: 14) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
              NativeSkeletonBlock(width: 152, height: 16, cornerRadius: 6)
              NativeSkeletonBlock(width: 210, height: 12, cornerRadius: 5)
            }
            Spacer(minLength: 4)
            NativeSkeletonBlock(width: 54, height: 20, cornerRadius: 10)
          }
          HStack(spacing: 12) {
            NativeSkeletonBlock(width: 78, height: 13, cornerRadius: 5)
            NativeSkeletonBlock(width: 68, height: 13, cornerRadius: 5)
            NativeSkeletonBlock(width: 74, height: 13, cornerRadius: 5)
          }
          HStack(spacing: 8) {
            NativeSkeletonBlock(width: 66, height: 34, cornerRadius: 17)
            NativeSkeletonBlock(width: 58, height: 34, cornerRadius: 17)
            Spacer()
          }
        }
      }

    case .messageCard:
      CinematicPanel(padding: 14) {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            NativeSkeletonBlock(width: 64, height: 20, cornerRadius: 10)
            Spacer()
            NativeSkeletonBlock(width: 112, height: 12, cornerRadius: 5)
          }
          NativeSkeletonBlock(height: 16, cornerRadius: 6)
          NativeSkeletonBlock(height: 12, cornerRadius: 5)
          NativeSkeletonBlock(width: 210, height: 12, cornerRadius: 5)
        }
      }

    case .groupedIconList, .trackList, .formPanel, .chatBubbles, .workflowCanvas:
      EmptyView()
    }
  }

  private var groupedIconListBody: some View {
    VStack(alignment: .leading, spacing: 7) {
      if showsHeader {
        NativeSkeletonBlock(width: 88, height: 13, cornerRadius: 5)
          .padding(.horizontal, 6)
      }
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          ForEach(0..<max(count, 1), id: \.self) { idx in
            if idx > 0 { CinematicFormDivider() }
            HStack(spacing: 13) {
              if showsIcon {
                NativeSkeletonBlock(width: 40, height: 40, cornerRadius: 11)
              }
              VStack(alignment: .leading, spacing: 5) {
                NativeSkeletonBlock(width: 136, height: 15, cornerRadius: 5)
                NativeSkeletonBlock(width: 176, height: 12, cornerRadius: 5)
              }
              Spacer(minLength: 8)
              if showsIcon {
                NativeSkeletonBlock(width: 46, height: 20, cornerRadius: 10)
              }
              NativeSkeletonBlock(width: 8, height: 13, cornerRadius: 4)
            }
            .padding(.horizontal, showsIcon ? 16 : 15)
            .padding(.vertical, showsIcon ? 14 : 11)
          }
        }
      }
    }
  }

  private var trackListBody: some View {
    CinematicPanel(padding: 0) {
      VStack(spacing: 0) {
        ForEach(0..<max(count, 1), id: \.self) { idx in
          if idx > 0 {
            Divider().overlay(NativeTheme.divider).padding(.leading, 48)
          }
          HStack(spacing: 12) {
            NativeSkeletonBlock(width: 20, height: 12, cornerRadius: 4)
              .frame(width: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
              NativeSkeletonBlock(
                width: idx.isMultiple(of: 2) ? 156 : 124, height: 14, cornerRadius: 5)
              NativeSkeletonBlock(width: 76, height: 11, cornerRadius: 4)
            }
            Spacer(minLength: 8)
            NativeSkeletonBlock(width: 34, height: 11, cornerRadius: 4)
            NativeSkeletonBlock(width: 20, height: 20, cornerRadius: 10)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 11)
        }
      }
    }
  }

  private var formPanelBody: some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(0..<max(min(count, 4), 1), id: \.self) { groupIdx in
        VStack(alignment: .leading, spacing: 9) {
          NativeSkeletonBlock(width: 92, height: 13, cornerRadius: 5)
            .padding(.horizontal, 8)
          CinematicPanel(padding: 0) {
            VStack(spacing: 0) {
              let rows = groupIdx == 0 ? 3 : 2
              ForEach(0..<rows, id: \.self) { rowIdx in
                if rowIdx > 0 { CinematicFormDivider() }
                HStack(spacing: 12) {
                  VStack(alignment: .leading, spacing: 6) {
                    NativeSkeletonBlock(width: 118, height: 14, cornerRadius: 5)
                    NativeSkeletonBlock(width: 172, height: 11, cornerRadius: 5)
                  }
                  Spacer(minLength: 8)
                  NativeSkeletonBlock(width: 56, height: 22, cornerRadius: 11)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
              }
            }
          }
        }
      }
    }
  }

  private var chatBubblesBody: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Spacer(minLength: 72)
        NativeSkeletonBlock(width: 196, height: 42, cornerRadius: 18)
      }
      HStack(alignment: .top, spacing: 10) {
        NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
        CinematicPanel(padding: 13) {
          VStack(alignment: .leading, spacing: 8) {
            NativeSkeletonBlock(height: 13, cornerRadius: 5)
            NativeSkeletonBlock(height: 13, cornerRadius: 5)
            NativeSkeletonBlock(width: 156, height: 13, cornerRadius: 5)
          }
        }
      }
      HStack {
        Spacer(minLength: 96)
        NativeSkeletonBlock(width: 158, height: 38, cornerRadius: 18)
      }
      HStack(alignment: .top, spacing: 10) {
        NativeSkeletonBlock(width: 28, height: 28, cornerRadius: 14)
        CinematicPanel(padding: 13) {
          VStack(alignment: .leading, spacing: 8) {
            NativeSkeletonBlock(height: 13, cornerRadius: 5)
            NativeSkeletonBlock(width: 188, height: 13, cornerRadius: 5)
          }
        }
      }
    }
  }

  private var workflowCanvasBody: some View {
    Group {
      if isCompactCanvas {
        HStack(spacing: 0) {
          ForEach(0..<3, id: \.self) { idx in
            if idx > 0 {
              NativeSkeletonBlock(width: 28, height: 2, cornerRadius: 1)
            }
            workflowCanvasNodeCard
              .frame(width: 196)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        VStack(spacing: 0) {
          ForEach(0..<3, id: \.self) { idx in
            if idx > 0 {
              NativeSkeletonBlock(width: 2, height: 28, cornerRadius: 1)
                .frame(maxWidth: .infinity)
            }
            workflowCanvasNodeCard
              .frame(maxWidth: 260)
              .frame(maxWidth: .infinity)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }

  private var workflowCanvasNodeCard: some View {
    CinematicPanel(padding: 14) {
      VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 8) {
          NativeSkeletonBlock(width: 24, height: 24, cornerRadius: 12)
          NativeSkeletonBlock(width: 112, height: 15, cornerRadius: 6)
          Spacer(minLength: 4)
          NativeSkeletonBlock(width: 38, height: 18, cornerRadius: 9)
        }
        NativeSkeletonBlock(height: 12, cornerRadius: 5)
      }
    }
  }
}

/// 订阅主页面首帧占位骨架：包含顶部分区切换胶囊（可选）、追剧总览英雄卡、自适应双行/单行分类搜索栏以及多列自适应订阅卡片列表，严格对齐真实订阅卡片容器宽度。
@MainActor
struct NativeSubscriptionsHubSkeletonView: View {
  var columns: Int = 1
  var includesModePills: Bool = false
  var includesOverviewHeader: Bool = true

  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      if includesModePills {
        HStack(spacing: 8) {
          NativeSkeletonBlock(width: 84, height: 36, cornerRadius: 18)
          NativeSkeletonBlock(width: 80, height: 36, cornerRadius: 18)
          NativeSkeletonBlock(width: 80, height: 36, cornerRadius: 18)
          Spacer(minLength: 0)
        }
      }

      if includesOverviewHeader {
        CinematicPanel(padding: 16) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
              VStack(alignment: .leading, spacing: 6) {
                NativeSkeletonBlock(width: 118, height: 30, cornerRadius: 8)
                NativeSkeletonBlock(width: 168, height: 13, cornerRadius: 5)
              }
              Spacer(minLength: 8)
              VStack(alignment: .trailing, spacing: 5) {
                NativeSkeletonBlock(width: 48, height: 20, cornerRadius: 6)
                NativeSkeletonBlock(width: 44, height: 11, cornerRadius: 4)
              }
            }
            NativeSkeletonBlock(height: 6.5, cornerRadius: 3.5)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .nativeSkeletonShimmer()

        if columns > 1 {
          HStack(spacing: 10) {
            HStack(spacing: 8) {
              NativeSkeletonBlock(width: 56, height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 52, height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 62, height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 52, height: 36, cornerRadius: 18)
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
              NativeSkeletonBlock(height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 36, height: 36, cornerRadius: 18)
            }
            .frame(width: 284)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .nativeSkeletonShimmer()
        } else {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              NativeSkeletonBlock(width: 56, height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 52, height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 62, height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 52, height: 36, cornerRadius: 18)
              Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
              NativeSkeletonBlock(height: 36, cornerRadius: 18)
              NativeSkeletonBlock(width: 36, height: 36, cornerRadius: 18)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .nativeSkeletonShimmer()
        }
      }

      NativeCardListSkeletonView(
        count: max(columns, 1) * 3,
        style: .subscribeCard,
        columns: max(columns, 1)
      )
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: - 详情页影院播放胶囊与极简次级操作组件

/// 居中克制分级描边小标签（如 `PG-13`、`TV-MA`），贴合 ClearLogo 下方呈现。
@MainActor
struct CinemaCertificationBadge: View {
  let text: String
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let isLight = colorScheme == .light
    Text(text)
      .font(.caption2.weight(.semibold))
      .foregroundStyle(isLight ? Color.primary.opacity(0.76) : Color.white.opacity(0.84))
      .padding(.horizontal, 6.5)
      .padding(.vertical, 2)
      .overlay {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .strokeBorder(
            isLight ? Color.primary.opacity(0.32) : Color.white.opacity(0.36),
            lineWidth: 0.8
          )
      }
  }
}

/// 居中极简「从头播放」图标：逆时针圆环箭头内嵌微型实心播放三角。
@MainActor
struct CinemaReplayPlayIcon: View {
  var ringSize: CGFloat = 20
  var triangleSize: CGFloat = 7.5

  var body: some View {
    ZStack {
      Image(systemName: "arrow.counterclockwise")
        .font(.system(size: ringSize, weight: .regular))
      Image(systemName: "play.fill")
        .font(.system(size: triangleSize, weight: .bold))
        .offset(x: 0.6, y: 1.2)
    }
  }
}

/// 详情页顶部导航栏右侧「···」菜单图标：iOS 26+ 复用系统液态玻璃圆钮，旧系统采用轻磨砂圆底。
@MainActor
struct CinemaTopBarEllipsisLabel: View {
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    if #available(iOS 26, *) {
      Image(systemName: "ellipsis")
        .font(.body.weight(.semibold))
        .foregroundStyle(.primary)
    } else {
      Image(systemName: "ellipsis")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.primary)
        .frame(width: 34, height: 34)
        .background(.ultraThinMaterial, in: Circle())
        .overlay {
          Circle()
            .strokeBorder(
              colorScheme == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.18),
              lineWidth: 0.6
            )
        }
        .contentShape(Circle())
    }
  }
}

/// 详情页一级白色宽胶囊播放按钮，支持内嵌续播进度浅灰填充与等宽 `HH:MM:SS` 时间码。
@MainActor
struct CinemaPlayProgressPillLabel: View {
  let title: String
  var timecode: String? = nil
  var useDotSeparator: Bool = false
  var progressFraction: Double = 0
  var isLoading: Bool = false
  var isCompactLandscape: Bool = false

  @Environment(\.colorScheme) private var colorScheme

  private static let inkColor = Color(red: 0.10, green: 0.10, blue: 0.13)

  var body: some View {
    let height: CGFloat = isCompactLandscape ? 44 : 50
    let clampedProgress = min(max(progressFraction, 0), 1)
    let isLight = colorScheme == .light

    HStack(spacing: 8) {
      if isLoading {
        ProgressView()
          .controlSize(.small)
          .tint(Self.inkColor)
      } else {
        Image(systemName: "play.fill")
          .font(.system(size: isCompactLandscape ? 13.5 : 14.5, weight: .bold))
      }

      Text(title)
        .font(.system(size: isCompactLandscape ? 15 : 16, weight: .bold))
        .lineLimit(1)

      if let timecode, !timecode.isEmpty {
        if useDotSeparator {
          Text("·")
            .font(.system(size: isCompactLandscape ? 14 : 15, weight: .semibold))
            .opacity(0.50)
          Text(timecode)
            .font(.system(size: isCompactLandscape ? 14 : 15, weight: .semibold).monospacedDigit())
            .opacity(0.76)
            .lineLimit(1)
        } else {
          Text(timecode)
            .font(.system(size: isCompactLandscape ? 14 : 15, weight: .semibold).monospacedDigit())
            .opacity(0.76)
            .lineLimit(1)
            .padding(.leading, 2)
        }
      }
    }
    .foregroundStyle(Self.inkColor)
    .padding(.horizontal, 20)
    .frame(maxWidth: 460)
    .frame(height: height)
    .background {
      ZStack {
        Capsule()
          .fill(Color.white)

        if clampedProgress > 0 {
          GeometryReader { geo in
            Rectangle()
              .fill(Color.black.opacity(isLight ? 0.075 : 0.11))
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
            isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.18),
            lineWidth: 0.7
          )
      }
      .shadow(
        color: isLight ? Color.black.opacity(0.07) : .clear,
        radius: 12,
        y: 4
      )
    }
    .contentShape(Capsule())
    .frame(maxWidth: .infinity)
  }
}

/// 详情页未入库时的一级居中宽胶囊按钮（纯白主按钮 / 已订阅翡翠绿主按钮）。
@MainActor
struct CinemaPrimaryActionPillLabel: View {
  let title: String
  let symbol: String
  var isSubscribedStyle: Bool = false
  var isLoading: Bool = false
  var isCompactLandscape: Bool = false

  @Environment(\.colorScheme) private var colorScheme

  private static let inkColor = Color(red: 0.10, green: 0.10, blue: 0.13)

  var body: some View {
    let height: CGFloat = isCompactLandscape ? 44 : 50
    let isLight = colorScheme == .light
    let emeraldFill = NativeTheme.success
    let fg: Color =
      isSubscribedStyle
      ? NativeTheme.onAccentForeground(for: emeraldFill, colorScheme: colorScheme)
      : Self.inkColor

    HStack(spacing: 8) {
      if isLoading {
        ProgressView()
          .controlSize(.small)
          .tint(fg)
      } else {
        Image(systemName: symbol)
          .font(.system(size: isCompactLandscape ? 14 : 15, weight: .bold))
      }

      Text(title)
        .font(.system(size: isCompactLandscape ? 15 : 16, weight: .bold))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
    .foregroundStyle(fg)
    .padding(.horizontal, 20)
    .frame(maxWidth: 460)
    .frame(height: height)
    .background {
      Capsule()
        .fill(isSubscribedStyle ? emeraldFill : Color.white)
        .overlay {
          Capsule()
            .strokeBorder(
              isSubscribedStyle
                ? Color.white.opacity(0.18)
                : (isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.18)),
              lineWidth: 0.7
            )
        }
        .shadow(
          color: isLight ? Color.black.opacity(0.07) : .clear,
          radius: 12,
          y: 4
        )
    }
    .contentShape(Capsule())
    .frame(maxWidth: .infinity)
  }
}
