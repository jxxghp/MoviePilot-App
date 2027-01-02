import Darwin
import SwiftUI
import UIKit

// MARK: - 硬件能力检测（tvOS 26 原生 Liquid Glass 适配）

/// 检测当前 Apple TV 型号是否适合运行 tvOS 26 原生 `.glassEffect` 实时材质。
enum TVHardwareCapabilities {
  /// 排除 GPU 较老的 Apple TV HD (`AppleTV5,3`) 与 Apple TV 4K 1st Gen (`AppleTV6,2`)。
  static let machineIdentifier: String = {
    var systemInfo = utsname()
    uname(&systemInfo)
    return withUnsafePointer(to: &systemInfo.machine) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
    }
  }()

  /// 当前设备是否支持无卡顿的原生 `.glassEffect` 材质。
  static var supportsNativeGlassEffect: Bool {
    if #available(tvOS 26.0, *) {
      return machineIdentifier != "AppleTV5,3" && machineIdentifier != "AppleTV6,2"
    }
    return false
  }
}

// MARK: - 播放器与浮层 Liquid Glass 修饰器

/// 在支持的 Apple TV 硬件上采用 tvOS 26 原生 `.glassEffect`，在旧系统/老硬件上平滑回退至磨砂玻璃；
/// 配合 `.primary` 语义前景色确保在亮雪景与暗夜景画面上都清晰可读。
struct TVPlayerGlassModifier<S: InsettableShape>: ViewModifier {
  let shape: S
  var isFocused: Bool = false

  func body(content: Content) -> some View {
    if #available(tvOS 26.0, *), TVHardwareCapabilities.supportsNativeGlassEffect {
      content
        .foregroundStyle(isFocused ? Color(hex: 0x0A0C12) : Color.primary)
        .background {
          if isFocused {
            shape.fill(Color.white)
              .shadow(color: Color.white.opacity(0.32), radius: 14, y: 0)
              .shadow(color: Color.black.opacity(0.45), radius: 22, y: 10)
          }
        }
        .glassEffect(
          isFocused ? .identity : .regular.tint(.white.opacity(0.20)),
          in: shape
        )
    } else {
      content
        .foregroundStyle(isFocused ? Color(hex: 0x0A0C12) : Color.white)
        .background {
          if isFocused {
            shape
              .fill(Color.white)
              .shadow(color: Color.white.opacity(0.32), radius: 14, y: 0)
              .shadow(color: Color.black.opacity(0.48), radius: 22, y: 10)
          } else {
            ZStack {
              shape.fill(.ultraThinMaterial)
              shape.fill(Color.black.opacity(0.28))
            }
            .overlay {
              shape.strokeBorder(
                LinearGradient(
                  colors: [Color.white.opacity(0.34), Color.white.opacity(0.08)],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                ),
                lineWidth: 0.75
              )
            }
          }
        }
    }
  }
}

extension View {
  /// 为播放器控件与轻浮层提供自适应亮/暗场景的 Liquid Glass 表面。
  func tvPlayerGlass<S: InsettableShape>(in shape: S, isFocused: Bool = false) -> some View {
    modifier(TVPlayerGlassModifier(shape: shape, isFocused: isFocused))
  }
}

// MARK: - 双层高对比度焦点强调环（白外框 + 黑内描边）

/// 始终挂载在艺术品卡片上的双层高对比度焦点环（3.5pt 白外框 + 1.5pt 内黑边），
/// 仅在聚焦时变化透明度，绝不触发视图插入/移除，确保浅色海报上焦点依然一目了然。
struct TVFocusEmphasisRing: View {
  let cornerRadius: CGFloat
  let isVisible: Bool

  var body: some View {
    let outer = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let inner = RoundedRectangle(cornerRadius: max(4, cornerRadius - 2.5), style: .continuous)
    ZStack {
      outer
        .strokeBorder(Color.white.opacity(0.96), lineWidth: 3.5)
      inner
        .strokeBorder(Color.black.opacity(0.72), lineWidth: 1.5)
        .padding(3.2)
    }
    .opacity(isVisible ? 1 : 0)
    .allowsHitTesting(false)
  }
}

// MARK: - 分区标题焦点避让（含防抖下沉与纯逻辑计算）

/// 计算固定点外扩后的卡片缩放比与分区标题避让状态。
enum TVFocusGeometry {
  /// 无论 2:3 竖卡还是 16:9 宽卡，聚焦统一外扩固定像素（默认每边约 14pt），防止宽卡过度放大挤压邻居。
  static func fixedExpansionScale(for size: CGSize, expandPoints: CGFloat = 14) -> CGFloat {
    let longest = max(size.width, size.height)
    guard longest > 40 else { return 1.07 }
    let raw = 1.0 + (expandPoints * 2.0) / longest
    return min(1.12, max(1.03, raw))
  }
}

/// 包装单个横向内容栏，当下方任意卡片获焦时立即抬升分区标题，离开焦点时经过 80ms 防抖再回落，
/// 避免左右连续快速滚动卡片时标题来回抖动。
struct TVFocusLiftSection<Header: View, Content: View>: View {
  private let liftDistance: CGFloat
  private let header: (Bool) -> Header
  private let content: () -> Content

