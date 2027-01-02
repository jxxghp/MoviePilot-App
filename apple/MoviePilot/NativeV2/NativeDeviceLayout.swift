import Darwin
import SwiftUI
import UIKit

/// 跨形态设备与响应式宽度布局中心：统一识别 iPad、iPhone Duo 硬件与系统竖向侧边操作区，并按实时容器宽度计算栅格、边距与首屏比例。
enum NativeDeviceLayout {
  /// 系统竖向侧边操作区所在边缘（iPhone Duo 展开态由系统动态指派左侧或右侧，普通 iPhone / iPad 为 `.none`）。
  enum VerticalBarEdge: Hashable, Sendable {
    case none
    case leading
    case trailing

    /// 当前是否处于系统竖向侧边操作区激活状态。
    var isActive: Bool { self != .none }
  }

  /// Apple iPhone Duo 机型标识集合。
  private static let duoModelIdentifiers: Set<String> = ["iPhone19,4"]

  /// 当前设备是否为 iPad。
  @MainActor
  static var isIPad: Bool {
    UIDevice.current.userInterfaceIdiom == .pad
  }

  /// 首帧尚未完成几何测量（`containerWidth == 0`）时的同步容器宽度估算值：
  /// 直接读取活跃 `UIWindowScene` 关键窗口的可见安全区宽度，并扣除展开态分栏或 Duo 竖向侧栏占用，消除首帧栅格与边距跳变。
  @MainActor
  static var estimatedContainerWidth: CGFloat {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene =
      scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first { $0.activationState == .foregroundInactive }
      ?? scenes.first
    guard let scene = activeScene else {
      return isIPad ? 820 : 393
    }
    let keyWindow =
      scene.keyWindow
      ?? scene.windows.first(where: \.isKeyWindow)
      ?? scene.windows.first
    guard let window = keyWindow else {
      return max(scene.screen.bounds.width, 320)
    }
    if let secondaryWidth = splitSecondaryColumnWidth(in: window.rootViewController),
      secondaryWidth > 0
    {
      return secondaryWidth
    }
    let layoutWidth = window.safeAreaLayoutGuide.layoutFrame.width
    var resolved =
      layoutWidth > 0
      ? layoutWidth
      : max(
        window.bounds.width - window.safeAreaInsets.left - window.safeAreaInsets.right,
        scene.screen.bounds.width
      )
    if isIPhoneDuoHardware,
      window.bounds.width >= GeneratedDesignTokens.Metrics.breakpointCompactMax,
      window.safeAreaInsets.left + window.safeAreaInsets.right < 40
    {
      resolved = max(resolved - 76, 320)
    }
    return max(resolved, 320)
  }

  /// 解析自适应页面使用的有效容器宽度：实测宽度就绪后使用实测值，首帧 `0` 时同步回退至窗口级估算宽度。
  @MainActor
  static func resolvedContainerWidth(_ tracked: CGFloat) -> CGFloat {
    tracked > 0 ? tracked : estimatedContainerWidth
  }

  /// 若当前窗口根控制器中存在非折叠的双栏/三栏 `UISplitViewController`，读取内容主栏真实宽度。
  @MainActor
  private static func splitSecondaryColumnWidth(in controller: UIViewController?) -> CGFloat? {
    guard let controller else { return nil }
    if let split = controller as? UISplitViewController, !split.isCollapsed {
      if split.displayMode == .oneBesideSecondary || split.displayMode == .twoBesideSecondary {
        if let secondary = split.viewController(for: .secondary),
          secondary.isViewLoaded
        {
          let width = secondary.view.safeAreaLayoutGuide.layoutFrame.width
          if width > 240 { return width }
        }
        let fallback = split.view.bounds.width - split.primaryColumnWidth
        if fallback > 240 { return fallback }
      }
    }
    for child in controller.children {
      if let found = splitSecondaryColumnWidth(in: child) {
        return found
      }
    }
    return nil
  }

  /// 是否运行在 iPhone Duo 硬件或对应模拟器机型上；不依赖高版本 SDK 符号，确保旧版 CI 工具链打包仍能生效。
  @MainActor
  static var isIPhoneDuoHardware: Bool {
    guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
    let model =
      ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
      ?? machineIdentifier()
    return duoModelIdentifiers.contains(model)
  }

  /// 读取当前设备的内核型号标识（真机优先于模拟器环境变量兜底）。
  private static func machineIdentifier() -> String {
    var size: size_t = 0
    guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else { return "" }
    var machine = [CChar](repeating: 0, count: Int(size))
    guard sysctlbyname("hw.machine", &machine, &size, nil, 0) == 0 else { return "" }
    return String(
      decoding: machine.map { UInt8(bitPattern: $0) }.prefix { $0 != 0 }, as: UTF8.self)
  }

