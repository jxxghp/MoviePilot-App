import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 按媒体身份反查订阅记录的辅助参数（用于尚未缓存 `subscribe_id` 的详情页直接打开订阅文件详情）。
struct NativeSubscribeMediaLookup: Hashable, Sendable {
  let mediaSource: String
  let mediaID: String
  let type: String
  let season: Int?
  let title: String?
  let year: String?
}

/// 驱动弹窗展示的订阅文件详情目标标识。
struct NativeSubscribeFilesTarget: Identifiable, Hashable, Sendable {
  let subscribeID: Int?
  let mediaLookup: NativeSubscribeMediaLookup?
  let fallbackTitle: String
  let seedPoster: String?
  let seedBackdrop: String?

  /// 创建订阅文件详情弹窗目标，可选附带首帧海报与剧照种子以消除打开瞬间空白。
  init(
    subscribeID: Int?,
    mediaLookup: NativeSubscribeMediaLookup?,
    fallbackTitle: String,
    seedPoster: String? = nil,
    seedBackdrop: String? = nil
  ) {
    self.subscribeID = subscribeID
    self.mediaLookup = mediaLookup
    self.fallbackTitle = fallbackTitle
    self.seedPoster = seedPoster
    self.seedBackdrop = seedBackdrop
  }

  var id: String {
    if let subscribeID, subscribeID > 0 {
      return "sub-\(subscribeID)"
    }
    if let lookup = mediaLookup {
      return "media-\(lookup.mediaSource)-\(lookup.mediaID)-\(lookup.season ?? -1)"
    }
    return "fallback-\(fallbackTitle)"
  }
}

/// 原生订阅文件详情弹层：全窗口沉浸式海报背景 + 悬浮玻璃进度条，消费 `GET /api/v1/subscribe/files/{subscribe_id}`，按集展示下载种子文件与媒体库入库文件、进度统计、路径复制与一键播放。
@MainActor
struct NativeSubscribeFilesSheet: View {
  /// 文件展示维度切换。
  private enum FileMode: String, CaseIterable, Identifiable {
    case download = "下载文件"
    case library = "媒体库文件"
    var id: String { rawValue }
  }