  @FocusState private var isRowFocused: Bool
  @State private var isHeaderLifted = false
  @State private var dropTask: Task<Void, Never>?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(
    liftDistance: CGFloat = 12,
    @ViewBuilder header: @escaping (Bool) -> Header,
    @ViewBuilder content: @escaping () -> Content
  ) {
    self.liftDistance = liftDistance
    self.header = header
    self.content = content
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      header(isHeaderLifted)
        .offset(y: (isHeaderLifted && !reduceMotion) ? -liftDistance : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isHeaderLifted)

      content()
        .focused($isRowFocused)
    }
    .onChange(of: isRowFocused) { _, focused in
      dropTask?.cancel()
      if focused {
        isHeaderLifted = true
      } else {
        dropTask = Task {
          try? await Task.sleep(for: .milliseconds(80))
          guard !Task.isCancelled else { return }
          if !isRowFocused {
            isHeaderLifted = false
          }
        }
      }
    }
    .onDisappear {
      dropTask?.cancel()
    }
  }
}

// MARK: - 跨区域焦点重定向引导带

/// 1pt 透明焦点过渡条：用于日历日期带与海报行等跨区域切换时将焦点精确引导至目标元素。
struct TVFocusRedirector: View {
  let onRedirect: () -> Void
  @FocusState private var focused: Bool

  var body: some View {
    Color.clear
      .frame(height: 1)
      .focusable(true)
      .focused($focused)
      .onChange(of: focused) { _, isNowFocused in
        if isNowFocused {
          onRedirect()
        }
      }
      .accessibilityHidden(true)
  }
}

// MARK: - 弹窗关闭焦点自动归位

/// 在 Alert 展示前记住当前焦点标识，弹窗关闭后立即恢复焦点，防止遥控器焦点跳回顶部。
struct TVAlertFocusReturnModifier<Value: Hashable>: ViewModifier {
  let isPresented: Bool
  let focusBinding: FocusState<Value?>.Binding
  @State private var savedFocus: Value?

  func body(content: Content) -> some View {
    content
      .onChange(of: isPresented) { _, presented in
        if presented {
          savedFocus = focusBinding.wrappedValue
        } else if let target = savedFocus {
          savedFocus = nil
          Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            focusBinding.wrappedValue = target
          }
        }
      }
  }
}

extension View {
  /// 绑定弹窗显隐与焦点自动归位。
  func tvRestoreFocus<Value: Hashable>(
    afterAlert isPresented: Bool,
    to focus: FocusState<Value?>.Binding
  ) -> some View {
    modifier(TVAlertFocusReturnModifier(isPresented: isPresented, focusBinding: focus))
  }
}

// MARK: - 双击 ⏯ 快捷手势计时窗口与非聚焦悬浮提示

/// 双击播放/暂停键（⏯）的纯时间窗口判定器：
/// - 提示可见持续 5 秒；
/// - 淡出后保留 500ms 宽限期，用户恰在提示消失瞬间完成第二次按键仍准确生效。
struct TVPlayPauseDoublePressWindow: Sendable {
  static let visibleSeconds: TimeInterval = 5.0
  static let graceSeconds: TimeInterval = 0.5
  static let doublePressInterval: TimeInterval = 0.9

  private var shownAt: TimeInterval?
  private var lastPressAt: TimeInterval?

  /// 激活提示窗口。
  mutating func show(at now: TimeInterval) {
    shownAt = now
    lastPressAt = nil
  }

  /// 主动关闭提示。
  mutating func dismiss() {
    shownAt = nil
    lastPressAt = nil
  }

  /// 提示胶囊当前是否应显示在屏幕上。
  func isVisible(at now: TimeInterval) -> Bool {
    guard let shownAt else { return false }
    return now >= shownAt && (now - shownAt) <= Self.visibleSeconds
  }

  /// 是否仍在可响应双击的窗口（含淡出后 500ms 宽限期）。
  func isArmed(at now: TimeInterval) -> Bool {
    guard let shownAt else { return false }
    return now >= shownAt && (now - shownAt) <= (Self.visibleSeconds + Self.graceSeconds)
  }

  /// 记录一次 ⏯ 按键；返回 `true` 表示在有效期内完成双击并应立即触发快捷动作。
  mutating func registerPress(at now: TimeInterval) -> Bool {
    guard isArmed(at: now) else {
      lastPressAt = nil
      return false
    }
    if let previous = lastPressAt, now >= previous, (now - previous) <= Self.doublePressInterval {
      dismiss()
      return true
    }
    lastPressAt = now
    return false
  }
}

/// 非聚焦浮动双击提示胶囊（绝不抢占遥控器方向键焦点）。
struct TVPlayPauseDoublePressHint: View {
  let actionLabel: String
  var secondaryLabel: String? = nil

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "playpause.fill")
        .font(.system(size: 18, weight: .bold))
        .foregroundStyle(.white)
      VStack(alignment: .leading, spacing: 2) {
        Text("按两次 ⏯ \(actionLabel)")
          .font(.system(size: 19, weight: .semibold))
          .foregroundStyle(.white)
        if let secondaryLabel, !secondaryLabel.isEmpty {
          Text(secondaryLabel)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.74))
        }
      }
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 14)
    .tvPlayerGlass(in: Capsule())
    .allowsHitTesting(false)
    .accessibilityElement(children: .combine)
  }
}