  /// 紧凑宽度上限断点（由设计令牌单一事实源驱动）。
  static let compactMaxBreakpoint: CGFloat = GeneratedDesignTokens.Metrics.breakpointCompactMax

  /// 平板分栏布局断点（由设计令牌单一事实源驱动）。
  static let tabletSplitBreakpoint: CGFloat = GeneratedDesignTokens.Metrics.breakpointTabletSplit

  /// 竖版海报统一圆角半径（由设计令牌单一事实源驱动）。
  static let posterCornerRadius: CGFloat = GeneratedDesignTokens.Metrics.posterCornerRadius

  /// 横幅与剧照卡片统一圆角半径（由设计令牌单一事实源驱动）。
  static let bannerCornerRadius: CGFloat = GeneratedDesignTokens.Metrics.bannerCornerRadius

  /// 是否处于宽屏画布（全屏 iPad、iPad 2/3 分屏、iPad mini 横屏等；iPad Slide Over 与常规 iPhone 为 `false`）。
  static func isWideCanvas(_ width: CGFloat) -> Bool {
    width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas
  }

  /// 是否处于平板双栏分屏宽度（基于设计令牌 `breakpointTabletSplit`）。
  static func isTabletSplitCanvas(_ width: CGFloat) -> Bool {
    width >= GeneratedDesignTokens.Metrics.breakpointTabletSplit
  }

  /// 是否处于超宽画布（iPad Pro 11"/13" 横屏与 13" 竖屏全屏等）。
  static func isExpandedCanvas(_ width: CGFloat) -> Bool {
    width >= GeneratedDesignTokens.Metrics.breakpointExpandedCanvas
  }

