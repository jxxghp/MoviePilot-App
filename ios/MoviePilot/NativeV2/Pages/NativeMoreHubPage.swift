import Foundation
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生「更多」工作台（方案 B：非对称 Bento 拼图 + 品牌紫扩展双卡 + 3×2 极简图标坞）。
/// 与「我的」实时仪表盘职责完全解耦，专注高频工作台入口、清晰视觉层次与完整 RBAC 权限兼容。
@MainActor
struct NativeMoreHubPage: View {
  let snapshot: NativeSessionSnapshot
  let currentLanguage: AppLanguage
  let onNavigate: (NativeWorkspaceDestination) -> Void
  let onOpenSettings: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var containerWidth: CGFloat = 0

  /// 系统工具图标项描述。
  private struct ToolDockItem: Identifiable {
    let id: String
    let title: String
    let accessibilitySummary: String
    let symbol: String
    let tint: Color
    let action: () -> Void
  }

  /// 扩展区特色双卡描述。
  private struct FeatureCardItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let action: () -> Void
  }

  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }

  private var isDark: Bool {
    colorScheme == .dark
  }

  private var canDiscover: Bool {
    snapshot.user.allows(.init(category: .discovery))
  }

  private var canSearchResources: Bool {
    snapshot.user.allows(.init(category: .search)) && policyStore.isResourceSearchEnabled
  }

  private var canManageDownloads: Bool {
    snapshot.user.isSuperuser || snapshot.user.allows(.init(category: .manage))
  }

  private var featureCards: [FeatureCardItem] {
    var list: [FeatureCardItem] = []
    if snapshot.user.isSuperuser {
      list.append(
        FeatureCardItem(
          id: "native-overflow-plugin-market",
          title: "插件中心",
          subtitle: "已安装 · 市场",
          symbol: "puzzlepiece.extension.fill",
          tint: appearance.accentColor
        ) { onNavigate(.pluginMarket) }
      )
    }
    if canManageDownloads {
      list.append(
        FeatureCardItem(
          id: "native-workspace-workflows",
          title: "工作流",
          subtitle: "节点自动化",
          symbol: "flowchart.fill",
          tint: Color(red: 0.43, green: 0.46, blue: 0.96)
        ) { onNavigate(.workflows) }
      )
    }
    return list
  }

  private var toolDockItems: [ToolDockItem] {
    var list: [ToolDockItem] = []
    if snapshot.user.isSuperuser {
      list.append(
        ToolDockItem(
          id: "native-shortcut-系统检查",
          title: "系统检查",
          accessibilitySummary: "组件健康与运行状态",
          symbol: "checkmark.shield.fill",
          tint: NativeTheme.success
        ) { onNavigate(.diagnostics(.health)) }
      )
      list.append(
        ToolDockItem(
          id: "native-shortcut-定时服务",
          title: "定时服务",
          accessibilitySummary: "后台任务查看与触发",
          symbol: "clock.fill",
          tint: NativeTheme.info
        ) { onNavigate(.diagnostics(.scheduler)) }
      )
      list.append(
        ToolDockItem(
          id: "native-shortcut-实时日志",
          title: "实时日志",
          accessibilitySummary: "结构化查看与级别过滤",
          symbol: "terminal.fill",
          tint: NativeTheme.cyan
        ) { onNavigate(.diagnostics(.liveLog)) }
      )
      list.append(
        ToolDockItem(
          id: "native-shortcut-词表",
          title: "词表管理",
          accessibilitySummary: "识别词、屏蔽词与规则",
          symbol: "book.closed.fill",
          tint: NativeTheme.brand
        ) { onNavigate(.diagnostics(.words)) }
      )
    }
    if canDiscover || snapshot.user.isSuperuser {
      list.append(
        ToolDockItem(
          id: "native-shortcut-识别与规则",
          title: "识别规则",
          accessibilitySummary: "名称识别与规则验证",
          symbol: "text.magnifyingglass",
          tint: NativeTheme.info
        ) { onNavigate(.diagnostics(.ruleTest)) }
      )
    }
    if snapshot.user.isSuperuser {
      list.append(
        ToolDockItem(
          id: "native-shortcut-网络测试",
          title: "网络测试",
          accessibilitySummary: "自动测速与连通检测",
          symbol: "network",
          tint: NativeTheme.cyan
        ) { onNavigate(.diagnostics(.nettest)) }
      )
    }
    return list
  }

  var body: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let maxCanvasWidth: CGFloat =
      resolvedWidth >= 980 ? 960 : (resolvedWidth >= 680 ? 820 : 720)
    let dockColumnCount: Int =
      dynamicTypeSize.isAccessibilitySize ? 2 : (resolvedWidth >= 820 ? 6 : 3)
    let dockColumns = Array(
      repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
      count: dockColumnCount
    )

    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          // 1. 顶部非对称 Bento 拼图（核心资源与媒体流转）
          mediaBentoSection

          // 2. 中段品牌紫扩展双卡（插件中心 + 工作流）
          if !featureCards.isEmpty {
            featureDuoSection
          }

          // 3. 底部 3×2 极简图标坞（系统工具）
          if !toolDockItems.isEmpty {
            systemToolsDockSection(columns: dockColumns)
          }
        }
        .frame(maxWidth: maxCanvasWidth, alignment: .leading)
        .padding(.horizontal, NativeDeviceLayout.horizontalMargin(for: resolvedWidth))
        .padding(.top, 12)
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity)
      }
      .nativeTrackContainerWidth($containerWidth)
      .scrollIndicators(.hidden)
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-more-scroll")
    }
    .navigationTitle(t("更多"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(action: onOpenSettings) {
          Image(systemName: "gearshape")
        }
        .tint(.primary)
        .accessibilityLabel(t("设置"))
        .accessibilityIdentifier("native-more-settings-btn")
      }
    }
  }

  // MARK: - 1. 顶部非对称 Bento 拼图

  @ViewBuilder
  private var mediaBentoSection: some View {
    if canSearchResources && canManageDownloads {
      VStack(spacing: 12) {
        if dynamicTypeSize.isAccessibilitySize {
          resourcesHeroCard(minHeight: 112)
          compactHorizontalBentoCard(
            id: "native-workspace-downloads",
            title: "下载管理",
            symbol: "arrow.down.circle.fill",
            tint: NativeTheme.info,
            height: 64
          ) { onNavigate(.downloads) }
          compactHorizontalBentoCard(
            id: "native-workspace-files",
            title: "文件管理",
            symbol: "folder.fill",
            tint: Color(red: 0.36, green: 0.72, blue: 0.98),
            height: 64
          ) { onNavigate(.files) }
        } else {
          HStack(alignment: .top, spacing: 12) {
            resourcesHeroCard(minHeight: 148)
              .frame(maxWidth: .infinity)

            VStack(spacing: 12) {
              compactHorizontalBentoCard(
                id: "native-workspace-downloads",
                title: "下载管理",
                symbol: "arrow.down.circle.fill",
                tint: NativeTheme.info,
                height: 68
              ) { onNavigate(.downloads) }

              compactHorizontalBentoCard(
                id: "native-workspace-files",
                title: "文件管理",
                symbol: "folder.fill",
                tint: Color(red: 0.36, green: 0.72, blue: 0.98),
                height: 68
              ) { onNavigate(.files) }
            }
            .frame(maxWidth: .infinity)
          }
        }

        historyStripCard
      }
    } else if canManageDownloads {
      VStack(spacing: 12) {
        if policyStore.isResourceSearchEnabled {
          HStack(alignment: .top, spacing: 12) {
            compactHorizontalBentoCard(
              id: "native-workspace-downloads",
              title: "下载管理",
              symbol: "arrow.down.circle.fill",
              tint: NativeTheme.info,
              height: 68
            ) { onNavigate(.downloads) }
            .frame(maxWidth: .infinity)

            compactHorizontalBentoCard(
              id: "native-workspace-files",
              title: "文件管理",
              symbol: "folder.fill",
              tint: Color(red: 0.36, green: 0.72, blue: 0.98),
              height: 68
            ) { onNavigate(.files) }
            .frame(maxWidth: .infinity)
          }
        } else {
          compactHorizontalBentoCard(
            id: "native-workspace-files",
            title: "文件管理",
            symbol: "folder.fill",
            tint: Color(red: 0.36, green: 0.72, blue: 0.98),
            height: 64
          ) { onNavigate(.files) }
        }
        historyStripCard
      }
    } else if canSearchResources {
      resourcesHeroCard(minHeight: 112)
    }
  }

  /// 左侧双高主卡：站点资源（严格跟随当前主题强调色平涂渐染 + 右下角低对比搜索水印）。
  private func resourcesHeroCard(minHeight: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    let heroAccent = appearance.accentColor
    return Button {
      onNavigate(.resources)
    } label: {
      ZStack(alignment: .bottomTrailing) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 56, weight: .regular))
          .foregroundStyle(heroAccent.opacity(isDark ? 0.16 : 0.11))
          .offset(x: -6, y: -4)
          .allowsHitTesting(false)
          .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 0) {
          ZStack {
            Circle()
              .fill(heroAccent.opacity(isDark ? 0.88 : 0.16))
            Image(systemName: "magnifyingglass")
              .font(.system(size: 18, weight: .bold))
              .foregroundStyle(isDark ? Color.white : heroAccent)
          }
          .frame(width: 42, height: 42)
          .accessibilityHidden(true)

          Spacer(minLength: 16)

          VStack(alignment: .leading, spacing: 3) {
            Text(t("站点资源"))
              .font(.headline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
              .minimumScaleFactor(0.86)

            Text(t("多站检索"))
              .font(.caption.weight(.medium))
              .foregroundStyle(heroAccent.opacity(isDark ? 0.92 : 0.92))
              .lineLimit(1)
          }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
      }
      .background {
        bentoCardSurface(shape: shape, tint: heroAccent, tintStrength: isDark ? 0.24 : 0.12)
      }
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(
          heroAccent.opacity(isDark ? 0.30 : 0.22),
          lineWidth: 0.75
        )
        .allowsHitTesting(false)
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(t("站点资源"))，\(t("多站检索"))")
    .accessibilityIdentifier("native-workspace-resources")
  }

  /// 右侧双叠紧凑横卡（站点资源 / 文件管理）。
  private func compactHorizontalBentoCard(
    id: String,
    title: String,
    symbol: String,
    tint: Color,
    height: CGFloat,
    action: @escaping () -> Void
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    return Button(action: action) {
      HStack(spacing: 11) {
        Image(systemName: symbol)
          .font(.system(size: 21, weight: .semibold))
          .foregroundStyle(tint)
          .frame(width: 28, height: 28)
          .accessibilityHidden(true)

        Text(t(title))
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .minimumScaleFactor(0.85)

        Spacer(minLength: 4)

        Image(systemName: "chevron.right")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.secondary.opacity(0.55))
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 14)
      .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
      .background {
        bentoCardSurface(shape: shape, tint: nil, tintStrength: 0)
      }
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(
          isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06),
          lineWidth: 0.75
        )
        .allowsHitTesting(false)
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(t(title))
    .accessibilityIdentifier(id)
  }

  /// 整理历史全宽轻横条。
  private var historyStripCard: some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    let stripTint = NativeTheme.info
    return Button {
      onNavigate(.history)
    } label: {
      HStack(spacing: 12) {
        Image(systemName: "clock.arrow.circlepath")
          .font(.system(size: 20, weight: .semibold))
          .foregroundStyle(stripTint)
          .frame(width: 28, height: 28)
          .accessibilityHidden(true)

        Text(t("整理历史"))
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)

        Spacer(minLength: 8)

        Text(t("入库与重整理"))
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)

        Image(systemName: "chevron.right")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.secondary.opacity(0.55))
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
      .background {
        bentoCardSurface(
          shape: shape, tint: appearance.accentColor, tintStrength: isDark ? 0.06 : 0.04)
      }
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(
          isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06),
          lineWidth: 0.75
        )
        .allowsHitTesting(false)
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      String(
        format: t("%@，%@"), locale: Locale(identifier: currentLanguage.rawValue),
        t("整理历史"), t("入库与重整理")))
    .accessibilityIdentifier("native-workspace-history")
  }

  // MARK: - 2. 中段品牌紫扩展双卡

  private var featureDuoSection: some View {
    Group {
      if dynamicTypeSize.isAccessibilitySize || featureCards.count == 1 {
        VStack(spacing: 12) {
          ForEach(featureCards) { item in
            featureAccentCard(item)
          }
        }
      } else {
        HStack(spacing: 12) {
          ForEach(featureCards) { item in
            featureAccentCard(item)
              .frame(maxWidth: .infinity)
          }
        }
      }
    }
  }

  private func featureAccentCard(_ item: FeatureCardItem) -> some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    return Button(action: item.action) {
      HStack(spacing: 11) {
        ZStack {
          RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(item.tint.opacity(isDark ? 0.30 : 0.14))
            .overlay {
              RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(item.tint.opacity(isDark ? 0.42 : 0.22), lineWidth: 0.6)
            }
          Image(systemName: item.symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(isDark ? Color.white.opacity(0.94) : item.tint)
        }
        .frame(width: 38, height: 38)
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 2.5) {
          Text(t(item.title))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.86)

          Text(t(item.subtitle))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }

        Spacer(minLength: 2)
      }
      .padding(.horizontal, 13)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
      .background {
        bentoCardSurface(shape: shape, tint: item.tint, tintStrength: isDark ? 0.22 : 0.10)
      }
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(
          item.tint.opacity(isDark ? 0.28 : 0.20),
          lineWidth: 0.75
        )
        .allowsHitTesting(false)
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(t(item.title))，\(t(item.subtitle))")
    .accessibilityIdentifier(item.id)
  }

  // MARK: - 3. 底部 3×2 系统工具极简图标坞

  private func systemToolsDockSection(columns: [GridItem]) -> some View {
    let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    return VStack(alignment: .leading, spacing: 10) {
      Text(t("系统工具"))
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isHeader)

      LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
        ForEach(toolDockItems) { item in
          toolDockButton(item)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 18)
      .background {
        bentoCardSurface(shape: shape, tint: nil, tintStrength: 0)
      }
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(
          isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06),
          lineWidth: 0.75
        )
        .allowsHitTesting(false)
      }
    }
    .padding(.top, 4)
  }

  private func toolDockButton(_ item: ToolDockItem) -> some View {
    Button(action: item.action) {
      VStack(spacing: 8) {
        ZStack {
          RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(item.tint.opacity(isDark ? 0.22 : 0.13))
            .overlay {
              RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(item.tint.opacity(isDark ? 0.36 : 0.22), lineWidth: 0.75)
            }
          Image(systemName: item.symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(item.tint)
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)

        Text(t(item.title))
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary.opacity(0.92))
          .lineLimit(1)
          .minimumScaleFactor(0.84)
      }
      .frame(maxWidth: .infinity, minHeight: 68)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(t(item.title))，\(t(item.accessibilitySummary))")
    .accessibilityIdentifier(item.id)
  }

  // MARK: - 公共纯平面通透基底

  @ViewBuilder
  private func bentoCardSurface(
    shape: RoundedRectangle,
    tint: Color?,
    tintStrength: Double
  ) -> some View {
    ZStack {
      if isDark {
        shape.fill(Color.white.opacity(appearance.pureBlackDark ? 0.065 : 0.095))
      } else {
        shape.fill(Color.white.opacity(0.76))
      }
      if let tint, tintStrength > 0 {
        LinearGradient(
          colors: [
            tint.opacity(tintStrength),
            tint.opacity(tintStrength * 0.24),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      }
    }
  }
}