// MARK: - 长文本分段可聚焦阅读页

/// 将长篇剧情简介或说明按自然段落与约 9 行字符预算切分为遥控器可逐步聚焦滚动的阅读块。
enum TVReadingChunker {
  static func chunks(from rawText: String, maxCharactersPerChunk: Int = 220) -> [String] {
    let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let budget = max(60, maxCharactersPerChunk)
    let paragraphs =
      trimmed
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }

    var result: [String] = []
    var current = ""

    func flush() {
      let clean = current.trimmingCharacters(in: .whitespacesAndNewlines)
      if !clean.isEmpty { result.append(clean) }
      current = ""
    }

    for para in paragraphs {
      if para.count <= budget {
        if current.isEmpty {
          current = para
        } else if current.count + para.count + 2 <= budget {
          current += "\n\n" + para
        } else {
          flush()
          current = para
        }
      } else {
        flush()
        var start = para.startIndex
        while start < para.endIndex {
          let remaining = para.distance(from: start, to: para.endIndex)
          if remaining <= budget {
            result.append(String(para[start..<para.endIndex]))
            break
          }
          let candidateEnd = para.index(start, offsetBy: budget)
          let slice = para[start..<candidateEnd]
          let splitIndex: String.Index
          if let punct = slice.lastIndex(where: { "。！？.!?；;".contains($0) }) {
            splitIndex = para.index(after: punct)
          } else if let space = slice.lastIndex(where: { $0 == " " || $0 == "，" || $0 == "," }) {
            splitIndex = para.index(after: space)
          } else {
            splitIndex = candidateEnd
          }
          let part = String(para[start..<splitIndex]).trimmingCharacters(
            in: .whitespacesAndNewlines)
          if !part.isEmpty { result.append(part) }
          start = splitIndex
        }
      }
    }
    flush()
    return result
  }
}

/// 面向 10 英尺遥控器的完整剧情阅读面板：按块聚焦自然上下滚动，彻底解决长简介无法翻页的问题。
struct TVReadingSheet: View {
  let title: String
  var subtitle: String? = nil
  let bodyText: String
  let onClose: () -> Void

  @State private var chunks: [String] = []

  var body: some View {
    ZStack {
      TVAmbientBackground()

      VStack(alignment: .leading, spacing: 24) {
        HStack(alignment: .top) {
          VStack(alignment: .leading, spacing: 8) {
            Text(title)
              .font(.system(size: 40, weight: .bold))
              .foregroundStyle(.white)
            if let subtitle, !subtitle.isEmpty {
              Text(subtitle)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
            }
          }
          Spacer()
          Button("关闭", action: onClose)
            .buttonStyle(
              TVPillButtonStyle(variant: .glass, horizontalPadding: 26, verticalPadding: 12))
        }

        ScrollView(.vertical, showsIndicators: true) {
          VStack(alignment: .leading, spacing: 22) {
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, chunk in
              TVReadingChunkCard(text: chunk)
            }
          }
          .padding(.vertical, 12)
          .padding(.trailing, 18)
        }
      }
      .padding(.horizontal, 120)
      .padding(.vertical, 72)
    }
    .onAppear {
      chunks = TVReadingChunker.chunks(from: bodyText)
    }
    .onExitCommand(perform: onClose)
  }
}

/// 单个可聚焦文本阅读段落。
private struct TVReadingChunkCard: View {
  let text: String
  @FocusState private var isFocused: Bool

  var body: some View {
    Text(text)
      .font(.system(size: 26, weight: .regular))
      .foregroundStyle(isFocused ? .white : Color.white.opacity(0.84))
      .lineSpacing(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 28)
      .padding(.vertical, 22)
      .background {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .fill(Color.white.opacity(isFocused ? 0.12 : 0.04))
      }
      .overlay {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .strokeBorder(
            Color.white.opacity(isFocused ? 0.36 : 0.08), lineWidth: isFocused ? 1.5 : 0.75)
      }
      .focusable(true)
      .focused($isFocused)
      .animation(.easeOut(duration: 0.16), value: isFocused)
  }
}

// MARK: - 1 秒延迟冷启动等待屏

/// 启动期延迟 1 秒才显示加载指示器：快速完成会话恢复时完全无菊花闪烁。
struct TVStartupWaitView: View {
  var message: String = "正在恢复会话…"
  @State private var showSpinner = false

  var body: some View {
    ZStack {
      TVAmbientBackground()
      if showSpinner {
        VStack(spacing: 20) {
          TVBrandLogoMark(size: 64)
          ProgressView()
            .scaleEffect(1.2)
            .tint(.white)
          Text(message)
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.76))
        }
        .transition(.opacity)
      }
    }
    .task {
      try? await Task.sleep(for: .seconds(1))
      withAnimation(.easeIn(duration: 0.25)) {
        showSpinner = true
      }
    }
  }
}