  /// 单集覆盖状态筛选。
  private enum EpisodeFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case inLibrary = "已入库"
    case downloaded = "已下载"
    case pending = "待入库"
    var id: String { rawValue }
  }

  /// 单集覆盖状态分类。
  private enum EpisodeCoverageStatus {
    case inLibrary
    case downloaded
    case pending

    var label: String {
      switch self {
      case .inLibrary: "已入库"
      case .downloaded: "已下载"
      case .pending: "待入库"
      }
    }

    var tint: Color {
      switch self {
      case .inLibrary: NativeTheme.success
      case .downloaded: NativeTheme.info
      case .pending: NativeTheme.warning
      }
    }
  }

  let session: NativeSession
  let initialSubscribeID: Int?
  let mediaLookup: NativeSubscribeMediaLookup?
  let fallbackTitle: String
  let seedPoster: String?
  let seedBackdrop: String?
  let seedMediaSource: String?
  /// 点击顶部摘要区进入影片详情页的回调；为 `nil` 时不展示跳转入口（如弹窗本身从影片详情页打开）。
  let onOpenMediaDetail: (() -> Void)?
  /// 点击顶栏快捷入口「编辑规则」的外部回调；为 `nil` 时在弹窗内直接打开规则编辑器。
  let onEditRule: (() -> Void)?
  /// 点击顶栏快捷入口「立即搜索」的外部回调；为 `nil` 时直接调用订阅搜索接口。
  let onSearchNow: (() -> Void)?

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @ObservedObject private var policyStore: NativeGlobalUserPolicyStore
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.dismiss) private var dismiss

  @State private var resolvedSubscribeID: Int?
  @State private var payload: NativeSubscribeFilesPayload?
  @State private var storageOptions: [NativeStorageOption] = []
  @State private var fileMode: FileMode = .download
  @State private var hasAutoSelectedMode = false
  @State private var episodeFilter: EpisodeFilter = .all
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var isLaunchingPlayback = false
  @State private var isTriggeringSearch = false
  @State private var showsInlineEditor = false
  @State private var bannerFeedback: (message: String, isError: Bool)?
  @State private var heroFadeColor: Color?
  @State private var scrollOffset: CGFloat = 0
  @Namespace private var modeSwitchNamespace

  /// 使用已知订阅编号初始化文件详情弹窗。
  init(
    session: NativeSession,
    subscribeID: Int,
    fallbackTitle: String,
    seedPoster: String? = nil,
    seedBackdrop: String? = nil,
    seedMediaSource: String? = nil,
    onOpenMediaDetail: (() -> Void)? = nil,
    onEditRule: (() -> Void)? = nil,
    onSearchNow: (() -> Void)? = nil
  ) {
    self.session = session
    self.initialSubscribeID = subscribeID
    self.mediaLookup = nil
    self.fallbackTitle = fallbackTitle
    self.seedPoster = seedPoster
    self.seedBackdrop = seedBackdrop
    self.seedMediaSource = seedMediaSource
    self.onOpenMediaDetail = onOpenMediaDetail
    self.onEditRule = onEditRule
    self.onSearchNow = onSearchNow
    _policyStore = ObservedObject(wrappedValue: NativeGlobalUserPolicyStore.shared(for: session))
    _resolvedSubscribeID = State(initialValue: subscribeID > 0 ? subscribeID : nil)
  }

  /// 使用订阅目标（已知编号或媒体源身份回退）初始化文件详情弹窗。
  init(
    session: NativeSession,
    target: NativeSubscribeFilesTarget,
    onOpenMediaDetail: (() -> Void)? = nil,
    onEditRule: (() -> Void)? = nil,
    onSearchNow: (() -> Void)? = nil
  ) {
    self.session = session
    self.initialSubscribeID = target.subscribeID
    self.mediaLookup = target.mediaLookup
    self.fallbackTitle = target.fallbackTitle
    self.seedPoster = target.seedPoster
    self.seedBackdrop = target.seedBackdrop
    self.seedMediaSource = target.mediaLookup?.mediaSource
    self.onOpenMediaDetail = onOpenMediaDetail
    self.onEditRule = onEditRule
    self.onSearchNow = onSearchNow
    _policyStore = ObservedObject(wrappedValue: NativeGlobalUserPolicyStore.shared(for: session))
    _resolvedSubscribeID = State(
      initialValue: (target.subscribeID ?? 0) > 0 ? target.subscribeID : nil)
  }

  var body: some View {
    NavigationStack {
      ZStack(alignment: .top) {
        CinematicBackground()

        // 全窗口沉浸式海报背景：铺满整个弹窗安全区与导航栏底面，随滚动平滑过渡景深。
        GeometryReader { fullBounds in
          immersiveWindowBackdrop(size: fullBounds.size)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)

        GeometryReader { viewport in
          let heroShowcaseHeight = heroTopSpacerHeight(for: viewport.size)
          let progress = scrollProgress(for: heroShowcaseHeight)
          ScrollView {
            VStack(alignment: .leading, spacing: 14) {
              if let bannerFeedback {
                feedbackBanner(bannerFeedback.message, isError: bannerFeedback.isError)
              }
              if isLoading && payload == nil {
                Color.clear.frame(height: heroShowcaseHeight)
                heroIdentitySkeleton
                progressSummarySkeletonStrip
                modeAndFilterBar
                  .allowsHitTesting(false)
                episodeFilesSkeletonList
              } else if loadFailed && payload == nil {
                Color.clear.frame(height: max(heroShowcaseHeight * 0.45, 48))
                failureCard
              } else {
                Color.clear.frame(height: heroShowcaseHeight)
                heroIdentitySection
                progressSummaryStrip
                modeAndFilterBar
                episodesListSection
              }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, CinematicStyle.margin)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
          }
          .scrollIndicators(.hidden)
          .refreshable { await load(force: true) }
          .modifier(NativeSoftTopScrollEdge(isActive: progress > 0.04))
          .modifier(SubscribeFilesScrollObservation(offset: $scrollOffset))
          .accessibilityIdentifier("native-subscribe-files-scroll")
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
          }
          .tint(.primary)
          .accessibilityLabel("关闭")
          .accessibilityIdentifier("native-subscribe-files-close")
        }
        ToolbarItem(placement: .principal) {
          Text(resolvedDisplayTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(heroPrimaryTextColor)
            .lineLimit(1)
            .opacity(scrolledNavTitleOpacity)
            .accessibilityHidden(scrolledNavTitleOpacity < 0.5)
        }
      }
    }
    .nativeGlassSheet()
    .sheet(isPresented: $showsInlineEditor) {
      if let subID = resolvedSubscribeID {
        NativeSubscribeEditorSheet(
          session: session,
          subscribeID: subID,
          title: resolvedDisplayTitle,
          onSaved: {
            bannerFeedback = (L10n.text("订阅规则已更新。"), false)
            Task { await load(force: true) }
          },
          onDeleted: {
            dismiss()
          }
        )
        .nativeAdaptiveSheetSizing()
      }
    }
    .task { await load(force: false) }
    .task { await loadStorageOptions() }
  }

  // MARK: - 沉浸式全窗口海报背景

  private var resolvedMediaSource: String {
    payload?.subscribe?.mediaSource ?? mediaLookup?.mediaSource ?? seedMediaSource ?? "themoviedb"
  }

  private var resolvedPosterRef: String? {
    let raw = payload?.subscribe?.poster ?? seedPoster
    return Self.resolveMediaArtwork(raw, source: resolvedMediaSource, tmdbSize: "w780")
  }

  private var resolvedBackdropRef: String? {
    let raw = payload?.subscribe?.backdrop ?? seedBackdrop
    return Self.resolveMediaArtwork(raw, source: resolvedMediaSource, tmdbSize: "w1280")
  }

  private var resolvedDisplayTitle: String {
    if let name = payload?.subscribe?.name?.trimmingCharacters(in: .whitespacesAndNewlines),
      !name.isEmpty
    {
      return name
    }
    return fallbackTitle
  }

  /// 上滑后渐显顶部导航栏标题，首屏保持海报顶部 100% 通透无遮挡。
  private var scrolledNavTitleOpacity: Double {
    let raw = (-scrollOffset - 150) / 56
    return min(max(Double(raw), 0), 1)
  }

  /// 按窗口尺寸与大字体档位计算顶部纯净海报留白高度，兼顾首屏海报完整展示与下方分集可见性。
  private func heroTopSpacerHeight(for size: CGSize) -> CGFloat {
    let isCompactLandscape = size.width > size.height && size.height < 520
    if isCompactLandscape {
      return 78
    }
    let isWide = size.width >= 680
    if isWide {
      return min(max(size.height * 0.22, 130), 190)
    }
    let ratio: CGFloat = dynamicTypeSize.isAccessibilitySize ? 0.19 : 0.27
    return min(max(size.height * ratio, 165), 228)
  }

  /// 计算顶部滚动过渡进度（0 位于顶端，1 已滚过主标题区）。
  private func scrollProgress(for heroHeight: CGFloat) -> CGFloat {
    let denom = max(heroHeight + 48, 120)
    return min(max(-scrollOffset / denom, 0), 1)
  }

  /// 渲染铺满整个弹窗窗口的多层沉浸式海报背景：底层全幅柔焦色光延续至窗口底边，上层高清海报无缝羽化融入丝绒渐变。
  @ViewBuilder
  private func immersiveWindowBackdrop(size: CGSize) -> some View {
    let isLandscape = size.width > size.height
    let heroRef =
      isLandscape
      ? (resolvedBackdropRef ?? resolvedPosterRef) : (resolvedPosterRef ?? resolvedBackdropRef)
    let isLight = colorScheme == .light
    let velvetBase: Color =
      isLight
      ? NativeTheme.topVeilColor(for: .light, appearance: appearance)
      : (appearance.pureBlackDark
        ? Color.black
        : (heroFadeColor ?? Color(red: 14 / 255, green: 15 / 255, blue: 22 / 255)))

    if let heroRef {
      let pullDown = max(scrollOffset, 0)
      let scrollUp = max(-scrollOffset, 0)
      let progress = min(max(scrollUp / 240, 0), 1)
      let parallax: CGFloat = reduceMotion ? 0 : -min(scrollUp, 260) * 0.10
      let pullScale: CGFloat = reduceMotion ? 1.0 : (1.0 + min(pullDown / 480, 0.08))
      // 清晰主角海报按窗口宽度自然比例裁剪至上半主视窗（竖屏约 426pt，自动居中聚焦 2:3 海报主体，不因拉满整屏高度而过度放大裁切左右或把主体压到下方列表背后）。
      let heroFrameHeight: CGFloat =
        isLandscape
        ? min(size.height * 0.62, size.width * 0.56)
        : min(size.height * 0.55, size.width * 1.06)

      ZStack(alignment: .top) {
        velvetBase

        // 1. 全窗口柔焦海报气氛层：铺满整个弹窗高度直至最底边，让海报色相与光影穿透全部半透明分集卡片。
        if !reduceTransparency {
          NativeMediaArtwork(
            session: session,
            reference: heroRef,
            role: isLandscape ? .backdrop : .poster,
            maximumWidth: 1280,
            onImageResolved: { img in
              heroFadeColor = NativePosterToneExtractor.velvetFadeColor(
                for: img, cacheKey: "subscribe-files|\(heroRef)")
            }
          )
          .frame(width: size.width, height: size.height)
          .scaleEffect(1.08)
          .blur(radius: 30, opaque: true)
          .saturation(isLight ? 1.12 : 1.20)
          .opacity(isLight ? 0.36 : 0.78)
          .clipped()
        }

        // 2. 上半主视窗高清海报：将海报核心视觉主体集中呈现在顶部留白区，底缘平滑羽化融入全窗口柔焦气氛层。
        NativeMediaArtwork(
          session: session,
          reference: heroRef,
          role: isLandscape ? .backdrop : .poster,
          maximumWidth: 1280,
          onImageResolved: { img in
            if heroFadeColor == nil {
              heroFadeColor = NativePosterToneExtractor.velvetFadeColor(
                for: img, cacheKey: "subscribe-files|\(heroRef)")
            }
          }
        )
        .frame(width: size.width, height: heroFrameHeight + pullDown)
        .scaleEffect(pullScale, anchor: UnitPoint(x: 0.5, y: 0.35))
        .offset(y: parallax)
        .clipped()
        .mask {
          LinearGradient(
            stops: [
              .init(color: .white, location: 0.00),
              .init(color: .white, location: 0.56),
              .init(color: .white.opacity(0.60), location: 0.74),
              .init(color: .white.opacity(0.18), location: 0.89),
              .init(color: .clear, location: 1.00),
            ],
            startPoint: .top,
            endPoint: .bottom
          )
        }
        .opacity(max(0.06, 1.0 - Double(progress) * 0.94))

        // 3. 顶部微暗角：确保高亮顶部海报下液态玻璃关闭/刷新按钮始终清晰可辨；上滑后平滑加深承托导航栏标题。
        LinearGradient(
          stops: [
            .init(
              color: (isLight ? velvetBase : Color.black)
                .opacity((isLight ? 0.12 : 0.28) + Double(progress) * (isLight ? 0.60 : 0.50)),
              location: 0.0
            ),
            .init(
              color: (isLight ? velvetBase : Color.black)
                .opacity(Double(progress) * (isLight ? 0.24 : 0.22)),
              location: 0.12
            ),
            .init(color: .clear, location: 0.20),
          ],
          startPoint: .top,
          endPoint: .bottom
        )

        // 4. 电影丝绒可读性过渡幕：上方保留纯净明亮的海报主体视窗，中下段平滑承托标题与分集列表并透出底光。
        LinearGradient(
          stops: isLight
            ? [
              .init(color: .clear, location: 0.28),
              .init(color: velvetBase.opacity(0.56), location: 0.41),
              .init(color: velvetBase.opacity(0.86), location: 0.54),
              .init(color: velvetBase.opacity(reduceTransparency ? 1.0 : 0.91), location: 1.0),
            ]
            : [
              .init(color: .clear, location: 0.27),
              .init(color: velvetBase.opacity(0.42), location: 0.39),
              .init(color: velvetBase.opacity(0.72), location: 0.51),
              .init(color: velvetBase.opacity(0.78), location: 0.68),
              .init(color: velvetBase.opacity(reduceTransparency ? 1.0 : 0.84), location: 1.0),
            ],
          startPoint: .top,
          endPoint: .bottom
        )

        // 5. 滚动加深层：向上浏览列表时轻度收敛上方海报对比，突出当前阅读行。
        velvetBase.opacity(Double(progress) * (isLight ? 0.32 : 0.30))
      }
      .frame(width: size.width, height: size.height)
      .clipped()
    } else {
      CinematicAmbientGradient()
        .frame(width: size.width, height: size.height)
    }
  }

  // MARK: - 派生统计与排序列表

  private var sortedEpisodes: [(number: Int, info: NativeSubscribeEpisodeFilesDTO)] {
    (payload?.episodes ?? [:])
      .map { ($0.key, $0.value) }
      .sorted { $0.0 < $1.0 }
  }

  private func coverageStatus(for info: NativeSubscribeEpisodeFilesDTO) -> EpisodeCoverageStatus {
    if !info.library.isEmpty { return .inLibrary }
    if !info.download.isEmpty { return .downloaded }
    return .pending
  }

  private var filteredEpisodes: [(number: Int, info: NativeSubscribeEpisodeFilesDTO)] {
    sortedEpisodes.filter { entry in
      let st = coverageStatus(for: entry.info)
      switch episodeFilter {
      case .all: return true
      case .inLibrary: return st == .inLibrary
      case .downloaded: return st == .downloaded || !entry.info.download.isEmpty
      case .pending: return st == .pending
      }
    }
  }

  private var totalDownloadFileCount: Int {
    sortedEpisodes.reduce(0) { $0 + $1.info.download.count }
  }

  private var totalLibraryFileCount: Int {
    sortedEpisodes.reduce(0) { $0 + $1.info.library.count }
  }

  private var isMovieSubscription: Bool {
    if let subType = payload?.subscribe?.type, subType == "电影" { return true }
    if let lookupType = mediaLookup?.type, lookupType == "电影" { return true }
    return sortedEpisodes.count == 1 && sortedEpisodes.first?.number == 0
  }

  private var heroPrimaryTextColor: Color {
    colorScheme == .light ? .primary : .white
  }

  private var heroSecondaryTextColor: Color {
    colorScheme == .light ? .secondary : Color.white.opacity(0.72)
  }

  // MARK: - 1. 悬浮沉浸式标题区与一体化进度玻璃条

  /// 加载期间与真实 `heroIdentitySection` 高度一致的悬浮标题骨架。
  private var heroIdentitySkeleton: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 5) {
        Image(systemName: "doc.text.magnifyingglass")
          .font(.caption2.weight(.semibold))
        Text("订阅文件详情")
          .font(.caption2.weight(.semibold))
      }
      .foregroundStyle(heroSecondaryTextColor)

      Text(fallbackTitle)
        .font(.title2.weight(.bold))
        .foregroundStyle(heroPrimaryTextColor)
        .lineLimit(2)
        .accessibilityIdentifier("native-subscribe-files-title")

      HStack(spacing: 6) {
        if let season = mediaLookup?.season, !isMovieSubscription {
          heroMetadataChip(String(format: "S%02d", season), tint: appearance.accentColor)
        } else {
          NativeSkeletonBlock(width: 44, height: 22, cornerRadius: 11)
        }
        NativeSkeletonBlock(width: 54, height: 22, cornerRadius: 11)
        NativeSkeletonBlock(width: 60, height: 22, cornerRadius: 11)
      }
    }
    .nativeSkeletonShimmer()
  }

  /// 加载期间对齐真实 `progressSummaryStrip` 的一体化统计条占位。
  private var progressSummarySkeletonStrip: some View {
    immersiveGlassContainer(cornerRadius: 18, padding: 0, prominence: .elevated) {
      HStack(spacing: 0) {
        progressMetricColumn(label: "已下载", valueText: "--", fraction: 0, tint: NativeTheme.info)
        verticalMetricDivider
        progressMetricColumn(label: "已入库", valueText: "--", fraction: 0, tint: NativeTheme.success)
        verticalMetricDivider
        progressMetricColumn(
          label: "缺失", valueText: "--", fraction: 0, tint: NativeTheme.badgeMutedText)
      }
      .padding(.horizontal, 4)
      .padding(.vertical, 12)
    }
    .nativeSkeletonShimmer()
  }

  /// 加载期间对齐真实 `episodeFileCard` 的 3 张半透明分集文件占位卡片。
  private var episodeFilesSkeletonList: some View {
    VStack(spacing: 11) {
      ForEach(0..<3, id: \.self) { _ in
        immersiveGlassContainer(cornerRadius: 18, padding: 14, prominence: .standard) {
          VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
              NativeSkeletonBlock(width: 70, height: 40, cornerRadius: 8)
              VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                  NativeSkeletonBlock(width: 38, height: 18, cornerRadius: 9)
                  NativeSkeletonBlock(width: 116, height: 15, cornerRadius: 5)
                }
                NativeSkeletonBlock(width: 158, height: 11, cornerRadius: 4)
              }
              Spacer(minLength: 6)
              NativeSkeletonBlock(width: 48, height: 20, cornerRadius: 10)
            }
            NativeSkeletonBlock(height: 12, cornerRadius: 5)
          }
        }
      }
    }
    .nativeSkeletonShimmer()
  }

  /// 直接悬浮于海报融底过渡带上的媒体标题、季号/状态微标与详情跳转入口，去除冗余小缩略图框。
  private var heroIdentitySection: some View {
    let sub = payload?.subscribe
    let stateMeta = stateDisplay(sub?.state)

    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 5) {
        Image(systemName: "doc.text.magnifyingglass")
          .font(.caption2.weight(.semibold))
        Text("订阅文件详情")
          .font(.caption2.weight(.semibold))
      }
      .foregroundStyle(heroSecondaryTextColor)

      HStack(alignment: .center, spacing: 12) {
        Text(resolvedDisplayTitle)
          .font(.title2.weight(.bold))
          .foregroundStyle(heroPrimaryTextColor)
          .lineLimit(2)
          .shadow(
            color: colorScheme == .light ? .clear : Color.black.opacity(0.38),
            radius: 6,
            y: 2
          )
          .accessibilityIdentifier("native-subscribe-files-title")

        Spacer(minLength: 4)

        if let onOpenMediaDetail {
          Button(action: onOpenMediaDetail) {
            HStack(spacing: 3) {
              Text("详情")
                .font(.caption.weight(.semibold))
              Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
            }
            .foregroundStyle(heroPrimaryTextColor.opacity(0.92))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background {
              Capsule()
                .fill(
                  colorScheme == .light
                    ? Color.white.opacity(0.70)
                    : Color.white.opacity(0.14)
                )
                .overlay {
                  Capsule()
                    .strokeBorder(
                      colorScheme == .light
                        ? Color.black.opacity(0.08)
                        : Color.white.opacity(0.20),
                      lineWidth: 0.65
                    )
                }
            }
          }
          .buttonStyle(.plain)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
          .accessibilityLabel("查看媒体详情")
          .accessibilityIdentifier("native-subscribe-files-open-detail")
        }
      }

      HStack(spacing: 7) {
        if let season = sub?.season ?? mediaLookup?.season, !isMovieSubscription {
          heroMetadataChip(String(format: "S%02d", season), tint: appearance.accentColor)
        }
        if let year = sub?.year ?? mediaLookup?.year, !year.isEmpty {
          heroMetadataChip(year)
        }
        heroMetadataChip(stateMeta.title, tint: stateMeta.tint, showStatusDot: true)
        if sub?.bestVersion == 1 {
          heroMetadataChip("洗版", tint: NativeTheme.warning)
        }
        Spacer(minLength: 0)
      }

      headerQuickActionsBar
    }
    .contentShape(Rectangle())
    .onTapGesture {
      onOpenMediaDetail?()
    }
  }

  /// 弹窗头部快捷操作条：直达「编辑规则」、「立即搜索」与「媒体详情」，无需退回列表再长按触发。
  @ViewBuilder
  private var headerQuickActionsBar: some View {
    let canEdit = resolvedSubscribeID != nil && session.user.allows(.init(category: .subscribe))
    let canSearch =
      resolvedSubscribeID != nil && policyStore.isResourceSearchEnabled
      && session.user.allows(.init(category: .subscribe))
    if canEdit || canSearch || onOpenMediaDetail != nil {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          if canEdit {
            quickHeaderActionButton(
              title: L10n.text("编辑规则"),
              symbol: "slider.horizontal.3",
              id: "native-subscribe-files-quick-edit"
            ) {
              if let onEditRule {
                onEditRule()
              } else {
                showsInlineEditor = true
              }
            }
          }
          if canSearch {
            quickHeaderActionButton(
              title: isTriggeringSearch ? L10n.text("搜索中…") : L10n.text("立即搜索"),
              symbol: "magnifyingglass",
              isLoading: isTriggeringSearch,
              id: "native-subscribe-files-quick-search"
            ) {
              if let onSearchNow {
                onSearchNow()
                bannerFeedback = (L10n.text("已触发订阅搜索，请稍候查看结果。"), false)
              } else {
                Task { await triggerInlineSearch() }
              }
            }
            .disabled(isTriggeringSearch)
          }
          if let onOpenMediaDetail {
            quickHeaderActionButton(
              title: L10n.text("媒体详情"),
              symbol: "film",
              id: "native-subscribe-files-quick-detail",
              action: onOpenMediaDetail
            )
          }
        }
      }
      .padding(.top, 2)
    }
  }

  /// 弹窗头部单枚毛玻璃快捷按钮（满足 >=44pt 最小点击热区）。
  private func quickHeaderActionButton(
    title: String,
    symbol: String,
    isLoading: Bool = false,
    id: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if isLoading {
          ProgressView().controlSize(.mini).tint(heroPrimaryTextColor)
        } else {
          Image(systemName: symbol)
            .font(.caption.weight(.semibold))
        }
        Text(title)
          .font(.caption.weight(.semibold))
          .lineLimit(1)
      }
      .foregroundStyle(heroPrimaryTextColor.opacity(0.94))
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background {
        Capsule()
          .fill(
            colorScheme == .light
              ? Color.white.opacity(0.76)
              : Color.white.opacity(0.14)
          )
          .overlay {
            Capsule()
              .strokeBorder(
                colorScheme == .light
                  ? Color.black.opacity(0.09)
                  : Color.white.opacity(0.20),
                lineWidth: 0.65
              )
          }
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  /// 在弹窗内直接触发 `POST /api/v1/subscribe/search/{id}` 订阅搜索。
  private func triggerInlineSearch() async {
    guard let subID = resolvedSubscribeID, !isTriggeringSearch else { return }
    isTriggeringSearch = true
    defer { isTriggeringSearch = false }
    do {
      let endpoint = try APIEndpoint(
        path: ["subscribe", "search", String(subID)],
        method: .post,
        responseContract: .payload
      )
      _ = try await session.requestPayload(
        endpoint, requiring: .init(category: .subscribe)
      ).value
      guard !Task.isCancelled else { return }
      bannerFeedback = (L10n.text("已触发订阅搜索，请稍候查看结果。"), false)
    } catch is CancellationError {
      return
    } catch {
      bannerFeedback = (L10n.text("触发订阅搜索失败，请稍后重试。"), true)
    }
  }

  /// 一体化毛玻璃三栏覆盖率总览条：零卡套卡嵌套，等宽数字搭配细胶囊进度轨。
  private var progressSummaryStrip: some View {
    let sub = payload?.subscribe
    let episodeTotal = max(
      sortedEpisodes.count,
      sub?.totalEpisode ?? (isMovieSubscription ? 1 : sortedEpisodes.count),
      1
    )
    let downloadedCount = sortedEpisodes.filter {
      !$0.info.download.isEmpty || !$0.info.library.isEmpty
    }.count
    let libraryCount = sortedEpisodes.filter { !$0.info.library.isEmpty }.count
    let missingCount: Int = {
      if let lack = sub?.lackEpisode, lack >= 0, sortedEpisodes.isEmpty {
        return lack
      }
      return max(episodeTotal - libraryCount, 0)
    }()

    return immersiveGlassContainer(cornerRadius: 18, padding: 0, prominence: .elevated) {
      HStack(spacing: 0) {
        progressMetricColumn(
          label: "已下载",
          valueText: "\(downloadedCount)/\(episodeTotal)",
          fraction: Double(downloadedCount) / Double(max(episodeTotal, 1)),
          tint: NativeTheme.info
        )
        verticalMetricDivider
        progressMetricColumn(
          label: "已入库",
          valueText: "\(libraryCount)/\(episodeTotal)",
          fraction: Double(libraryCount) / Double(max(episodeTotal, 1)),
          tint: NativeTheme.success
        )
        verticalMetricDivider
        progressMetricColumn(
          label: "缺失",
          valueText: "\(missingCount)",
          fraction: Double(missingCount) / Double(max(episodeTotal, 1)),
          tint: missingCount > 0 ? NativeTheme.warning : NativeTheme.badgeMutedText
        )
      }
      .padding(.horizontal, 4)
      .padding(.vertical, 12)
    }
  }

  /// 总览条内的单栏进度指标与细胶囊进度轨。
  private func progressMetricColumn(
    label: String, valueText: String, fraction: Double, tint: Color
  ) -> some View {
    let clamped = min(max(fraction, 0), 1)
    return VStack(alignment: .leading, spacing: 7) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(label)
          .font(.caption2.weight(.medium))
          .foregroundStyle(heroSecondaryTextColor)
        Spacer(minLength: 2)
        Text(valueText)
          .font(.footnote.weight(.bold).monospacedDigit())
          .foregroundStyle(heroPrimaryTextColor)
      }
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(
              colorScheme == .light
                ? Color.black.opacity(0.08)
                : Color.white.opacity(0.14)
            )
          Capsule()
            .fill(tint)
            .frame(width: max(clamped > 0 ? 5 : 0, proxy.size.width * clamped))
        }
      }
      .frame(height: 4)
    }
    .padding(.horizontal, 10)
    .frame(maxWidth: .infinity)
  }

  /// 总览条三栏之间的微弱竖向分隔线。
  private var verticalMetricDivider: some View {
    Rectangle()
      .fill(colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.11))
      .frame(width: 0.6, height: 30)
  }

  /// 悬浮于海报过渡带的通透元信息胶囊（深色下保证高可读对比，状态微标配实心色点避免仅靠颜色传达状态）。
  private func heroMetadataChip(
    _ text: String, tint: Color? = nil, showStatusDot: Bool = false
  ) -> some View {
    let isLight = colorScheme == .light
    let foreground: Color = {
      if let tint {
        return isLight ? tint : tint.opacity(0.96)
      }
      return isLight ? .primary.opacity(0.84) : Color.white.opacity(0.90)
    }()
    return HStack(spacing: 4.5) {
      if showStatusDot, let tint {
        Circle()
          .fill(tint)
          .frame(width: 5.5, height: 5.5)
      }
      Text(text)
        .font(.caption2.weight(.semibold))
        .lineLimit(1)
    }
    .foregroundStyle(foreground)
    .padding(.horizontal, 9)
    .padding(.vertical, 4)
    .background {
      if let tint {
        Capsule()
          .fill(tint.opacity(isLight ? 0.14 : 0.22))
          .overlay {
            Capsule().strokeBorder(tint.opacity(isLight ? 0.28 : 0.36), lineWidth: 0.65)
          }
      } else {
        Capsule()
          .fill(isLight ? Color.white.opacity(0.72) : Color.white.opacity(0.13))
          .overlay {
            Capsule()
              .strokeBorder(
                isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.18),
                lineWidth: 0.65
              )
          }
      }
    }
  }

  private func stateDisplay(_ raw: String?) -> (title: String, tint: Color) {
    switch (raw ?? "R").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
    case "R": return ("订阅中", NativeTheme.success)
    case "P": return ("待处理", NativeTheme.info)
    case "S": return ("已暂停", NativeTheme.badgeMutedText)
    case "N": return ("新订阅", NativeTheme.brand)
    default: return ("订阅中", NativeTheme.success)
    }
  }

  // MARK: - 2. 统一磨砂模式切换轨与分集筛选

  private var modeAndFilterBar: some View {
    let isLight = colorScheme == .light
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 4) {
        ForEach(FileMode.allCases) { mode in
          let selected = fileMode == mode
          let count = mode == .download ? totalDownloadFileCount : totalLibraryFileCount
          Button {
            if reduceMotion {
              fileMode = mode
            } else {
              withAnimation(.snappy(duration: 0.24, extraBounce: 0.04)) {
                fileMode = mode
              }
            }
          } label: {
            HStack(spacing: 5) {
              Image(
                systemName: mode == .download
                  ? "arrow.down.circle" : "play.tv"
              )
              .font(.caption.weight(.semibold))
              Text("\(mode.rawValue) (\(count))")
                .font(.footnote.weight(.semibold).monospacedDigit())
                .lineLimit(1)
            }
            .foregroundStyle(
              selected ? Color.white : heroPrimaryTextColor.opacity(isLight ? 0.80 : 0.84)
            )
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background {
              if selected {
                Capsule()
                  .fill(appearance.accentColor)
                  .matchedGeometryEffect(id: "subscribe-files-mode-active", in: modeSwitchNamespace)
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier(
            mode == .download
              ? "native-subscribe-files-mode-download"
              : "native-subscribe-files-mode-library"
          )
        }
      }
      .padding(3.5)
      .background {
        Capsule()
          .fill(
            reduceTransparency
              ? (isLight
                ? Color(red: 0.93, green: 0.93, blue: 0.96)
                : Color(red: 0.16, green: 0.16, blue: 0.20))
              : (isLight ? Color.white.opacity(0.68) : Color.black.opacity(0.32))
          )
          .overlay {
            if !reduceTransparency {
              Capsule()
                .fill(.ultraThinMaterial)
                .opacity(isLight ? 0.50 : 0.45)
            }
          }
          .overlay {
            Capsule()
              .strokeBorder(
                isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14),
                lineWidth: 0.65
              )
          }
      }

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(EpisodeFilter.allCases) { option in
            let selected = episodeFilter == option
            Button {
              if reduceMotion {
                episodeFilter = option
              } else {
                withAnimation(.easeInOut(duration: 0.16)) {
                  episodeFilter = option
                }
              }
            } label: {
              Text(option.rawValue)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(
                  selected
                    ? Color.white
                    : heroPrimaryTextColor.opacity(isLight ? 0.78 : 0.82)
                )
                .padding(.horizontal, 13)
                .padding(.vertical, 6.5)
                .background {
                  if selected {
                    Capsule().fill(appearance.accentColor)
                  } else {
                    Capsule()
                      .fill(
                        isLight ? Color.white.opacity(0.62) : Color.white.opacity(0.10)
                      )
                      .overlay {
                        Capsule()
                          .strokeBorder(
                            isLight ? Color.black.opacity(0.07) : Color.white.opacity(0.14),
                            lineWidth: 0.6
                          )
                      }
                  }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-subscribe-files-filter-\(option.rawValue)")
          }
        }
      }
    }
  }

  // MARK: - 3. 沉浸式半透明分集文件卡片列表

  @ViewBuilder
  private var episodesListSection: some View {
    if sortedEpisodes.isEmpty {
      immersiveGlassContainer(cornerRadius: 18, padding: 18, prominence: .standard) {
        VStack(spacing: 8) {
          Image(systemName: "doc.text.magnifyingglass")
            .font(.title2)
            .foregroundStyle(heroSecondaryTextColor)
          Text("暂无文件覆盖记录")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(heroPrimaryTextColor)
          Text("订阅触发下载或入库整理后，将在此处按集展示关联文件。")
            .font(.caption)
            .foregroundStyle(heroSecondaryTextColor)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
      }
    } else if filteredEpisodes.isEmpty {
      immersiveGlassContainer(cornerRadius: 18, padding: 18, prominence: .standard) {
        VStack(spacing: 8) {
          Image(systemName: "line.3.horizontal.decrease.circle")
            .font(.title3)
            .foregroundStyle(heroSecondaryTextColor)
          Text("当前筛选条件下暂无匹配集数")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(heroSecondaryTextColor)
        }
        .frame(maxWidth: .infinity, minHeight: 92)
      }
    } else {
      LazyVStack(spacing: 11) {
        ForEach(filteredEpisodes, id: \.number) { entry in
          episodeFileCard(number: entry.number, info: entry.info)
        }
      }
    }
  }

  private func episodeFileCard(number: Int, info: NativeSubscribeEpisodeFilesDTO) -> some View {
    let codeLabel = number == 0 ? "电影" : String(format: "E%02d", number)
    let rawTitle = info.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let episodeTitle =
      !rawTitle.isEmpty
      ? rawTitle
      : (number == 0 ? fallbackTitle : "第 \(number) 集")
    let status = coverageStatus(for: info)
    let source = resolvedMediaSource
    let backdropRef = Self.resolveMediaArtwork(info.backdrop, source: source, tmdbSize: "w500")
    let hasFiles = fileMode == .download ? !info.download.isEmpty : !info.library.isEmpty

    return immersiveGlassContainer(cornerRadius: 18, padding: 13, prominence: .standard) {
      VStack(alignment: .leading, spacing: hasFiles ? 11 : 8) {
        HStack(alignment: .center, spacing: 10) {
          if let backdropRef {
            NativeMediaArtwork(
              session: session, reference: backdropRef, role: .backdrop, maximumWidth: 280
            )
            .frame(width: 72, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                  colorScheme == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.16),
                  lineWidth: 0.5
                )
            }
          }

          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text(codeLabel)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(
                  colorScheme == .light
                    ? appearance.accentColor : appearance.accentColor.opacity(0.96)
                )
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                  appearance.accentColor.opacity(colorScheme == .light ? 0.14 : 0.22),
                  in: Capsule()
                )

              Text(episodeTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(heroPrimaryTextColor)
                .lineLimit(1)
            }
            if let desc = info.description?.trimmingCharacters(in: .whitespacesAndNewlines),
              !desc.isEmpty
            {
              Text(desc)
                .font(.caption)
                .foregroundStyle(heroSecondaryTextColor)
                .lineLimit(2)
            }
          }
          Spacer(minLength: 6)
          heroMetadataChip(status.label, tint: status.tint)
        }

        if hasFiles {
          Divider()
            .overlay(
              colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.10)
            )
        }

        if fileMode == .download {
          if info.download.isEmpty {
            HStack(spacing: 5) {
              Image(systemName: "tray")
                .font(.caption2)
              Text("暂无下载种子文件记录")
                .font(.caption)
            }
            .foregroundStyle(heroSecondaryTextColor.opacity(0.85))
          } else {
            VStack(alignment: .leading, spacing: 10) {
              ForEach(Array(info.download.enumerated()), id: \.offset) { idx, dl in
                if idx > 0 {
                  Divider()
                    .overlay(
                      colorScheme == .light ? Color.black.opacity(0.06) : Color.white.opacity(0.08)
                    )
                }
                downloadEntryView(dl)
              }
            }
          }
        } else {
          if info.library.isEmpty {
            HStack(spacing: 5) {
              Image(systemName: "film.stack")
                .font(.caption2)
              Text("暂无已入库媒体文件")
                .font(.caption)
            }
            .foregroundStyle(heroSecondaryTextColor.opacity(0.85))
          } else {
            VStack(alignment: .leading, spacing: 10) {
              ForEach(Array(info.library.enumerated()), id: \.offset) { idx, lib in
                if idx > 0 {
                  Divider()
                    .overlay(
                      colorScheme == .light ? Color.black.opacity(0.06) : Color.white.opacity(0.08)
                    )
                }
                libraryEntryView(
                  lib, episodeTitle: "\(codeLabel) · \(episodeTitle)", backdrop: backdropRef)
              }
            }
          }
        }
      }
    }
    .accessibilityIdentifier("native-subscribe-files-ep-\(number)")
  }

  private func downloadEntryView(_ item: NativeSubscribeDownloadFileDTO) -> some View {
    let resolution = Self.extractResolution(from: [item.torrentTitle, item.filePath])
    return VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 7) {
        if let resolution {
          heroMetadataChip(resolution, tint: appearance.accentColor)
        }
        if let site = item.siteName?.trimmingCharacters(in: .whitespacesAndNewlines), !site.isEmpty
        {
          heroMetadataChip(site, tint: NativeTheme.cyan)
        }
        if let downloader = item.downloader?.trimmingCharacters(in: .whitespacesAndNewlines),
          !downloader.isEmpty
        {
          HStack(spacing: 4) {
            NativeBrandIcon(kind: .downloader, type: downloader, size: 16, cornerRadius: 4)
            Text(downloader)
              .font(.caption2.weight(.medium))
              .foregroundStyle(heroPrimaryTextColor.opacity(0.88))
          }
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(subtleChipFill, in: Capsule())
        }
        Spacer(minLength: 0)
      }

      if let torrent = item.torrentTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
        !torrent.isEmpty
      {
        Text(torrent)
          .font(.caption.weight(.medium))
          .foregroundStyle(heroPrimaryTextColor.opacity(0.92))
          .lineLimit(2)
      }

      if let hash = item.hash?.trimmingCharacters(in: .whitespacesAndNewlines), !hash.isEmpty {
        Text("HASH · \(hash)")
          .font(.caption2.monospaced())
          .foregroundStyle(heroSecondaryTextColor)
          .lineLimit(1)
          .truncationMode(.middle)
      }

      if let path = item.filePath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
        pathRow(path)
      }
    }
  }

  /// 媒体库文件保持原始引用用于操作，名称和品牌从公开实例选项解析。
  private func libraryEntryView(
    _ item: NativeSubscribeLibraryFileDTO, episodeTitle: String, backdrop: String?
  ) -> some View {
    let resolution = Self.extractResolution(from: [item.filePath])
    let reference =
      (item.storage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
      ? item.storage! : "local"
    let storage =
      storageOptions.first(where: { $0.value == reference })
      ?? storageOptions.first(where: { $0.type == reference })
    let storageLabel = storage?.title ?? reference
    let serverName = item.server?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let itemID = item.itemID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let canDirectPlay = !serverName.isEmpty && !itemID.isEmpty
    let path = item.filePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let webLink: URL? = {
      guard path.lowercased().hasPrefix("http://") || path.lowercased().hasPrefix("https://") else {
        return nil
      }
      return URL(string: path)
    }()

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 7) {
        if let resolution {
          heroMetadataChip(resolution, tint: appearance.accentColor)
        }
        if !serverName.isEmpty {
          HStack(spacing: 4) {
            NativeBrandIcon(
              kind: .mediaServer, type: item.serverType ?? serverName, size: 16, cornerRadius: 4)
            Text(serverName)
              .font(.caption2.weight(.medium))
              .foregroundStyle(heroPrimaryTextColor.opacity(0.88))
          }
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(subtleChipFill, in: Capsule())
        }
        HStack(spacing: 4) {
          NativeBrandIcon(
            kind: .storage, type: storage?.type ?? reference, size: 16, cornerRadius: 4)
          Text(storageLabel)
            .font(.caption2.weight(.medium))
            .foregroundStyle(heroPrimaryTextColor.opacity(0.88))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(subtleChipFill, in: Capsule())
        Spacer(minLength: 0)
      }

      if !path.isEmpty {
        Text(path)
          .font(.caption2.monospaced())
          .foregroundStyle(heroPrimaryTextColor.opacity(0.88))
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(colorScheme == .light ? Color.black.opacity(0.04) : Color.black.opacity(0.28))
              .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .strokeBorder(
                    colorScheme == .light ? Color.black.opacity(0.07) : Color.white.opacity(0.10),
                    lineWidth: 0.6
                  )
              }
          }
      }

      HStack(spacing: 8) {
        if !path.isEmpty {
          copyPathButton(path)
        }
        if let webLink {
          Button {
            UIApplication.shared.open(webLink)
          } label: {
            Label("打开链接", systemImage: "arrow.up.right.square")
              .font(.caption.weight(.semibold))
              .foregroundStyle(heroPrimaryTextColor)
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .background {
                Capsule()
                  .fill(subtleChipFill)
                  .overlay {
                    Capsule()
                      .strokeBorder(
                        colorScheme == .light
                          ? Color.black.opacity(0.08) : Color.white.opacity(0.14),
                        lineWidth: 0.6
                      )
                  }
              }
          }
          .buttonStyle(.plain)
        }
        Spacer(minLength: 0)
        if canDirectPlay {
          Button {
            Task {
              isLaunchingPlayback = true
              let artworkURL = NativeMediaPlaybackLauncher.proxiedArtworkURL(
                session: session, raw: backdrop)
              let err = await NativeMediaPlaybackLauncher.shared.playMediaServerItem(
                session: session,
                itemID: itemID,
                server: serverName,
                title: episodeTitle,
                artworkURL: artworkURL
              )
              isLaunchingPlayback = false
              if let err {
                bannerFeedback = (err, true)
              }
            }
          } label: {
            let playForeground = NativeTheme.onAccentForeground(
              for: appearance.accentColor, colorScheme: colorScheme)
            HStack(spacing: 4) {
              if isLaunchingPlayback {
                ProgressView().controlSize(.mini).tint(playForeground)
              } else {
                Image(systemName: "play.fill").font(.caption2.weight(.bold))
              }
              Text(L10n.text("立即播放")).font(.caption.weight(.semibold))
            }
            .foregroundStyle(playForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(appearance.accentColor, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(isLaunchingPlayback)
          .accessibilityIdentifier("native-subscribe-files-play-\(itemID)")
        }
      }
    }
  }

  private func pathRow(_ path: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(path)
        .font(.caption2.monospaced())
        .foregroundStyle(heroPrimaryTextColor.opacity(0.88))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(colorScheme == .light ? Color.black.opacity(0.04) : Color.black.opacity(0.28))
            .overlay {
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                  colorScheme == .light ? Color.black.opacity(0.07) : Color.white.opacity(0.10),
                  lineWidth: 0.6
                )
            }
        }
      HStack {
        copyPathButton(path)
        Spacer(minLength: 0)
      }
    }
  }

  private func copyPathButton(_ path: String) -> some View {
    Button {
      UIPasteboard.general.string = path
      bannerFeedback = ("已复制文件路径。", false)
    } label: {
      Label("复制路径", systemImage: "doc.on.doc")
        .font(.caption.weight(.semibold))
        .foregroundStyle(heroPrimaryTextColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background {
          Capsule()
            .fill(subtleChipFill)
            .overlay {
              Capsule()
                .strokeBorder(
                  colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.14),
                  lineWidth: 0.6
                )
            }
        }
    }
    .buttonStyle(.plain)
  }

  private func feedbackBanner(_ text: String, isError: Bool) -> some View {
    immersiveGlassContainer(cornerRadius: 16, padding: 11, prominence: .elevated) {
      HStack(spacing: 8) {
        Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
          .foregroundStyle(isError ? NativeTheme.warning : NativeTheme.success)
        Text(text)
          .font(.footnote)
          .foregroundStyle(heroPrimaryTextColor)
        Spacer(minLength: 0)
        Button {
          bannerFeedback = nil
        } label: {
          Image(systemName: "xmark")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(heroSecondaryTextColor)
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
      }
    }
    .accessibilityIdentifier("native-subscribe-files-feedback")
  }

  private var failureCard: some View {
    immersiveGlassContainer(cornerRadius: 18, padding: 16, prominence: .elevated) {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法读取订阅文件详情", systemImage: "exclamationmark.triangle")
          .font(.headline)
          .foregroundStyle(heroPrimaryTextColor)
        Button("重试") {
          Task { await load(force: true) }
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("native-subscribe-files-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: - 沉浸式半透明玻璃容器

  private enum GlassProminence {
    case elevated
    case standard
  }

  private var subtleChipFill: Color {
    colorScheme == .light ? Color.black.opacity(0.05) : Color.white.opacity(0.10)
  }

  /// 为沉浸式全幅海报底面调校的半透明玻璃容器：让底层柔焦海报色彩自然透出，同时维持高对比度文字清晰度。
  private func immersiveGlassContainer<Content: View>(
    cornerRadius: CGFloat,
    padding: CGFloat,
    prominence: GlassProminence,
    @ViewBuilder content: () -> Content
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let isLight = colorScheme == .light
    let isElevated = prominence == .elevated
    let borderColors: [Color] =
      isLight
      ? [
        .white.opacity(0.92),
        .black.opacity(0.07),
        appearance.accentColor.opacity(isElevated ? 0.16 : 0.08),
      ]
      : [
        .white.opacity(isElevated ? 0.22 : 0.15),
        .white.opacity(isElevated ? 0.06 : 0.035),
        .white.opacity(isElevated ? 0.11 : 0.07),
      ]

    return content()
      .padding(padding)
      .background {
        if reduceTransparency {
          shape.fill(
            isLight
              ? Color(red: 0.96, green: 0.96, blue: 0.98)
              : (appearance.pureBlackDark
                ? Color(red: 0.09, green: 0.09, blue: 0.11)
                : Color(red: 0.14, green: 0.14, blue: 0.18))
          )
        } else if isLight {
          ZStack {
            shape.fill(.ultraThinMaterial).opacity(isElevated ? 0.80 : 0.68)
            shape.fill(Color.white.opacity(isElevated ? 0.66 : 0.56))
          }
          .shadow(color: Color.black.opacity(0.06), radius: isElevated ? 10 : 6, y: 3)
        } else {
          ZStack {
            shape.fill(.ultraThinMaterial).opacity(isElevated ? 0.44 : 0.34)
            shape.fill(
              Color.black.opacity(
                appearance.pureBlackDark
                  ? (isElevated ? 0.58 : 0.50)
                  : (isElevated ? 0.34 : 0.28)
              )
            )
          }
        }
      }
      .clipShape(shape)
      .overlay {
        shape
          .strokeBorder(
            LinearGradient(
              colors: borderColors,
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            ),
            lineWidth: isElevated ? 0.75 : 0.6
          )
          .allowsHitTesting(false)
      }
  }

  // MARK: - 网络请求与解析工具

  /// 公开选项仅用于展示，失败时保留原引用，不读取或保存存储凭据。
  private func loadStorageOptions() async {
    guard let endpoint = try? APIEndpoint(path: ["storage", "options"]),
      let loaded = try? await session.request(endpoint, as: [NativeStorageOption].self).value,
      !Task.isCancelled
    else { return }
    storageOptions = loaded
  }

  /// 刷新订阅文件统计和文件列表，不重写文件保存的存储身份。
  private func load(force: Bool) async {
    if payload == nil || force {
      isLoading = true
    }
    loadFailed = false
    defer { isLoading = false }

    do {
      var targetID = resolvedSubscribeID ?? initialSubscribeID ?? 0
      if targetID <= 0, let lookup = mediaLookup {
        targetID = try await lookupSubscribeID(lookup) ?? 0
        if targetID > 0 {
          resolvedSubscribeID = targetID
        }
      }
      guard targetID > 0 else {
        loadFailed = true
        return
      }
      let endpoint = try APIEndpoint(path: ["subscribe", "files", String(targetID)])
      let loaded = try await session.request(
        endpoint, as: NativeSubscribeFilesPayload.self, requiring: .init(category: .subscribe)
      ).value
      try Task.checkCancellation()
      payload = loaded
      if !hasAutoSelectedMode {
        hasAutoSelectedMode = true
        let dlCount = loaded.episodes.values.reduce(0) { $0 + $1.download.count }
        let libCount = loaded.episodes.values.reduce(0) { $0 + $1.library.count }
        if dlCount == 0 && libCount > 0 {
          fileMode = .library
        }
      }
    } catch is CancellationError {
      return
    } catch {
      if payload == nil {
        loadFailed = true
      } else {
        bannerFeedback = ("刷新文件详情失败，请稍后重试。", true)
      }
    }
  }

  private func lookupSubscribeID(_ lookup: NativeSubscribeMediaLookup) async throws -> Int? {
    struct LookupRecord: Decodable, Sendable {
      let id: Int?
    }
    var query: [URLQueryItem] = [
      URLQueryItem(name: "media_source", value: lookup.mediaSource)
    ]
    if let season = lookup.season, lookup.type == "电视剧" {
      query.append(URLQueryItem(name: "season", value: String(season)))
    }
    if let title = lookup.title, !title.isEmpty {
      query.append(URLQueryItem(name: "title", value: title))
    }
    if let year = lookup.year, !year.isEmpty {
      query.append(URLQueryItem(name: "year", value: year))
    }
    if !lookup.type.isEmpty {
      query.append(URLQueryItem(name: "mtype", value: lookup.type))
    }
    let endpoint = try APIEndpoint(path: ["subscribe", "media", lookup.mediaID], query: query)
    let record = try await session.request(
      endpoint, as: LookupRecord.self, requiring: .init(category: .subscribe)
    ).value
    return (record.id ?? 0) > 0 ? record.id : nil
  }

  nonisolated private static func extractResolution(from candidates: [String?]) -> String? {
    let joined = candidates.compactMap { $0 }.joined(separator: " ").uppercased()
    guard !joined.isEmpty else { return nil }
    if joined.contains("2160P") || joined.contains("4K") || joined.contains("UHD") {
      return "4K"
    }
    if joined.contains("1080P") || joined.contains("1080I") {
      return "1080P"
    }
    if joined.contains("720P") {
      return "720P"
    }
    if joined.contains("480P") || joined.contains("576P") {
      return "SD"
    }
    return nil
  }

  nonisolated private static func resolveMediaArtwork(
    _ raw: String?, source: String?, tmdbSize: String
  ) -> String? {
    NativeMediaDetailPage.resolveArtwork(raw, source: source, tmdbSize: tmdbSize)
  }
}

/// 监听订阅文件详情弹窗垂直滚动位移（iOS 18+ 原生 `onScrollGeometryChange`，旧版静默保持首屏状态）。
private struct SubscribeFilesScrollObservation: ViewModifier {
  @Binding var offset: CGFloat

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 18, *) {
      content.onScrollGeometryChange(for: CGFloat.self) { geometry in
        let raw = -(geometry.contentOffset.y + geometry.contentInsets.top)
        let clamped = max(min(raw, 200), -520)
        return (clamped * 2).rounded() / 2
      } action: { _, value in
        if abs(offset - value) >= 0.5 {
          offset = value
        }
      }
    } else {
      content
    }
  }
}

// MARK: - 解码 DTO

private struct NativeSubscribeFilesPayload: Decodable, Sendable {
  let subscribe: NativeSubscribeFilesHeaderDTO?
  let episodes: [Int: NativeSubscribeEpisodeFilesDTO]

  private enum CodingKeys: String, CodingKey {
    case subscribe, episodes
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    subscribe = try? container.decodeIfPresent(
      NativeSubscribeFilesHeaderDTO.self, forKey: .subscribe)
    let rawDict =
      (try? container.decodeIfPresent(
        [String: NativeSubscribeEpisodeFilesDTO].self, forKey: .episodes)) ?? [:]
    var parsed: [Int: NativeSubscribeEpisodeFilesDTO] = [:]
    for (key, value) in rawDict {
      if let ep = Int(key) {
        parsed[ep] = value
      }
    }
    episodes = parsed
  }
}

private struct NativeSubscribeFilesHeaderDTO: Decodable, Sendable {
  let id: Int?
  let name: String?
  let year: String?
  let type: String?
  let season: Int?
  let poster: String?
  let backdrop: String?
  let mediaSource: String?
  let mediaID: String?
  let state: String?
  let totalEpisode: Int?
  let lackEpisode: Int?
  let completedEpisode: Int?
  let bestVersion: Int?

  private enum CodingKeys: String, CodingKey {
    case id, name, year, type, season, poster, backdrop, state
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case totalEpisode = "total_episode"
    case lackEpisode = "lack_episode"
    case completedEpisode = "completed_episode"
    case bestVersion = "best_version"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try? c.decodeIfPresent(Int.self, forKey: .id)
    name = try? c.decodeIfPresent(String.self, forKey: .name)
    year = try? c.decodeIfPresent(String.self, forKey: .year)
    type = try? c.decodeIfPresent(String.self, forKey: .type)
    season = try? c.decodeIfPresent(Int.self, forKey: .season)
    poster = try? c.decodeIfPresent(String.self, forKey: .poster)
    backdrop = try? c.decodeIfPresent(String.self, forKey: .backdrop)
    mediaSource = try? c.decodeIfPresent(String.self, forKey: .mediaSource)
    mediaID = try? c.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .mediaID)?.value
    state = try? c.decodeIfPresent(String.self, forKey: .state)
    totalEpisode = try? c.decodeIfPresent(Int.self, forKey: .totalEpisode)
    lackEpisode = try? c.decodeIfPresent(Int.self, forKey: .lackEpisode)
    completedEpisode = try? c.decodeIfPresent(Int.self, forKey: .completedEpisode)
    bestVersion =
      (try? c.decodeIfPresent(Int.self, forKey: .bestVersion))
      ?? ((try? c.decodeIfPresent(Bool.self, forKey: .bestVersion)) == true ? 1 : 0)
  }
}

private struct NativeSubscribeEpisodeFilesDTO: Decodable, Sendable {
  let title: String?
  let description: String?
  let backdrop: String?
  let download: [NativeSubscribeDownloadFileDTO]
  let library: [NativeSubscribeLibraryFileDTO]

  private enum CodingKeys: String, CodingKey {
    case title, description, backdrop, download, library
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    title = try? c.decodeIfPresent(String.self, forKey: .title)
    description = try? c.decodeIfPresent(String.self, forKey: .description)
    backdrop = try? c.decodeIfPresent(String.self, forKey: .backdrop)
    download =
      (try? c.decodeIfPresent([NativeSubscribeDownloadFileDTO].self, forKey: .download)) ?? []
    library =
      (try? c.decodeIfPresent([NativeSubscribeLibraryFileDTO].self, forKey: .library)) ?? []
  }
}

private struct NativeSubscribeDownloadFileDTO: Decodable, Sendable {
  let torrentTitle: String?
  let siteName: String?
  let downloader: String?
  let hash: String?
  let filePath: String?

  private enum CodingKeys: String, CodingKey {
    case downloader, hash
    case torrentTitle = "torrent_title"
    case siteName = "site_name"
    case filePath = "file_path"
  }
}

private struct NativeSubscribeLibraryFileDTO: Decodable, Sendable {
  let storage: String?
  let filePath: String?
  let server: String?
  let serverType: String?
  let itemID: String?

  private enum CodingKeys: String, CodingKey {
    case storage, server
    case filePath = "file_path"
    case serverType = "server_type"
    case itemID = "itemid"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    storage = try? c.decodeIfPresent(String.self, forKey: .storage)
    filePath = try? c.decodeIfPresent(String.self, forKey: .filePath)
    server = try? c.decodeIfPresent(String.self, forKey: .server)
    serverType = try? c.decodeIfPresent(String.self, forKey: .serverType)
    itemID = try? c.decodeIfPresent(MediaServerFlexibleScalar.self, forKey: .itemID)?.value
  }
}