  /// 按当前容器宽度返回舒适水平外边距，避免 iPad 贴边或窄分屏挤压内容。
  @MainActor
  static func horizontalMargin(for width: CGFloat) -> CGFloat {
    if width >= GeneratedDesignTokens.Metrics.breakpointExpandedCanvas {
      return GeneratedDesignTokens.Metrics.marginExpanded
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas {
      return GeneratedDesignTokens.Metrics.marginWide
    }
    return GeneratedDesignTokens.Metrics.marginCompact
  }

  /// 2:3 竖版海报网格列数：随实际容器宽度在 3~6 列间平滑自适应，无障碍大字号自动减一列保障可读性。
  static func posterGridCount(for width: CGFloat, isAccessibilitySize: Bool) -> Int {
    let base: Int
    if width >= 1040 {
      base = 6
    } else if width >= 780 {
      base = 5
    } else if width >= 540 {
      base = 4
    } else {
      base = 3
    }
    return isAccessibilitySize ? max(2, base - 1) : base
  }

  /// 1:1 音乐专辑方卡网格列数：随实际容器宽度在 2~5 列间自适应。
  static func squareGridCount(for width: CGFloat, isAccessibilitySize: Bool) -> Int {
    let base: Int
    if width >= 980 {
      base = 5
    } else if width >= 720 {
      base = 4
    } else if width >= 500 {
      base = 3
    } else {
      base = 2
    }
    return isAccessibilitySize ? max(1, base - 1) : base
  }

  /// 业务信息卡片（订阅、下载、站点、工作流、整理历史、插件等）列数：宽屏双列排布，窄屏或无障碍大字号保持单列。
  static func cardGridCount(for width: CGFloat, isAccessibilitySize: Bool) -> Int {
    guard !isAccessibilitySize else { return 1 }
    return width >= GeneratedDesignTokens.Metrics.breakpointCardTwoColumn ? 2 : 1
  }

  /// 发现页横向海报卡宽度：iPad 宽屏适度放大海报尺寸，兼顾清晰度与每屏露出张数。
  static func discoverPosterWidth(for width: CGFloat, isAccessibilitySize: Bool) -> CGFloat {
    if isAccessibilitySize {
      return width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas
        ? GeneratedDesignTokens.Metrics.discoverPosterWidthAccessibilityWide
        : GeneratedDesignTokens.Metrics.discoverPosterWidthAccessibilityCompact
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointExpandedCanvas {
      return GeneratedDesignTokens.Metrics.discoverPosterWidthExpanded
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas {
      return GeneratedDesignTokens.Metrics.discoverPosterWidthWide
    }
    return GeneratedDesignTokens.Metrics.discoverPosterWidthCompact
  }

  /// 发现页 16:9 横幅卡（继续观看、热门趋势、媒体库封面）宽度。
  static func discoverCardWidth(for width: CGFloat, isAccessibilitySize: Bool) -> CGFloat {
    if isAccessibilitySize {
      return width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas
        ? GeneratedDesignTokens.Metrics.discoverCardWidthAccessibilityWide
        : GeneratedDesignTokens.Metrics.discoverCardWidthAccessibilityCompact
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointExpandedCanvas {
      return GeneratedDesignTokens.Metrics.discoverCardWidthExpanded
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas {
      return GeneratedDesignTokens.Metrics.discoverCardWidthWide
    }
    return GeneratedDesignTokens.Metrics.discoverCardWidthCompact
  }

  /// 发现页横向 16:9 封面卡统一高度（继续观看、本周趋势、我的媒体库及骨架共用）。
  static func discoverCardHeight(for width: CGFloat, isAccessibilitySize: Bool) -> CGFloat {
    discoverCardWidth(for: width, isAccessibilitySize: isAccessibilitySize) * 9.0 / 16.0
  }

  /// 片库「我的收藏」紧凑型 16:9 横向卡片宽度（较继续观看更轻巧，手机端一屏可露出两张余）。
  static func discoverCompactCardWidth(for width: CGFloat, isAccessibilitySize: Bool) -> CGFloat {
    if isAccessibilitySize {
      return width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas ? 228 : 192
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointExpandedCanvas {
      return GeneratedDesignTokens.Metrics.compactCollectionWidthExpanded
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointWideCanvas {
      return GeneratedDesignTokens.Metrics.compactCollectionWidthWide
    }
    return GeneratedDesignTokens.Metrics.compactCollectionWidthCompact
  }

  /// 片库「我的收藏」紧凑型 16:9 横向卡片高度。
  static func discoverCompactCardHeight(for width: CGFloat, isAccessibilitySize: Bool) -> CGFloat {
    (discoverCompactCardWidth(for: width, isAccessibilitySize: isAccessibilitySize) * 9.0 / 16.0)
      .rounded()
  }

  /// 发现页「分类浏览」每行列数。
  static func discoverCategoryColumns(for width: CGFloat, isAccessibilitySize: Bool) -> Int {
    if isAccessibilitySize { return 1 }
    if width >= GeneratedDesignTokens.Metrics.breakpointExpandedCanvas { return 4 }
    if width >= 660 { return 3 }
    return 2
  }

  /// 发现页首屏主视觉高度：宽屏横版控制高宽比，避免 16:9 剧照过度裁剪并让首条海报栏自然探头；手机紧凑横屏优先限高保首屏操作与轨道可见。
  static func discoverHeroHeight(
    width: CGFloat, height: CGFloat, isAccessibilitySize: Bool
  ) -> CGFloat {
    if width > height && height < 500 {
      let ratio: CGFloat = isAccessibilitySize ? 0.70 : 0.62
      return min(max(height * ratio, 216), 288)
    }
    if isAccessibilitySize {
      return max(560, min(height * 0.76, 680))
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointCardTwoColumn && width > height {
      return min(
        max(
          height * GeneratedDesignTokens.Metrics.heroDiscoverTabletLandscapeRatio,
          GeneratedDesignTokens.Metrics.heroDiscoverTabletLandscapeMin
        ),
        GeneratedDesignTokens.Metrics.heroDiscoverTabletLandscapeMax
      )
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointCardTwoColumn {
      return min(
        max(
          height * GeneratedDesignTokens.Metrics.heroDiscoverTabletPortraitRatio,
          GeneratedDesignTokens.Metrics.heroDiscoverTabletPortraitMin
        ),
        GeneratedDesignTokens.Metrics.heroDiscoverTabletPortraitMax
      )
    }
    return min(
      max(
        height * GeneratedDesignTokens.Metrics.heroDiscoverPhoneRatio,
        GeneratedDesignTokens.Metrics.heroDiscoverPhoneMin
      ),
      GeneratedDesignTokens.Metrics.heroDiscoverPhoneMax
    )
  }

  /// 影视与媒体库详情页首屏头图高度：加大海报默认占据面积以呈现沉浸式无遮挡影院首屏，同时在紧凑横屏与 iPad 下确保主操作栏首屏完整露出。
  static func detailHeroHeight(
    width: CGFloat, height: CGFloat, isAccessibilitySize: Bool
  ) -> CGFloat {
    if width > height && height < 500 {
      let ratio: CGFloat = isAccessibilitySize ? 0.68 : 0.58
      return min(max(height * ratio, 208), 276)
    }
    if isAccessibilitySize {
      return max(560, min(height * 0.74, 700))
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointCardTwoColumn && width > height {
      return min(
        max(
          height * GeneratedDesignTokens.Metrics.heroDetailTabletLandscapeRatio,
          GeneratedDesignTokens.Metrics.heroDetailTabletLandscapeMin
        ),
        GeneratedDesignTokens.Metrics.heroDetailTabletLandscapeMax
      )
    }
    if width >= GeneratedDesignTokens.Metrics.breakpointCardTwoColumn {
      return min(
        max(
          height * GeneratedDesignTokens.Metrics.heroDetailTabletPortraitRatio,
          GeneratedDesignTokens.Metrics.heroDetailTabletPortraitMin
        ),
        GeneratedDesignTokens.Metrics.heroDetailTabletPortraitMax
      )
    }
    return min(
      max(
        height * GeneratedDesignTokens.Metrics.heroDetailPhoneRatio,
        GeneratedDesignTokens.Metrics.heroDetailPhoneMin
      ),
      GeneratedDesignTokens.Metrics.heroDetailPhoneMax
    )
  }
}

/// 在 SwiftUI 环境树中透传系统竖向侧边操作区边缘，屏蔽不同版本 Xcode SDK 的编译差异。
private struct NativeVerticalBarEdgeEnvironmentKey: EnvironmentKey {
  static let defaultValue: NativeDeviceLayout.VerticalBarEdge = .none
}

extension EnvironmentValues {
  /// 当前场景是否激活了 iPhone Duo 系统竖向侧边操作区及其停靠边缘。
  var nativeVerticalBarEdge: NativeDeviceLayout.VerticalBarEdge {
    get { self[NativeVerticalBarEdgeEnvironmentKey.self] }
    set { self[NativeVerticalBarEdgeEnvironmentKey.self] = newValue }
  }
}

/// 读取 iOS 27.1+ `toolbarVerticalEdge` 环境值并注入 `\.nativeVerticalBarEdge`；旧版 SDK 编译时对 iPhone Duo 机型自动回退至 `.trailing`。
struct NativeVerticalBarEdgeProvider: ViewModifier {
  func body(content: Content) -> some View {
    #if compiler(>=6.4)
      if #available(iOS 27.1, *) {
        content.modifier(NativeIOS27VerticalBarEdgeBridge())
      } else {
        content.environment(
          \.nativeVerticalBarEdge,
          NativeDeviceLayout.isIPhoneDuoHardware ? .trailing : .none)
      }
    #else
      content.environment(
        \.nativeVerticalBarEdge,
        NativeDeviceLayout.isIPhoneDuoHardware ? .trailing : .none)
    #endif
  }
}

#if compiler(>=6.4)
  @available(iOS 27.1, *)
  private struct NativeIOS27VerticalBarEdgeBridge: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge

    private var mappedEdge: NativeDeviceLayout.VerticalBarEdge {
      switch toolbarVerticalEdge {
      case .leading:
        return .leading
      case .trailing:
        return .trailing
      case nil:
        return .none
      @unknown default:
        return .trailing
      }
    }

    func body(content: Content) -> some View {
      content.environment(\.nativeVerticalBarEdge, mappedEdge)
    }
  }
#endif

extension View {
  /// 在当前视图子树启用系统竖向侧边操作区状态透传。
  func nativeProvideVerticalBarEdge() -> some View {
    modifier(NativeVerticalBarEdgeProvider())
  }

  /// 实时追踪当前容器可见宽度，驱动 iPad 全屏、分屏、侧栏展开与 iPhone Duo 下的自适应栅格列数。
  func nativeTrackContainerWidth(_ width: Binding<CGFloat>) -> some View {
    onGeometryChange(for: CGFloat.self) { proxy in
      proxy.size.width
    } action: { newWidth in
      if newWidth > 0, abs(width.wrappedValue - newWidth) > 1 {
        width.wrappedValue = newWidth
      }
    }
  }

  /// 在 iPadOS 18+ 上让业务弹窗以宽敞的 page 尺寸呈现，iPhone 与旧系统保持原生默认形态。
  @ViewBuilder
  func nativeAdaptiveSheetSizing() -> some View {
    if #available(iOS 18.0, *) {
      presentationSizing(.page)
    } else {
      self
    }
  }

  /// 在 iPhone Duo 竖向侧边操作区空间紧张时优先保留自定义操作栏按钮，防止核心导航与功能键被过早折叠。
  @ViewBuilder
  func nativeDuoPrefersToolbarItems() -> some View {
    #if compiler(>=6.4)
      if #available(iOS 27.1, *) {
        toolbarVerticalCompressionBehavior(.prefersToolbarItems)
      } else {
        self
      }
    #else
      self
    #endif
  }
}

extension ToolbarContent {
  /// 将工具栏项显式偏好放置到 iPhone Duo 的系统竖向侧边操作区，旧版 SDK 与非 Duo 设备保持标准横向排布。
  @ToolbarContentBuilder
  func nativeDuoVerticalPreferred() -> some ToolbarContent {
    #if compiler(>=6.4)
      if #available(iOS 27.1, *) {
        self.axisBehavior(.verticalPreferred)
      } else {
        self
      }
    #else
      self
    #endif
  }
}
