import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotPluginForms
import MoviePilotSession
import SwiftUI

/// 原生插件管理主页面（对标十.7、十一.3、十一.4）：
/// 默认展示已安装插件，页面内不再展示市场/已安装切换栏和状态筛选条；
/// 右上角固定展示「插件市场」图标与「筛选/排序」图标，长按卡片提供完整运维与分身菜单。
@MainActor
struct NativePluginMarketPage: View {
  /// 已安装插件状态过滤（收纳于右上角菜单）。
  enum InstalledFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case running = "运行中"
    case stopped = "未启用"
    case updatable = "有更新"
    var id: String { rawValue }
  }

  /// 插件列表排序方式。
  enum SortMode: String, CaseIterable, Identifiable {
    case defaultOrder = "默认顺序"
    case latestPublished = "最新发布"
    case installsDesc = "安装量最高"
    case ratingDesc = "评分最高"
    case nameAsc = "名称排序"
    var id: String { rawValue }
  }

  let session: NativeSession

  @Environment(\.openURL) private var openURL
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var installedFilter: InstalledFilter = .all
  @State private var sortMode: SortMode = .defaultOrder
  @State private var installedPlugins: [NativeMarketPluginRecord] = []
  @State private var vueRemoteIDs: Set<String> = []
  @State private var installStats: [String: Int] = [:]
  @State private var ratings: [String: NativePluginRatingSummary] = [:]
  @State private var searchText = ""
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var reloadToken = 0
  @State private var mutatingID: String?
  @State private var completedUpdateIDs: Set<String> = []
  @State private var manualOrder: [String] = []
  @State private var orderEditor: InstalledOrderEditorTarget?
  @State private var marketSyncTask: Task<Void, Never>?

  @State private var activeDestination: MarketDestination?
  @State private var isDestinationPresented = false
  @State private var vueSheetTarget: VueSheetTarget?
  @State private var detailTarget: NativeMarketPluginRecord?
  @State private var versionHistoryTarget: NativeMarketPluginRecord?
  @State private var cloneTarget: NativeMarketPluginRecord?
  @State private var logTarget: NativeMarketPluginRecord?
  @State private var capabilitiesTarget: NativeMarketPluginRecord?
  @State private var dataSummaryTarget: NativeMarketPluginRecord?
  @State private var instanceManageTarget: NativeMarketPluginRecord?

  @State private var pendingInstall: NativeMarketPluginRecord?
  @State private var pendingReset: NativeMarketPluginRecord?
  @State private var pendingUninstall: NativeMarketPluginRecord?
  @State private var feedback: NativePluginMarketFeedback?
  @State private var containerWidth: CGFloat = 0
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// 合并单一导航目标，规避 iOS 16 `NavigationStack` 多个 `.navigationDestination(isPresented:)` 与内联 `Binding(get:set:)` 导致的属性图死循环卡死。
  private enum MarketDestination {
    case store
    case form(NativeInstalledPlugin)
    case dataPage(NativeMarketPluginRecord)
  }

  /// 打开排序时冻结可见插件和账号代次，等待确认时校验列表仍可合并。
  private struct InstalledOrderEditorTarget: Identifiable {
    let id = UUID()
    let items: [NativeMarketPluginRecord]
    let scope: NativeSessionScope
  }

  private struct VueSheetTarget: Identifiable {
    let plugin: NativeMarketPluginRecord
    let surface: NativeVuePluginWebContainer.Surface
    var id: String { "\(plugin.id)|\(surface == .config ? "config" : "data")" }
  }

  var body: some View {
    contentWithAlerts
  }

  private var scrollContent: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let columnCount = NativeDeviceLayout.cardGridCount(
      for: resolvedWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    return ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let feedback {
            feedbackBanner(feedback)
          }
          if isLoading && installedPlugins.isEmpty {
            NativeCardListSkeletonView(
              count: columnCount * 3,
              style: .pluginCard,
              columns: columnCount
            )
            .transition(.opacity)
          } else if loadFailed && installedPlugins.isEmpty {
            failureCard
          } else if filteredItems.isEmpty {
            emptyCard
          } else {
            let gridColumns = Array(
              repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columnCount)
            LazyVGrid(columns: gridColumns, spacing: 12) {
              ForEach(filteredItems) { plugin in
                installedPluginCard(plugin)
              }
            }
          }
        }
        .frame(maxWidth: resolvedWidth >= 740 ? 1180 : 820)
        .padding(.horizontal, NativeDeviceLayout.horizontalMargin(for: resolvedWidth))
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .nativeTrackContainerWidth($containerWidth)
      .scrollIndicators(.hidden)
      .refreshable { await loadInstalled(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-plugin-market-scroll")
    }
  }

  private var contentWithNavigation: some View {
    scrollContent
      .navigationTitle(L10n.text("插件"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .searchable(text: $searchText, prompt: L10n.text("搜索已安装插件、作者或标签"))
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            navigate(to: .store)
          } label: {
            Image(systemName: "storefront")
          }
          .tint(.primary)
          .accessibilityLabel(L10n.text("插件市场"))
          .accessibilityIdentifier("native-plugin-open-store")
        }
        ToolbarItem(placement: .topBarTrailing) {
          filterToolbarMenu
            .tint(.primary)
        }
      }
      .navigationDestination(isPresented: $isDestinationPresented) {
        if let activeDestination {
          switch activeDestination {
          case .store:
            NativePluginStorePage(
              session: session,
              refreshInstalledPlugins: {
                await loadInstalled(forceRefresh: true, syncMarketFromServer: false)
              }
            ) { updatedID, updatedSourceID in
              if let updatedID {
                recordPluginUpdated(id: updatedID, sourcePluginID: updatedSourceID)
              }
              reloadToken += 1
            }
          case .form(let plugin):
            NativePluginLazyFormDestination(session: session, plugin: plugin)
              .id(plugin.id)
          case .dataPage(let plugin):
            NativePluginDataPageView(
              session: session, pluginID: plugin.id, pluginName: plugin.displayName
            )
            .id(plugin.id)
          }
        }
      }
      .onChange(of: isDestinationPresented) { presented in
        if !presented {
          activeDestination = nil
        }
      }
      .sheet(item: $vueSheetTarget) { target in
        NativeVuePluginSheet(
          session: session,
          pluginID: target.plugin.id,
          pluginName: target.plugin.displayName,
          surface: target.surface,
          pluginHasPage: target.plugin.hasPage
        )
      }
      .sheet(item: $orderEditor) { editor in
        NativeInstalledPluginOrderSheet(items: editor.items) { editedIDs in
          savePluginOrder(editedIDs, editor: editor)
        }
      }
      .task(id: reloadToken) {
        manualOrder = UserDefaults.standard.stringArray(forKey: installedOrderKey) ?? []
        await loadInstalled(forceRefresh: reloadToken > 0)
      }
      .onChange(of: installedPlugins.map(\.id)) { ids in
        persistPluginOrder(InstalledPluginOrder.merge(saved: manualOrder, installed: ids))
      }
      .onDisappear {
        marketSyncTask?.cancel()
        marketSyncTask = nil
      }
  }

  private var contentWithSheets: some View {
    contentWithNavigation
      .sheet(item: $detailTarget) { plugin in
        NativePluginMarketDetailSheet(
          session: session,
          plugin: plugin,
          downloads: resolvedDownloads(for: plugin),
          ratingSummary: resolvedRating(for: plugin),
          onOpenVersionHistory: {
            detailTarget = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
              versionHistoryTarget = plugin
            }
          }
        ) { message in
          feedback = NativePluginMarketFeedback(isError: false, message: message)
          recordPluginUpdated(id: plugin.id, sourcePluginID: plugin.sourcePluginID)
          reloadToken += 1
        }
      }
      .sheet(item: $versionHistoryTarget) { plugin in
        NativePluginVersionHistorySheet(
          session: session,
          plugin: plugin,
          actionMode: .update
        ) { message in
          feedback = NativePluginMarketFeedback(isError: false, message: message)
          recordPluginUpdated(id: plugin.id, sourcePluginID: plugin.sourcePluginID)
          reloadToken += 1
        }
      }
      .sheet(item: $cloneTarget) { plugin in
        NativePluginCloneSheet(session: session, plugin: plugin) { message in
          feedback = NativePluginMarketFeedback(isError: false, message: message)
          reloadToken += 1
        }
      }
      .sheet(item: $logTarget) { plugin in
        NativePluginLogSheet(session: session, plugin: plugin)
      }
      .sheet(item: $capabilitiesTarget) { plugin in
        NativePluginCapabilitiesSheet(session: session, plugin: plugin)
      }
      .sheet(item: $dataSummaryTarget) { plugin in
        NativePluginDataSummarySheet(session: session, plugin: plugin)
      }
      .sheet(item: $instanceManageTarget) { plugin in
        NativePluginInstanceManageSheet(
          session: session,
          plugin: plugin,
          allInstalled: installedPlugins
        ) { message in
          feedback = NativePluginMarketFeedback(isError: false, message: message)
          reloadToken += 1
        }
      }
  }

  private var contentWithAlerts: some View {
    contentWithSheets
      .alert(
        "更新插件",
        isPresented: Binding(
          get: { pendingInstall != nil }, set: { if !$0 { pendingInstall = nil } }),
        presenting: pendingInstall
      ) { plugin in
        Button("确认更新") {
          Task { await updatePlugin(plugin) }
        }
        Button("取消", role: .cancel) {}
      } message: { plugin in
        Text("确认更新「\(plugin.displayName)」至最新版本吗？")
      }
      .alert(
        "重置插件",
        isPresented: Binding(get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }),
        presenting: pendingReset
      ) { plugin in
        Button("确认重置", role: .destructive) {
          Task { await resetPlugin(plugin) }
        }
        Button("取消", role: .cancel) {}
      } message: { plugin in
        Text("重置将清空「\(plugin.displayName)」的配置与本地数据，确认继续吗？")
      }
      .alert(
        "卸载插件",
        isPresented: Binding(
          get: { pendingUninstall != nil }, set: { if !$0 { pendingUninstall = nil } }),
        presenting: pendingUninstall
      ) { plugin in
        Button("确认卸载", role: .destructive) {
          Task { await uninstallPlugin(plugin) }
        }
        Button("取消", role: .cancel) {}
      } message: { plugin in
        Text("确认卸载插件「\(plugin.displayName)」吗？卸载后将停止相关后台任务。")
      }
  }

  /// 右上角过滤与排序菜单（收纳状态过滤、排序与刷新）。
  private var filterToolbarMenu: some View {
    Menu {
      Section(L10n.text("状态过滤")) {
        ForEach(InstalledFilter.allCases) { option in
          Button {
            installedFilter = option
          } label: {
            if installedFilter == option {
              Label(L10n.text(option.rawValue), systemImage: "checkmark")
            } else {
              Text(L10n.text(option.rawValue))
            }
          }
        }
      }
      Section(L10n.text("排序方式")) {
        ForEach(SortMode.allCases) { option in
          Button {
            sortMode = option
          } label: {
            if sortMode == option {
              Label(L10n.text(option.rawValue), systemImage: "checkmark")
            } else {
              Text(L10n.text(option.rawValue))
            }
          }
        }
      }
      Button {
        orderEditor = InstalledOrderEditorTarget(items: filteredItems, scope: session.scope)
      } label: {
        Label(L10n.text("调整插件顺序"), systemImage: "arrow.up.arrow.down")
      }
      .disabled(sortMode != .defaultOrder || filteredItems.count < 2)
      .accessibilityIdentifier("native-plugin-order-menu")
      Divider()
      Button {
        reloadToken += 1
      } label: {
        Label(L10n.text("刷新列表"), systemImage: "arrow.triangle.2.circlepath")
      }
    } label: {
      Image(
        systemName: installedFilter == .all
          ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
    }
    .accessibilityLabel(L10n.text("筛选与排序"))
    .accessibilityIdentifier("native-plugin-market-filter-menu")
  }

  private var filteredItems: [NativeMarketPluginRecord] {
    let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let matched = installedPlugins.filter { plugin in
      switch installedFilter {
      case .all: break
      case .running: guard plugin.isRunning else { return false }
      case .stopped: guard !plugin.isRunning else { return false }
      case .updatable: guard plugin.hasUpdate else { return false }
      }
      guard !trimmed.isEmpty else { return true }
      return plugin.displayName.lowercased().contains(trimmed)
        || plugin.id.lowercased().contains(trimmed)
        || plugin.summary.lowercased().contains(trimmed)
        || plugin.author.lowercased().contains(trimmed)
        || plugin.labels.contains(where: { $0.lowercased().contains(trimmed) })
    }
    switch sortMode {
    case .defaultOrder:
      let indexed = Dictionary(matched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      return InstalledPluginOrder.merge(saved: manualOrder, installed: matched.map(\.id))
        .compactMap { indexed[$0] }
    case .latestPublished:
      return matched.sorted { Self.compareLatestPublished($0, $1) }
    case .nameAsc:
      return matched.sorted {
        $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
      }
    case .installsDesc:
      return matched.sorted { resolvedDownloads(for: $0) > resolvedDownloads(for: $1) }
    case .ratingDesc:
      return matched.sorted {
        (resolvedRating(for: $0)?.averageRating ?? $0.averageRating)
          > (resolvedRating(for: $1)?.averageRating ?? $1.averageRating)
      }
    }
  }

  /// 顺序绑定实例地址及实际账号，换账号或重建服务时不继承其他列表。
  private var installedOrderKey: String {
    "installed-plugin-order|\(session.scope.userID)|\(session.instance.address.url.absoluteString)"
  }

  /// 只在原认证仍有效时写入当前实例的本机偏好。
  private func persistPluginOrder(_ ids: [String]) {
    guard (try? session.checkActive()) != nil, ids != manualOrder else { return }
    manualOrder = ids
    UserDefaults.standard.set(ids, forKey: installedOrderKey)
  }

  /// 隐藏、换页或更新中暂时缺席的插件继续占用原槽位。
  private func savePluginOrder(_ ids: [String], editor: InstalledOrderEditorTarget) {
    guard editor.scope == session.scope else { return }
    let order = InstalledPluginOrder.merge(
      saved: manualOrder, installed: installedPlugins.map(\.id))
    let visible = editor.items.map(\.id)
    persistPluginOrder(
      InstalledPluginOrder.replacingVisible(in: order, visible: visible, edited: ids))
  }

  /// 后端 `add_time` 表示在线目录逆序编号（正数且值越小代表越新发布；0 或未设置排在正数之后）。
  fileprivate static func compareLatestPublished(
    _ lhs: NativeMarketPluginRecord, _ rhs: NativeMarketPluginRecord
  ) -> Bool {
    let a = lhs.addTime
    let b = rhs.addTime
    if a > 0 && b > 0 && a != b { return a < b }
    if a > 0 && b <= 0 { return true }
    if a <= 0 && b > 0 { return false }
    return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
  }

  private func resolvedDownloads(for plugin: NativeMarketPluginRecord) -> Int {
    let byID = installStats[plugin.id] ?? installStats[plugin.id.lowercased()] ?? 0
    let bySource: Int
    if let src = plugin.sourcePluginID, !src.isEmpty {
      bySource = installStats[src] ?? installStats[src.lowercased()] ?? 0
    } else {
      bySource = 0
    }
    return max(plugin.installCount, max(byID, bySource))
  }

  private func resolvedRating(for plugin: NativeMarketPluginRecord) -> NativePluginRatingSummary? {
    if let found = ratings[plugin.id] ?? ratings[plugin.id.lowercased()] {
      return found
    }
    if let src = plugin.sourcePluginID, !src.isEmpty {
      return ratings[src] ?? ratings[src.lowercased()]
    }
    return nil
  }

  private func isVuePlugin(_ plugin: NativeMarketPluginRecord) -> Bool {
    if plugin.isVuePlugin { return true }
    if vueRemoteIDs.contains(plugin.id.lowercased()) { return true }
    if let src = plugin.sourcePluginID?.lowercased(), !src.isEmpty, vueRemoteIDs.contains(src) {
      return true
    }
    return false
  }

  /// 已安装插件卡片 + 显式 `···` 与完整长按运维菜单（含分身、关于与源绑定、日志、重载、运行能力、数据摘要、实例管理）。
  private func installedPluginCard(_ plugin: NativeMarketPluginRecord) -> some View {
    let isMutating = mutatingID == plugin.id
    let downloads = resolvedDownloads(for: plugin)
    let fetchedRating = resolvedRating(for: plugin)
    let effectiveRating = fetchedRating?.averageRating ?? plugin.averageRating
    return NativePluginCardSurface(
      session: session,
      plugin: plugin,
      isInstalledContext: true,
      isMutating: isMutating,
      downloads: downloads,
      effectiveRating: effectiveRating,
      onQuickUpdate: plugin.hasUpdate ? { pendingInstall = plugin } : nil,
      trailingMenu: AnyView(
        Menu {
          installedPluginMenuActions(plugin)
        } label: {
          Image(systemName: "ellipsis")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 30, height: 30)
            .background(NativeTheme.chipFill, in: Circle())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("更多操作"))
        .accessibilityIdentifier("native-installed-more-\(plugin.id)")
      )
    )
    .onTapGesture {
      guard mutatingID == nil else { return }
      if isVuePlugin(plugin) {
        vueSheetTarget = VueSheetTarget(
          plugin: plugin, surface: plugin.hasPage ? .dataPage : .config)
      } else if plugin.hasPage {
        navigate(to: .dataPage(plugin))
      } else {
        openForm(for: plugin)
      }
    }
    .contextMenu {
      installedPluginMenuActions(plugin)
    }
    .accessibilityIdentifier("native-installed-card-\(plugin.id)")
  }

  /// 已安装插件卡片共用的运维菜单项，供显式 `···` 按钮与长按菜单共享。
  @ViewBuilder
  private func installedPluginMenuActions(_ plugin: NativeMarketPluginRecord) -> some View {
    if plugin.hasPage {
      Button {
        DispatchQueue.main.async {
          if isVuePlugin(plugin) {
            vueSheetTarget = VueSheetTarget(plugin: plugin, surface: .config)
          } else {
            openForm(for: plugin)
          }
        }
      } label: {
        Label(L10n.text("设置"), systemImage: "slider.horizontal.3")
      }
    }
    Button {
      detailTarget = plugin
    } label: {
      Label(L10n.text("关于与源管理"), systemImage: "info.circle")
    }
    if !plugin.isInstance {
      Button {
        cloneTarget = plugin
      } label: {
        Label(L10n.text("创建分身"), systemImage: "plus.square.on.square")
      }
    }
    Button {
      versionHistoryTarget = plugin
    } label: {
      Label(L10n.text("版本历史"), systemImage: "clock.arrow.circlepath")
    }
    Button {
      logTarget = plugin
    } label: {
      Label(L10n.text("查看日志"), systemImage: "doc.plaintext")
    }
    if let homeURL = plugin.projectHomeURL {
      Button {
        openURL(homeURL)
      } label: {
        Label(L10n.text("项目主页"), systemImage: "safari")
      }
    }

    Menu {
      Button {
        Task { await reloadPlugin(plugin) }
      } label: {
        Label(L10n.text("重新加载插件"), systemImage: "arrow.clockwise")
      }
      Button {
        capabilitiesTarget = plugin
      } label: {
        Label(L10n.text("运行能力"), systemImage: "cpu")
      }
      Button {
        dataSummaryTarget = plugin
      } label: {
        Label(L10n.text("数据摘要"), systemImage: "cylinder.split.1x2")
      }
      Button {
        instanceManageTarget = plugin
      } label: {
        Label(L10n.text("实例管理"), systemImage: "square.stack.3d.up")
      }
    } label: {
      Label(L10n.text("高级运维"), systemImage: "wrench.and.screwdriver")
    }

    Divider()
    Button {
      pendingReset = plugin
    } label: {
      Label(L10n.text("重置插件"), systemImage: "arrow.counterclockwise")
    }
    Button(role: .destructive) {
      pendingUninstall = plugin
    } label: {
      Label(L10n.text("卸载插件"), systemImage: "trash")
    }
  }

  private func feedbackBanner(_ feedback: NativePluginMarketFeedback) -> some View {
    CinematicPanel(padding: 11) {
      HStack(spacing: 10) {
        Image(
          systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
        Text(feedback.message).font(.subheadline).foregroundStyle(.primary)
        Spacer(minLength: 0)
        Button {
          self.feedback = nil
        } label: {
          Image(systemName: "xmark").font(.caption.weight(.semibold))
            .foregroundStyle(.secondary).frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.plain)
      }
    }
    .accessibilityIdentifier("native-plugin-market-feedback")
  }

  private var emptyCard: some View {
    CinematicPanel {
      VStack(spacing: 12) {
        Image(systemName: "puzzlepiece.extension")
          .font(.largeTitle)
          .foregroundStyle(.secondary)
        Text(L10n.text(installedPlugins.isEmpty ? "尚未安装任何插件" : "暂无匹配的已安装插件"))
          .font(.headline)
        Button {
          navigate(to: .store)
        } label: {
          Label(L10n.text("前往插件市场探索"), systemImage: "storefront")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(
              NativeTheme.onAccentForeground(for: appearance.accentColor, colorScheme: colorScheme)
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background { Capsule().fill(appearance.accentColor) }
        }
        .buttonStyle(.borderless)
      }
      .frame(maxWidth: .infinity, minHeight: 170)
    }
  }

  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label(L10n.text("暂时无法载入插件列表"), systemImage: "exclamationmark.triangle")
          .font(.headline)
        Button(L10n.text("重试")) { reloadToken += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-plugin-market-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @discardableResult
  private func loadInstalled(forceRefresh: Bool = false, syncMarketFromServer: Bool = true) async
    -> Bool
  {
    let cacheKey = "plugins|installed"
    let marketCacheKey = "plugins|market"
    let remotesCacheKey = "plugins|remotes"
    if !forceRefresh,
      let cached: [NativeMarketPluginRecord] = NativePageDataCache.shared.get(
        cacheKey, session: session)
    {
      if let cachedMarket: [NativeMarketPluginRecord] = NativePageDataCache.shared.get(
        marketCacheKey, session: session)
      {
        let reconciled = Self.applyAuthoritativeMarket(installed: cached, market: cachedMarket)
        installedPlugins = reconciled
        if reconciled != cached {
          NativePageDataCache.shared.set(reconciled, for: cacheKey, session: session)
        }
      } else {
        installedPlugins = cached
        scheduleMarketUpdateSync(refreshMarketFromServer: true, forceRemoteIndex: false)
      }
      if let cachedRemotes: [String] = NativePageDataCache.shared.get(
        remotesCacheKey, session: session)
      {
        vueRemoteIDs = Set(cachedRemotes)
      } else {
        Task { await loadVueRemoteIDs() }
      }
      isLoading = false
      loadFailed = false
      if installStats.isEmpty || ratings.isEmpty {
        Task(priority: .utility) {
          await loadPluginStatsAndRatings(pluginIDs: installedPlugins.map(\.id))
        }
      }
      return true
    }
    if installedPlugins.isEmpty { isLoading = true }
    loadFailed = false
    defer { isLoading = false }
    let previousSnapshot = installedPlugins
    async let remotesTask: Set<String>? = fetchVueRemoteIDs()
    do {
      let endpoint = try APIEndpoint(
        path: ["plugin"],
        query: [URLQueryItem(name: "state", value: "installed")],
        maximumResponseBytes: 8 * 1024 * 1024,
        trailingSlash: true)
      let loaded = try await session.request(
        endpoint, as: [NativeMarketPluginRecord].self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      let loadedRemotes = await remotesTask
      try Task.checkCancellation()
      let valid = loaded.filter { !$0.id.isEmpty }
      let cachedMarket: [NativeMarketPluginRecord]? = NativePageDataCache.shared.get(
        marketCacheKey, session: session)
      let merged: [NativeMarketPluginRecord]
      if !syncMarketFromServer, let cachedMarket {
        merged = Self.applyAuthoritativeMarket(installed: valid, market: cachedMarket)
        completedUpdateIDs.removeAll()
      } else {
        merged = Self.carryOverUpdates(
          freshInstalled: valid,
          previousInstalled: previousSnapshot,
          cachedMarket: cachedMarket,
          completedUpdateIDs: completedUpdateIDs
        )
      }
      installedPlugins = merged
      if let loadedRemotes {
        vueRemoteIDs = loadedRemotes
        NativePageDataCache.shared.set(
          Array(loadedRemotes), for: remotesCacheKey, session: session)
      }
      NativePageDataCache.shared.set(merged, for: cacheKey, session: session)
      if syncMarketFromServer {
        // 后台只读取首屏附带的完整更新提示，
        // 避免携带 force=true 触发全仓库远端拉取超时导致其余插件更新标记丢失。
        scheduleMarketUpdateSync(refreshMarketFromServer: forceRefresh, forceRemoteIndex: false)
      }
      Task(priority: .utility) {
        await loadPluginStatsAndRatings(pluginIDs: merged.map { $0.sourcePluginID ?? $0.id })
      }
      return true
    } catch is CancellationError {
      return false
    } catch {
      if installedPlugins.isEmpty { loadFailed = true }
      return false
    }
  }

  /// 单个插件完成更新后立即在本地列表与市场缓存中仅清除该插件的更新标记，确保其余待更新插件零闪烁保留。
  private func recordPluginUpdated(id: String, sourcePluginID: String?) {
    let lowerID = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !lowerID.isEmpty { completedUpdateIDs.insert(lowerID) }
    let lowerSource =
      sourcePluginID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    if !lowerSource.isEmpty { completedUpdateIDs.insert(lowerSource) }

    if !installedPlugins.isEmpty {
      var nextInstalled = installedPlugins
      var changed = false
      for idx in nextInstalled.indices {
        let itemID = nextInstalled[idx].id.lowercased()
        let itemCanonical = PluginUpdateProjection.canonicalID(
          id: nextInstalled[idx].id, sourcePluginID: nextInstalled[idx].sourcePluginID)
        if completedUpdateIDs.contains(itemID) || completedUpdateIDs.contains(itemCanonical) {
          if nextInstalled[idx].hasUpdate {
            nextInstalled[idx].hasUpdate = false
            changed = true
          }
        }
      }
      if changed {
        installedPlugins = nextInstalled
        NativePageDataCache.shared.set(nextInstalled, for: "plugins|installed", session: session)
      }
    }

    let marketCacheKey = "plugins|market"
    if var cachedMarket: [NativeMarketPluginRecord] = NativePageDataCache.shared.get(
      marketCacheKey, session: session)
    {
      let updatedMarket = Self.markUpdatedInMarket(
        cachedMarket, pluginID: id, sourcePluginID: sourcePluginID)
      cachedMarket = updatedMarket
      NativePageDataCache.shared.set(cachedMarket, for: marketCacheKey, session: session)
    }
    NativeLegacyMarketCatalogCache.shared.markUpdated(
      scope: session.scope, pluginID: id, sourcePluginID: sourcePluginID)
  }

  private func scheduleMarketUpdateSync(refreshMarketFromServer: Bool, forceRemoteIndex: Bool) {
    marketSyncTask?.cancel()
    marketSyncTask = Task(priority: .utility) {
      await syncInstalledUpdateFlags(
        refreshMarketFromServer: refreshMarketFromServer,
        forceRemoteIndex: forceRemoteIndex
      )
    }
  }

  /// 对齐 Web `mergeMarketMetadataIntoInstalled`：将市场清单中的 `has_update` 与 `repo_url` 投影到已安装插件列表。
  private func syncInstalledUpdateFlags(
    refreshMarketFromServer: Bool,
    forceRemoteIndex: Bool
  ) async {
    let marketCacheKey = "plugins|market"
    let marketItems: [NativeMarketPluginRecord]
    if !refreshMarketFromServer && !forceRemoteIndex,
      let cached: [NativeMarketPluginRecord] = NativePageDataCache.shared.get(
        marketCacheKey, session: session)
    {
      marketItems = cached
    } else {
      guard
        let loaded = try? await NativeMarketPage.fetch(
          session: session, query: [URLQueryItem(name: "count", value: "1")],
          force: forceRemoteIndex
        ), let valid = loaded.options?.updates, !Task.isCancelled
      else { return }
      NativePageDataCache.shared.set(valid, for: marketCacheKey, session: session)
      marketItems = valid
    }
    guard !Task.isCancelled, !installedPlugins.isEmpty else { return }
    let next = Self.applyAuthoritativeMarket(installed: installedPlugins, market: marketItems)
    if refreshMarketFromServer || forceRemoteIndex {
      completedUpdateIDs.removeAll()
    }
    if next != installedPlugins {
      installedPlugins = next
      NativePageDataCache.shared.set(next, for: "plugins|installed", session: session)
    }
  }

  private static func projectionItems(
    from records: [NativeMarketPluginRecord]
  ) -> [PluginUpdateProjectionItem] {
    records.map {
      PluginUpdateProjectionItem(
        id: $0.id,
        sourcePluginID: $0.sourcePluginID,
        hasUpdate: $0.hasUpdate,
        repoURL: $0.repoURL
      )
    }
  }

  private static func applyProjection(
    _ projected: [PluginUpdateProjectionItem],
    onto records: [NativeMarketPluginRecord]
  ) -> [NativeMarketPluginRecord] {
    zip(records, projected).map { record, item in
      var next = record
      next.hasUpdate = item.hasUpdate
      if let repo = item.repoURL, !repo.isEmpty, (next.repoURL ?? "").isEmpty {
        next.repoURL = repo
      }
      return next
    }
  }

  private static func carryOverUpdates(
    freshInstalled: [NativeMarketPluginRecord],
    previousInstalled: [NativeMarketPluginRecord],
    cachedMarket: [NativeMarketPluginRecord]?,
    completedUpdateIDs: Set<String>
  ) -> [NativeMarketPluginRecord] {
    let projected = PluginUpdateProjection.carryOverBeforeMarketSync(
      freshInstalled: projectionItems(from: freshInstalled),
      previousInstalled: projectionItems(from: previousInstalled),
      cachedMarket: cachedMarket.map(projectionItems(from:)),
      completedUpdateIDs: completedUpdateIDs
    )
    return applyProjection(projected, onto: freshInstalled)
  }

  private static func applyAuthoritativeMarket(
    installed: [NativeMarketPluginRecord],
    market: [NativeMarketPluginRecord]
  ) -> [NativeMarketPluginRecord] {
    let projected = PluginUpdateProjection.applyAuthoritativeMarket(
      installed: projectionItems(from: installed),
      market: projectionItems(from: market)
    )
    return applyProjection(projected, onto: installed)
  }

  private static func markUpdatedInMarket(
    _ market: [NativeMarketPluginRecord],
    pluginID: String,
    sourcePluginID: String?
  ) -> [NativeMarketPluginRecord] {
    let projected = PluginUpdateProjection.markUpdatedInMarket(
      projectionItems(from: market),
      pluginID: pluginID,
      sourcePluginID: sourcePluginID
    )
    return zip(market, projected).map { record, item in
      var next = record
      if next.hasUpdate != item.hasUpdate {
        next.installed = true
        next.hasUpdate = item.hasUpdate
      }
      return next
    }
  }

  private func loadVueRemoteIDs() async {
    guard let ids = await fetchVueRemoteIDs(), !Task.isCancelled else { return }
    vueRemoteIDs = ids
    NativePageDataCache.shared.set(Array(ids), for: "plugins|remotes", session: session)
  }

  private func fetchVueRemoteIDs() async -> Set<String>? {
    guard
      let endpoint = try? APIEndpoint(
        path: ["plugin", "remotes"],
        query: [URLQueryItem(name: "token", value: "moviepilot")],
        responseContract: .payload
      ),
      let data = try? await session.requestPayload(endpoint).value
    else { return nil }
    let decoder = JSONDecoder()
    let list: [PluginRemoteDescriptor]
    if let direct = try? decoder.decode([PluginRemoteDescriptor].self, from: data) {
      list = direct
    } else if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let inner = obj["data"],
      let innerData = try? JSONSerialization.data(withJSONObject: inner),
      let decoded = try? decoder.decode([PluginRemoteDescriptor].self, from: innerData)
    {
      list = decoded
    } else {
      return nil
    }
    var ids: Set<String> = []
    for item in list {
      ids.insert(item.id.lowercased())
      if let src = item.sourcePluginId?.lowercased(), !src.isEmpty {
        ids.insert(src)
      }
    }
    return ids
  }

  private func loadPluginStatsAndRatings(pluginIDs _: [String]) async {
    async let statsTask: [String: Int]? = {
      guard let ep = try? APIEndpoint(path: ["plugin", "statistic"]) else { return nil }
      return try? await session.request(
        ep, as: [String: Int].self, requiring: PermissionRequirement(category: .admin)
      ).value
    }()
    // 对齐 Web `getPluginRatings`：不截断前 80 条，直接拉取全量评分快照覆盖全部已安装与市场插件。
    async let ratingsTask: [String: NativePluginRatingSummary]? = {
      guard let ep = try? APIEndpoint(path: ["plugin", "rating"]) else { return nil }
      return try? await session.request(
        ep, as: [String: NativePluginRatingSummary].self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    }()
    let (loadedStats, loadedRatings) = await (statsTask, ratingsTask)
    guard !Task.isCancelled else { return }
    if let loadedStats, !loadedStats.isEmpty {
      var merged = installStats
      for (key, value) in loadedStats {
        merged[key] = value
        merged[key.lowercased()] = value
      }
      installStats = merged
    }
    if let loadedRatings, !loadedRatings.isEmpty {
      var merged = ratings
      for (key, value) in loadedRatings {
        merged[key] = value
        merged[key.lowercased()] = value
      }
      ratings = merged
    }
  }

  private func navigate(to destination: MarketDestination) {
    activeDestination = destination
    isDestinationPresented = true
  }

  private func openForm(for record: NativeMarketPluginRecord) {
    do {
      let normalizedSource =
        (record.sourcePluginID?.isEmpty == true) ? nil : record.sourcePluginID
      let target = try PluginFormTarget(physicalID: record.id, sourceID: normalizedSource)
      let installed = NativeInstalledPlugin(
        target: target,
        name: record.displayName,
        summary: record.summary,
        version: record.version,
        icon: record.pluginIcon,
        author: record.pluginAuthor,
        authorURL: record.authorURL,
        state: record.state,
        hasPage: record.hasPage
      )
      navigate(to: .form(installed))
    } catch {
      feedback = NativePluginMarketFeedback(isError: true, message: "无法打开该插件的配置表单。")
    }
  }

  private func updatePlugin(_ plugin: NativeMarketPluginRecord) async {
    mutatingID = plugin.id
    defer { mutatingID = nil }
    var query = [URLQueryItem(name: "force", value: "true")]
    if let repo = plugin.repoURL, !repo.isEmpty {
      query.append(URLQueryItem(name: "repo_url", value: repo))
    }
    do {
      let endpoint = try APIEndpoint(
        path: ["plugin", "install", plugin.id], query: query, responseContract: .payload,
        timeout: 90)
      let resp = try await session.request(
        endpoint, as: NativePluginSimpleResponse.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      if resp.success == false {
        feedback = NativePluginMarketFeedback(
          isError: true, message: resp.message ?? "更新插件失败。")
        return
      }
      feedback = NativePluginMarketFeedback(
        isError: false,
        message: resp.message?.isEmpty == false ? resp.message! : "「\(plugin.displayName)」更新已完成。")
      recordPluginUpdated(id: plugin.id, sourcePluginID: plugin.sourcePluginID)
      reloadToken += 1
    } catch {
      feedback = NativePluginMarketFeedback(isError: true, message: "更新插件失败，请检查仓库连通性后重试。")
    }
  }

  private func reloadPlugin(_ plugin: NativeMarketPluginRecord) async {
    mutatingID = plugin.id
    defer { mutatingID = nil }
    do {
      let endpoint = try APIEndpoint(
        path: ["plugin", "reload", plugin.id], method: .post, responseContract: .payload,
        timeout: 45)
      let resp = try await session.request(
        endpoint, as: NativePluginSimpleResponse.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      if resp.success == false {
        feedback = NativePluginMarketFeedback(
          isError: true, message: resp.message ?? "重载插件失败，请查看插件日志。")
      } else {
        feedback = NativePluginMarketFeedback(
          isError: false, message: "已重新加载「\(plugin.displayName)」。")
        reloadToken += 1
      }
    } catch {
      feedback = NativePluginMarketFeedback(isError: true, message: "重载插件失败，请稍后重试。")
    }
  }

  private func resetPlugin(_ plugin: NativeMarketPluginRecord) async {
    mutatingID = plugin.id
    defer { mutatingID = nil }
    do {
      let endpoint = try APIEndpoint(path: ["plugin", "reset", plugin.id])
      try await session.perform(endpoint, requiring: PermissionRequirement(category: .admin))
      feedback = NativePluginMarketFeedback(isError: false, message: "已重置「\(plugin.displayName)」。")
    } catch {
      feedback = NativePluginMarketFeedback(isError: true, message: "重置插件失败，请稍后重试。")
    }
  }

  private func uninstallPlugin(_ plugin: NativeMarketPluginRecord) async {
    mutatingID = plugin.id
    defer { mutatingID = nil }
    do {
      let endpoint = try APIEndpoint(
        path: ["plugin", plugin.id], method: .delete, responseContract: .payload)
      let resp = try await session.request(
        endpoint, as: NativePluginSimpleResponse.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      if resp.success == false {
        feedback = NativePluginMarketFeedback(
          isError: true, message: resp.message ?? "卸载失败，请先卸载关联分身。")
        return
      }
      installedPlugins.removeAll { $0.id == plugin.id }
      NativePageDataCache.shared.set(installedPlugins, for: "plugins|installed", session: session)
      NativeLegacyMarketCatalogCache.shared.invalidate(scope: session.scope)
      feedback = NativePluginMarketFeedback(isError: false, message: "已卸载「\(plugin.displayName)」。")
    } catch {
      feedback = NativePluginMarketFeedback(isError: true, message: "卸载插件失败，请稍后重试。")
    }
  }
}

/// 独立插件市场二级页（由插件页右上角「插件市场」图标进入）：
/// 插件排序使用与仪表盘编辑一致的系统拖动手柄和确认工具栏。
@MainActor
private struct NativeInstalledPluginOrderSheet: View {
  @State private var items: [NativeMarketPluginRecord]
  @State private var editMode: EditMode = .active
  @Environment(\.dismiss) private var dismiss
  private let onSave: ([String]) -> Void

  /// 保存前保持独立草稿，取消时丢弃本次拖动。
  init(items: [NativeMarketPluginRecord], onSave: @escaping ([String]) -> Void) {
    _items = State(initialValue: items)
    self.onSave = onSave
  }

  /// 所有行使用身份稳定的系统拖动组件，便于触控和辅助功能操作。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        List {
          ForEach(items) { item in
            Text(item.displayName)
              .listRowBackground(Color.clear)
              .deleteDisabled(true)
              .accessibilityIdentifier("native-plugin-order-\(item.id)")
          }
          .onMove { source, destination in
            items.move(fromOffsets: source, toOffset: destination)
          }
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, $editMode)
        .accessibilityIdentifier("native-plugin-order-list")
      }
      .navigationTitle("调整插件顺序")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }.tint(.primary)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("保存") {
            onSave(items.map(\.id))
            dismiss()
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .accessibilityIdentifier("native-plugin-order-save")
        }
      }
    }
    .nativeGlassSheet()
  }
}

/// 旧版服务端完整市场清单的会话级缓存：避免回退旧接口后每次筛选、排序都重复请求 404 或全量拉取。
@MainActor
private final class NativeLegacyMarketCatalogCache {
  static let shared = NativeLegacyMarketCatalogCache()

  private var scope: NativeSessionScope?
  private var isLegacy = false
  private var catalog: [NativeMarketPluginRecord]?

  /// 当前会话已确认缺少分页市场接口且有缓存时返回完整清单。
  func cachedCatalog(for scope: NativeSessionScope) -> [NativeMarketPluginRecord]? {
    guard self.scope == scope, isLegacy else { return nil }
    return catalog
  }

  /// 标记当前会话回退旧市场接口并缓存补齐统计、评分后的清单。
  func storeLegacyCatalog(_ items: [NativeMarketPluginRecord], for scope: NativeSessionScope) {
    self.scope = scope
    isLegacy = true
    catalog = items
  }

  /// 新分页接口恢复可用时解除当前会话的旧版回退标记。
  func clearLegacy(for scope: NativeSessionScope) {
    guard self.scope == scope else { return }
    isLegacy = false
    catalog = nil
  }

  /// 卸载或结构变化时清空缓存清单，下次读取重新拉取。
  func invalidate(scope: NativeSessionScope) {
    guard self.scope == scope else { return }
    catalog = nil
  }

  /// 安装或更新单个插件后同步更新缓存中的安装与更新标记。
  func markUpdated(scope: NativeSessionScope, pluginID: String, sourcePluginID: String?) {
    guard self.scope == scope, let current = catalog, !current.isEmpty else { return }
    let projected = PluginUpdateProjection.markUpdatedInMarket(
      current.map {
        PluginUpdateProjectionItem(
          id: $0.id, sourcePluginID: $0.sourcePluginID, hasUpdate: $0.hasUpdate,
          repoURL: $0.repoURL)
      },
      pluginID: pluginID,
      sourcePluginID: sourcePluginID
    )
    catalog = zip(current, projected).map { record, item in
      var next = record
      let matched =
        next.id.caseInsensitiveCompare(pluginID) == .orderedSame
        || (sourcePluginID.map { !$0.isEmpty && next.id.caseInsensitiveCompare($0) == .orderedSame }
          == true)
      if next.hasUpdate != item.hasUpdate || matched {
        next.installed = true
        next.hasUpdate = item.hasUpdate
      }
      return next
    }
  }
}

/// 市场展示页与全局元数据。
private struct NativeMarketPage: Decodable, Sendable {
  /// 全市场筛选项与不受当前分页影响的更新候选。
  struct Options: Decodable, Sendable {
    let authors: [String]
    let labels: [String]
    let repos: [String]
    let updates: [NativeMarketPluginRecord]
  }
  let items: [NativeMarketPluginRecord]
  let total: Int
  let revision: String
  let stale: Bool
  let options: Options?

  /// 使用相同的管理员会话读取更新投影或市场卡片；旧版服务端返回 404/405 时回退旧市场清单并在本地筛选排序。
  @MainActor static func fetch(
    session: NativeSession, query: [URLQueryItem], force: Bool = false
  ) async throws -> Self {
    let parsedQuery = PluginMarketLegacyQuery(queryItems: query, force: force)
    if parsedQuery.page == 1 && !parsedQuery.refresh && !parsedQuery.force,
      let cached = NativeLegacyMarketCatalogCache.shared.cachedCatalog(for: session.scope)
    {
      return buildLegacyPage(query: parsedQuery, catalog: cached)
    }

    let endpoint = try APIEndpoint(
      path: ["plugin", "market", "page"],
      query: query + [URLQueryItem(name: "force", value: String(force))],
      maximumResponseBytes: 8 * 1024 * 1024, timeout: force ? 90 : 30)
    do {
      let loaded = try await session.request(
        endpoint, as: Self.self, requiring: PermissionRequirement(category: .admin)
      ).value
      NativeLegacyMarketCatalogCache.shared.clearLegacy(for: session.scope)
      return loaded
    } catch let error as APIError
      where parsedQuery.page == 1 && shouldFallbackToLegacy(error)
    {
      let catalog = try await fetchLegacyCatalog(
        session: session, forceRefresh: parsedQuery.refresh || parsedQuery.force,
        forceUpstream: parsedQuery.force)
      return buildLegacyPage(query: parsedQuery, catalog: catalog)
    }
  }

  /// 仅在分页接口明确不存在（404/405）时回退旧清单接口，不掩盖鉴权失败或网络错误。
  private static func shouldFallbackToLegacy(_ error: APIError) -> Bool {
    switch error {
    case .notFound:
      return true
    case .httpStatus(let code):
      return PluginMarketLegacyPageBuilder.shouldFallback(statusCode: code)
    default:
      return false
    }
  }

  /// 回退拉取旧版 `GET /api/v1/plugin/?state=market` 并并行补齐统计与评分，缓存供后续筛选复用。
  @MainActor private static func fetchLegacyCatalog(
    session: NativeSession, forceRefresh: Bool, forceUpstream: Bool
  ) async throws -> [NativeMarketPluginRecord] {
    if !forceRefresh,
      let cached = NativeLegacyMarketCatalogCache.shared.cachedCatalog(for: session.scope)
    {
      return cached
    }
    var legacyQuery = [URLQueryItem(name: "state", value: "market")]
    if forceUpstream {
      legacyQuery.append(URLQueryItem(name: "force", value: "true"))
    }
    let listEndpoint = try APIEndpoint(
      path: ["plugin"],
      query: legacyQuery,
      maximumResponseBytes: 8 * 1024 * 1024,
      timeout: forceUpstream ? 120 : 30,
      trailingSlash: true)
    async let statsTask: [String: Int]? = {
      guard let ep = try? APIEndpoint(path: ["plugin", "statistic"]) else { return nil }
      return try? await session.request(
        ep, as: [String: Int].self, requiring: PermissionRequirement(category: .admin)
      ).value
    }()
    async let ratingsTask: [String: NativePluginRatingSummary]? = {
      guard let ep = try? APIEndpoint(path: ["plugin", "rating"]) else { return nil }
      return try? await session.request(
        ep, as: [String: NativePluginRatingSummary].self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    }()
    let rawList = try await session.request(
      listEndpoint, as: [NativeMarketPluginRecord].self,
      requiring: PermissionRequirement(category: .admin)
    ).value
    let (stats, ratings) = await (statsTask, ratingsTask)
    try Task.checkCancellation()

    var lowerStats: [String: Int] = [:]
    if let stats {
      for (key, value) in stats {
        lowerStats[key.lowercased()] = value
      }
    }
    var lowerRatings: [String: NativePluginRatingSummary] = [:]
    if let ratings {
      for (key, value) in ratings {
        lowerRatings[key.lowercased()] = value
      }
    }
    var seenIDs: Set<String> = []
    let enriched: [NativeMarketPluginRecord] = rawList.compactMap { raw in
      guard !raw.id.isEmpty, seenIDs.insert(raw.id).inserted else { return nil }
      var item = raw
      let idKey = item.id.lowercased()
      let sourceKey = item.sourcePluginID?.lowercased()
      let statCount = max(
        lowerStats[idKey] ?? 0,
        sourceKey.flatMap { lowerStats[$0] } ?? 0
      )
      item.installCount = max(item.installCount, statCount)
      if let rating = lowerRatings[idKey] ?? sourceKey.flatMap({ lowerRatings[$0] }) {
        if item.averageRating <= 0 {
          item.averageRating = rating.averageRating
        }
        item.ratingCount = max(item.ratingCount, rating.ratingCount)
      }
      return item
    }
    NativeLegacyMarketCatalogCache.shared.storeLegacyCatalog(enriched, for: session.scope)
    return enriched
  }

  /// 使用与服务端一致的规则将旧版完整清单组装为首屏分页结果。
  private static func buildLegacyPage(
    query: PluginMarketLegacyQuery, catalog: [NativeMarketPluginRecord]
  ) -> Self {
    let entries = catalog.map {
      PluginMarketLegacyEntry(
        id: $0.id,
        name: $0.displayName,
        summary: $0.summary,
        author: $0.author,
        labels: $0.labels,
        repositoryURL: $0.repoURL,
        version: $0.version,
        installed: $0.installed,
        hasUpdate: $0.hasUpdate,
        installCount: $0.installCount,
        addTime: $0.addTime,
        averageRating: $0.averageRating
      )
    }
    let built = PluginMarketLegacyPageBuilder.build(query: query, entries: entries)
    return Self(
      items: built.itemIndices.map { catalog[$0] },
      total: built.total,
      revision: built.revision,
      stale: false,
      options: Options(
        authors: built.authors,
        labels: built.labels,
        repos: built.repos,
        updates: built.updateIndices.map { catalog[$0] }
      )
    )
  }
}

/// 原生市场页按需加载，筛选与排序均针对完整目录。
@MainActor
private struct NativePluginStorePage: View {
  enum MarketFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case updatable = "可更新"
    case notInstalled = "未安装"
    var id: String { rawValue }
  }

  let session: NativeSession
  let refreshInstalledPlugins: @MainActor () async -> Bool
  let onMutated: (_ updatedPluginID: String?, _ updatedSourcePluginID: String?) -> Void

  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var containerWidth: CGFloat = 0
  @State private var marketFilter: MarketFilter = .all
  @State private var sortMode: NativePluginMarketPage.SortMode = .defaultOrder
  @State private var marketPlugins: [NativeMarketPluginRecord] = []
  @State private var marketPage = 1
  @State private var marketHasMore = false
  @State private var marketRevision = ""
  @State private var generation = UUID()
  @State private var loadedQuery: [URLQueryItem] = []
  @State private var facetOptions = PluginMarketFacetOptions.make(from: [])
  @State private var isLoadingMore = false
  @State private var searchText = ""
  @State private var selectedAuthors: Set<String> = []
  @State private var selectedLabels: Set<String> = []
  @State private var selectedRepositories: Set<String> = []
  @State private var activeSessionScope: NativeSessionScope?
  @State private var isLoading = true
  @State private var isRefreshingUpstream = false
  @State private var upstreamRefreshTask: Task<Void, Never>?
  @State private var loadFailed = false
  @State private var reloadToken = 0
  @State private var detailTarget: NativeMarketPluginRecord?
  @State private var versionHistoryTarget: NativeMarketPluginRecord?
  @State private var feedback: NativePluginMarketFeedback?

  var body: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let columnCount = NativeDeviceLayout.cardGridCount(
      for: resolvedWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let feedback {
            CinematicPanel(padding: 11) {
              HStack(spacing: 10) {
                Image(
                  systemName: feedback.isError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback.message).font(.subheadline).foregroundStyle(.primary)
                Spacer(minLength: 0)
                Button {
                  self.feedback = nil
                } label: {
                  Image(systemName: "xmark").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("关闭提示"))
              }
            }
          }
          if !marketPlugins.isEmpty || hasSelectedFacets {
            facetFilters
          }
          if isLoading && marketPlugins.isEmpty {
            NativeCardListSkeletonView(
              count: columnCount * 3,
              style: .pluginCard,
              columns: columnCount
            )
            .transition(.opacity)
          } else if loadFailed && marketPlugins.isEmpty {
            CinematicPanel {
              VStack(alignment: .leading, spacing: 10) {
                Label(L10n.text("暂时无法载入插件市场"), systemImage: "exclamationmark.triangle")
                  .font(.headline)
                Button(L10n.text("重试")) { reloadToken += 1 }.frame(minHeight: 44)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          } else if marketPlugins.isEmpty {
            CinematicPanel {
              VStack(spacing: 10) {
                Image(systemName: "storefront")
                  .font(.largeTitle)
                  .foregroundStyle(.secondary)
                Text(L10n.text(hasSelectedFacets ? "没有符合所选筛选条件的插件" : "暂无匹配的市场插件"))
                  .font(.headline)
                if hasSelectedFacets {
                  Button(L10n.text("清除全部筛选"), action: clearAllFacets)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(NativeTheme.brand)
                }
              }
              .frame(maxWidth: .infinity, minHeight: 160)
            }
          } else {
            let gridColumns = Array(
              repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columnCount)
            LazyVGrid(columns: gridColumns, spacing: 12) {
              ForEach(marketPlugins) { plugin in
                let downloads = resolvedDownloads(for: plugin)
                let rating = resolvedRating(for: plugin)
                NativePluginCardSurface(
                  session: session,
                  plugin: plugin,
                  isInstalledContext: false,
                  isMutating: false,
                  downloads: downloads,
                  effectiveRating: rating?.averageRating ?? plugin.averageRating
                )
                .onTapGesture {
                  detailTarget = plugin
                }
                .contextMenu {
                  Button {
                    detailTarget = plugin
                  } label: {
                    Label(
                      L10n.text(
                        plugin.installed ? (plugin.hasUpdate ? "更新插件" : "插件详情") : "安装插件"),
                      systemImage: plugin.installed ? "info.circle" : "arrow.down.to.line")
                  }
                  Button {
                    versionHistoryTarget = plugin
                  } label: {
                    Label(L10n.text("版本历史"), systemImage: "clock.arrow.circlepath")
                  }
                  if let homeURL = plugin.projectHomeURL {
                    Button {
                      openURL(homeURL)
                    } label: {
                      Label(L10n.text("项目主页"), systemImage: "safari")
                    }
                  }
                }
                .accessibilityIdentifier("native-market-card-\(plugin.id)")
              }
            }
            if loadFailed {
              Button(L10n.text("重试")) { reloadToken += 1 }
                .frame(maxWidth: .infinity, minHeight: 44)
            } else if marketHasMore {
              // 尾项在视口内时自动续页，短页面会继续出现新的尾项直至铺满。
              ProgressView().tint(.primary).padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .id("\(generation)-\(marketPage)")
                .onAppear { Task { await loadMore() } }
            }
          }
        }
        .frame(maxWidth: resolvedWidth >= 740 ? 1180 : 820)
        .padding(.horizontal, NativeDeviceLayout.horizontalMargin(for: resolvedWidth))
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .nativeTrackContainerWidth($containerWidth)
      .scrollIndicators(.hidden)
      .refreshable { await load(forceMarket: true, forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
    }
    .navigationTitle(L10n.text("插件市场"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .searchable(text: $searchText, prompt: L10n.text("搜索插件名称、作者或标签"))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Section(L10n.text("市场筛选")) {
            ForEach(MarketFilter.allCases) { option in
              Button {
                marketFilter = option
              } label: {
                if marketFilter == option {
                  Label(L10n.text(option.rawValue), systemImage: "checkmark")
                } else {
                  Text(L10n.text(option.rawValue))
                }
              }
            }
          }
          Section("排序方式") {
            ForEach(NativePluginMarketPage.SortMode.allCases) { option in
              Button {
                sortMode = option
              } label: {
                if sortMode == option {
                  Label(option.rawValue, systemImage: "checkmark")
                } else {
                  Text(option.rawValue)
                }
              }
            }
          }
        } label: {
          Image(
            systemName: marketFilter == .all
              ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .tint(.primary)
        .accessibilityLabel("市场筛选与排序")
      }
      if session.user.isSuperuser {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            startUpstreamMarketRefresh()
          } label: {
            if isRefreshingUpstream {
              ProgressView()
                .controlSize(.small)
            } else {
              Image(systemName: "arrow.triangle.2.circlepath")
            }
          }
          .tint(.primary)
          .disabled(isRefreshingUpstream)
          .accessibilityLabel(isRefreshingUpstream ? "正在刷新上游插件仓库" : "刷新上游插件仓库")
          .accessibilityIdentifier("native-market-refresh-upstream")
        }
      }
    }
    .sheet(item: $detailTarget) { plugin in
      NativePluginMarketDetailSheet(
        session: session,
        plugin: plugin,
        downloads: resolvedDownloads(for: plugin),
        ratingSummary: resolvedRating(for: plugin),
        onOpenVersionHistory: {
          detailTarget = nil
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            versionHistoryTarget = plugin
          }
        }
      ) { message in
        feedback = NativePluginMarketFeedback(isError: false, message: message)
        if let idx = marketPlugins.firstIndex(where: { $0.id == plugin.id }) {
          marketPlugins[idx].installed = true
          marketPlugins[idx].hasUpdate = false
          reloadToken += 1
        }
        onMutated(plugin.id, plugin.sourcePluginID)
      }
    }
    .sheet(item: $versionHistoryTarget) { plugin in
      NativePluginVersionHistorySheet(
        session: session,
        plugin: plugin,
        actionMode: plugin.installed ? .update : .install
      ) { message in
        feedback = NativePluginMarketFeedback(isError: false, message: message)
        if let idx = marketPlugins.firstIndex(where: { $0.id == plugin.id }) {
          marketPlugins[idx].installed = true
          marketPlugins[idx].hasUpdate = false
          reloadToken += 1
        }
        onMutated(plugin.id, plugin.sourcePluginID)
      }
    }
    .task(id: pageQuery + [URLQueryItem(name: "reload", value: String(reloadToken))]) {
      resetFacetsForSessionIfNeeded()
      if !searchText.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
      guard !Task.isCancelled else { return }
      await load(forceMarket: false, forceRefresh: false)
    }
    .onChange(of: session.scope) { _ in
      upstreamRefreshTask?.cancel()
      upstreamRefreshTask = nil
      generation = UUID()
      marketPlugins = []
      facetOptions = .make(from: [])
      reloadToken += 1
      resetFacetsForSessionIfNeeded()
    }
    .onDisappear {
      upstreamRefreshTask?.cancel()
      upstreamRefreshTask = nil
    }
  }

  /// 筛选胶囊单行横滑，清除图标固定在尾部，避免窄屏或大字号时被挤出可视区域。
  private var facetFilters: some View {
    HStack(spacing: 6) {
      ScrollView(.horizontal) {
        HStack(spacing: 8) {
          facetMenu(title: "作者", values: facetOptions.authors, selection: $selectedAuthors)
          facetMenu(title: "标签", values: facetOptions.labels, selection: $selectedLabels)
          facetMenu(
            title: "仓库", values: facetOptions.repositories, selection: $selectedRepositories,
            displayValue: PluginMarketFacetOptions.repositoryTitle(for:))
        }
        .frame(minHeight: 44)
        .padding(.vertical, 2)
      }
      .scrollIndicators(.hidden)
      .frame(maxWidth: .infinity, alignment: .leading)
      if hasSelectedFacets {
        Button(action: clearAllFacets) {
          Image(systemName: "xmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(NativeTheme.brand)
            .frame(width: 34, height: 34)
            .background(NativeTheme.brand.opacity(0.13), in: Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("清除全部市场筛选")
        .accessibilityIdentifier("native-market-clear-filters")
      }
    }
    .accessibilityIdentifier("native-market-facet-filters")
  }

  /// 单个多选筛选胶囊，菜单选项使用原生 Toggle。
  private func facetMenu(
    title: String,
    values: [String],
    selection: Binding<Set<String>>,
    displayValue: @escaping (String) -> String = { $0 }
  ) -> some View {
    let selectedCount = selection.wrappedValue.count
    return Menu {
      Section(title) {
        ForEach(values, id: \.self) { value in
          facetToggle(value: value, selection: selection, displayValue: displayValue)
        }
      }
      if selectedCount > 0 {
        Button {
          selection.wrappedValue.removeAll()
        } label: {
          Label("清除\(title)筛选", systemImage: "xmark.circle")
        }
      }
    } label: {
      HStack(spacing: 5) {
        Text(selectedCount == 0 ? title : "\(title) \(selectedCount)")
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
      }
      .font(.caption.weight(.semibold))
      .foregroundStyle(selectedCount == 0 ? Color.primary : NativeTheme.brand)
      .padding(.horizontal, 12)
      .frame(minHeight: 34)
      .background(
        selectedCount == 0 ? Color.primary.opacity(0.055) : NativeTheme.brand.opacity(0.13),
        in: Capsule()
      )
      .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7))
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(title)筛选，已选\(selectedCount)项")
  }

  /// 新系统保持菜单展开连续多选，iOS 16.0–16.3 保留默认菜单行为。
  @ViewBuilder
  private func facetToggle(
    value: String, selection: Binding<Set<String>>, displayValue: @escaping (String) -> String
  ) -> some View {
    let toggle = Toggle(
      isOn: Binding(
        get: { selection.wrappedValue.contains(value) },
        set: { isSelected in
          if isSelected {
            selection.wrappedValue.insert(value)
          } else {
            selection.wrappedValue.remove(value)
          }
        }
      )
    ) { Text(displayValue(value)) }
    if #available(iOS 16.4, *) {
      toggle.menuActionDismissBehavior(.disabled)
    } else {
      toggle
    }
  }

  private var hasSelectedFacets: Bool {
    !selectedAuthors.isEmpty || !selectedLabels.isEmpty || !selectedRepositories.isEmpty
  }

  private func clearAllFacets() {
    selectedAuthors.removeAll()
    selectedLabels.removeAll()
    selectedRepositories.removeAll()
  }

  private func reconcileFacetSelections() {
    let retained = facetOptions.retainingSelections(
      authors: selectedAuthors, labels: selectedLabels, repositories: selectedRepositories)
    selectedAuthors = retained.authors
    selectedLabels = retained.labels
    selectedRepositories = retained.repositories
  }

  private func resetFacetsForSessionIfNeeded() {
    guard activeSessionScope != session.scope else { return }
    activeSessionScope = session.scope
    clearAllFacets()
  }

  /// 查询键包含完整筛选集合，排序之后避免集合遍历顺序触发无效刷新。
  private var pageQuery: [URLQueryItem] {
    let sort: String
    switch sortMode {
    case .defaultOrder: sort = "default"
    case .latestPublished: sort = "latest"
    case .nameAsc: sort = "plugin_name"
    case .installsDesc: sort = "count"
    case .ratingDesc: sort = "average_rating"
    }
    let view = marketFilter == .all ? "all" : (marketFilter == .updatable ? "updates" : "available")
    var query = [
      URLQueryItem(name: "count", value: "20"), URLQueryItem(name: "view", value: view),
      URLQueryItem(
        name: "keyword", value: searchText.trimmingCharacters(in: .whitespacesAndNewlines)),
      URLQueryItem(name: "sort_by", value: sort),
    ]
    query += selectedAuthors.sorted().map { URLQueryItem(name: "author", value: $0) }
    query += selectedLabels.sorted().map { URLQueryItem(name: "label", value: $0) }
    query += selectedRepositories.sorted().map { URLQueryItem(name: "repo", value: $0) }
    return query
  }

  /// 卡片和详情共用服务端排序采用的统计值。
  private func resolvedDownloads(for plugin: NativeMarketPluginRecord) -> Int {
    plugin.installCount
  }

  /// 当前用户的评分由详情页按需读取。
  private func resolvedRating(for plugin: NativeMarketPluginRecord) -> NativePluginRatingSummary? {
    NativePluginRatingSummary(averageRating: plugin.averageRating, ratingCount: plugin.ratingCount)
  }

  /// 首屏原子替换目录，刷新上游后只重建展示快照。
  @discardableResult
  private func load(forceMarket: Bool, forceRefresh: Bool) async -> Bool {
    let token = UUID()
    let key = pageQuery
    generation = token
    isLoading = true
    isLoadingMore = false
    loadFailed = false
    marketHasMore = false
    defer { if token == generation { isLoading = false } }
    do {
      let page = try await NativeMarketPage.fetch(
        session: session, query: key + [URLQueryItem(name: "refresh", value: String(forceRefresh))],
        force: forceMarket)
      guard !Task.isCancelled, token == generation, key == pageQuery, let options = page.options
      else { return false }
      loadedQuery = key
      marketPlugins = page.items
      marketPage = 1
      marketRevision = page.revision
      marketHasMore = page.items.count < page.total && !page.items.isEmpty
      facetOptions = PluginMarketFacetOptions(
        authors: options.authors, labels: options.labels, repositories: options.repos)
      reconcileFacetSelections()
      NativePageDataCache.shared.set(options.updates, for: "plugins|market", session: session)
      if page.stale {
        feedback = NativePluginMarketFeedback(isError: true, message: "仓库暂时不可用，正在显示上次的插件清单。")
      }
      return !page.stale
    } catch {
      if token == generation && !Task.isCancelled { loadFailed = true }
      return false
    }
  }

  /// 在页面生命周期内启动上游仓库刷新任务，离开页面或切换会话时自动取消。
  private func startUpstreamMarketRefresh() {
    guard !isRefreshingUpstream else { return }
    upstreamRefreshTask?.cancel()
    upstreamRefreshTask = Task {
      await refreshUpstreamMarket()
    }
  }

  /// 触发服务端上游刷新任务，等待任务结束后再读取已更新的市场快照与已安装列表。
  private func refreshUpstreamMarket() async {
    guard !isRefreshingUpstream else { return }
    let expectedScope = session.scope
    isRefreshingUpstream = true
    defer {
      isRefreshingUpstream = false
      upstreamRefreshTask = nil
    }
    do {
      let baseline = try await fetchPluginMarketRefreshSchedule().map(Self.refreshSnapshot)
      guard !Task.isCancelled, session.scope == expectedScope else { return }
      var tracker = PluginMarketRefreshTracker(baseline: baseline)

      let trigger = try APIEndpoint(
        path: ["system", "runscheduler"],
        query: [URLQueryItem(name: "jobid", value: PluginMarketRefreshTracker.jobID)])
      try await session.perform(trigger, requiring: PermissionRequirement(category: .admin))

      var completed = false
      for _ in 0..<300 {
        try await Task.sleep(for: .seconds(1))
        try Task.checkCancellation()
        guard session.scope == expectedScope else { return }
        let schedule = try await fetchPluginMarketRefreshSchedule()
        switch tracker.observe(schedule.map(Self.refreshSnapshot)) {
        case .pending:
          continue
        case .failed(let message):
          feedback = NativePluginMarketFeedback(isError: true, message: message)
          return
        case .succeeded:
          completed = true
        }
        if completed { break }
      }
      guard completed else {
        feedback = NativePluginMarketFeedback(
          isError: true, message: PluginMarketRefreshTracker.timeoutMessage)
        return
      }
      guard !Task.isCancelled, session.scope == expectedScope else { return }
      let marketRefreshed = await load(forceMarket: false, forceRefresh: true)
      guard !Task.isCancelled, session.scope == expectedScope else { return }
      let installedRefreshed = await refreshInstalledPlugins()
      guard !Task.isCancelled, session.scope == expectedScope else { return }
      guard marketRefreshed && installedRefreshed else {
        feedback = NativePluginMarketFeedback(isError: true, message: "插件列表刷新失败，请稍后重试。")
        return
      }
      feedback = NativePluginMarketFeedback(
        isError: false, message: "上游插件仓库已刷新，插件列表已更新。")
    } catch is CancellationError {
      return
    } catch {
      guard session.scope == expectedScope else { return }
      feedback = NativePluginMarketFeedback(isError: true, message: "刷新插件仓库失败，请稍后重试。")
    }
  }

  /// 将后端调度条目转换为与平台无关的刷新状态快照。
  private static func refreshSnapshot(
    from schedule: NativeDashboardSchedule
  ) -> PluginMarketRefreshScheduleSnapshot {
    let detail = schedule.progressDetail
    let errorMessage =
      PluginMarketRefreshScheduleSnapshot.normalized(detail?.errorI18n)
      ?? PluginMarketRefreshScheduleSnapshot.normalized(detail?.error)
    return PluginMarketRefreshScheduleSnapshot(
      isRunning: schedule.isRunning,
      startedAt: detail?.startedAt,
      finishedAt: detail?.finishedAt,
      success: detail?.success,
      progressStatus: detail?.status,
      errorMessage: errorMessage
    )
  }

  /// 读取 `plugin_market_refresh` 调度任务的最新运行状态。
  private func fetchPluginMarketRefreshSchedule() async throws -> NativeDashboardSchedule? {
    let endpoint = try APIEndpoint(path: ["dashboard", "schedule"])
    return try await session.request(
      endpoint, as: [NativeDashboardSchedule].self,
      requiring: PermissionRequirement(category: .admin)
    ).value.first { $0.id == PluginMarketRefreshTracker.jobID }
  }

  /// 只接纳当前查询的下一页，快照更换时重新加载首屏，避免遗漏或重复。
  private func loadMore() async {
    guard marketHasMore, !isLoadingMore, !isLoading, loadedQuery == pageQuery else { return }
    let token = generation
    isLoadingMore = true
    defer { if token == generation { isLoadingMore = false } }
    do {
      let next = marketPage + 1
      let page = try await NativeMarketPage.fetch(
        session: session, query: loadedQuery + [URLQueryItem(name: "page", value: String(next))])
      guard token == generation, loadedQuery == pageQuery else { return }
      guard page.revision == marketRevision else {
        reloadToken += 1
        return
      }
      marketPlugins.append(contentsOf: page.items)
      marketPage = next
      marketHasMore = !page.items.isEmpty && marketPlugins.count < page.total
    } catch {
      if token == generation { loadFailed = true }
    }
  }
}

/// 共用插件卡片渲染面（对标 Web `PluginCard.vue` / `PluginAppCard.vue`：根据图标提取 OKLCH 归一化主色渲染顶部柔光渐变与浅色光晕，底部承接作者头像/下载量/评分铭牌栏）。
@MainActor
private struct NativePluginCardSurface: View {
  let session: NativeSession
  let plugin: NativeMarketPluginRecord
  let isInstalledContext: Bool
  let isMutating: Bool
  let downloads: Int
  let effectiveRating: Double
  var onQuickUpdate: (() -> Void)? = nil
  var trailingMenu: AnyView? = nil
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var extractedAccent: PluginCardAccentRGB?

  private var iconCacheKey: String {
    NativePluginIconView.cacheKey(session: session, iconReference: plugin.pluginIcon)
  }

  private var effectiveAccentRGB: PluginCardAccentRGB? {
    extractedAccent
      ?? NativeEntityIconCache.shared.cachedAccent(for: iconCacheKey)
      ?? PluginCardAccentColor.normalizeHex(plugin.pluginColor)
  }

  private var resolvedAccentColor: Color {
    if let rgb = effectiveAccentRGB {
      return Color(red: rgb.redFraction, green: rgb.greenFraction, blue: rgb.blueFraction)
    }
    return NativeTheme.brand
  }

  var body: some View {
    let isInactive = isInstalledContext && !plugin.isRunning
    let isDark = colorScheme == .dark
    let accent = resolvedAccentColor
    let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    let cardInner = VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .center, spacing: 6) {
          if isInstalledContext {
            Circle()
              .fill(isInactive ? Color.secondary.opacity(0.42) : NativeTheme.success)
              .frame(width: 7, height: 7)
          }
          Text(plugin.displayName)
            .font(.headline.weight(.semibold))
            .foregroundStyle(isInactive ? Color.secondary : Color.primary)
            .lineLimit(1)
          if plugin.isInstance {
            Text(L10n.text("分身"))
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(NativeTheme.info)
              .padding(.horizontal, 5.5)
              .padding(.vertical, 1.5)
              .background { Capsule().fill(NativeTheme.info.opacity(0.14)) }
          }
          if !plugin.version.isEmpty {
            Text("v\(plugin.version)")
              .font(.caption2.monospacedDigit().weight(.medium))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 6.5)
              .padding(.vertical, 2)
              .background {
                Capsule()
                  .fill(Color.primary.opacity(isDark ? 0.08 : 0.05))
                  .overlay {
                    Capsule().strokeBorder(
                      Color.primary.opacity(isDark ? 0.14 : 0.10), lineWidth: 0.5)
                  }
              }
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          if isMutating {
            ProgressView().controlSize(.mini).tint(.primary)
          } else {
            statusBadge
          }
        }

        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 6) {
            if !plugin.summary.isEmpty {
              Text(plugin.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !isInstalledContext && !plugin.labels.isEmpty {
              HStack(spacing: 5) {
                ForEach(plugin.labels.prefix(3), id: \.self) { label in
                  Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(
                      isDark ? Color.white.opacity(0.90) : Color.primary.opacity(0.82)
                    )
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background {
                      RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.06))
                        .overlay {
                          RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                              isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.10),
                              lineWidth: 0.5)
                        }
                    }
                    .lineLimit(1)
                }
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          NativePluginIconView(
            session: session,
            iconReference: plugin.pluginIcon,
            size: 46,
            cornerRadius: 12,
            inactive: isInactive,
            onAccentResolved: { resolved in
              if extractedAccent != resolved {
                extractedAccent = resolved
              }
            })
        }
      }
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, 11)
      .background {
        NativePluginBannerBackground(accent: accent, isInactive: isInactive)
      }
      .animation(.easeInOut(duration: 0.22), value: effectiveAccentRGB)

      Divider().overlay(isDark ? Color.white.opacity(0.06) : NativeTheme.divider)

      HStack(spacing: 8) {
        HStack(spacing: 6) {
          NativePluginAuthorAvatarView(
            authorURL: plugin.authorURL,
            authorName: plugin.author,
            size: 20)
          Text(Self.formatAuthorDisplay(plugin.author))
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        if downloads > 0 {
          HStack(spacing: 3) {
            Image(systemName: "arrow.down.circle")
              .font(.system(size: 11, weight: .medium))
            Text(Self.formatInstallCount(downloads))
              .font(.caption2.monospacedDigit().weight(.medium))
          }
          .foregroundStyle(.secondary)
        }
        if effectiveRating > 0 {
          HStack(spacing: 2.5) {
            Image(systemName: "star.fill")
              .font(.system(size: 10))
              .foregroundStyle(NativeTheme.warning)
            Text(String(format: "%.1f", effectiveRating))
              .font(.caption2.monospacedDigit().weight(.semibold))
              .foregroundStyle(.primary.opacity(0.88))
          }
        }
        if let trailingMenu {
          trailingMenu
        }
      }
      .padding(.leading, 14)
      .padding(.trailing, trailingMenu == nil ? 14 : 6)
      .frame(minHeight: trailingMenu == nil ? 38 : 44)
      .background(isDark ? Color.black.opacity(0.06) : Color.black.opacity(0.025))
    }

    return Group {
      if isDark {
        // 深色采用通透染色玻璃卡面（.ultraThinMaterial + 极轻底色 + 单层渐变细边，避免双层描边发闷）
        cardInner
          .background {
            ZStack {
              cardShape.fill(.ultraThinMaterial)
              cardShape.fill(
                Color(red: 14.0 / 255.0, green: 15.0 / 255.0, blue: 20.0 / 255.0)
                  .opacity(appearance.pureBlackDark ? 0.72 : 0.46))
            }
          }
          .clipShape(cardShape)
          .overlay {
            cardShape.strokeBorder(
              LinearGradient(
                stops: [
                  .init(color: Color.white.opacity(0.16), location: 0.0),
                  .init(color: Color.white.opacity(0.065), location: 0.5),
                  .init(color: accent.opacity(isInactive ? 0.08 : 0.18), location: 1.0),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: 0.65
            )
            .allowsHitTesting(false)
          }
      } else {
        CinematicPanel(padding: 0, cornerRadius: 20, style: .subtle) {
          cardInner
        }
        .overlay {
          cardShape.strokeBorder(
            accent.opacity(isInactive ? 0.08 : 0.18),
            lineWidth: 0.75
          )
          .allowsHitTesting(false)
        }
      }
    }
    .contentShape(cardShape)
  }

  @ViewBuilder
  private var statusBadge: some View {
    if isInstalledContext && plugin.hasUpdate, let onQuickUpdate {
      Button {
        onQuickUpdate()
      } label: {
        HStack(spacing: 3.5) {
          Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 10, weight: .bold))
          Text("更新")
            .font(.caption2.weight(.bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background {
          Capsule().fill(Color.orange)
        }
      }
      .buttonStyle(.borderless)
      .accessibilityIdentifier("native-installed-update-\(plugin.id)")
    } else if plugin.hasUpdate {
      badgePill("有更新", tint: NativeTheme.warning)
    } else if !isInstalledContext && plugin.installed {
      badgePill("已安装", tint: NativeTheme.success)
    }
  }

  private func badgePill(_ text: String, tint: Color) -> some View {
    Text(text)
      .font(.caption2.weight(.semibold))
      .foregroundStyle(tint)
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background {
        Capsule()
          .fill(tint.opacity(0.14))
          .overlay { Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.6) }
      }
  }

  /// 对齐 Web `formatAuthorDisplay`：联合署名紧凑展示主作者与协作者数量，为下载量与评分留出空间。
  static func formatAuthorDisplay(_ raw: String) -> String {
    let parts = raw.split { $0 == "," || $0 == "，" }
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard let first = parts.first else { return "MoviePilot" }
    return parts.count <= 1 ? first : "\(first) +\(parts.count - 1)"
  }

  /// 对齐 Web `formatCardCount`：紧凑格式化下载次数（`<1k` 整数、`<100k` 保留一位小数去零、`<1M` 整数 k、`>=1M` M）。
  static func formatInstallCount(_ count: Int) -> String {
    guard count > 0 else { return "0" }
    if count < 1_000 { return "\(count)" }
    if count < 99_950 {
      let s = String(format: "%.1f", Double(count) / 1_000.0)
      return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "k"
    }
    if count < 999_500 {
      return "\(Int((Double(count) / 1_000.0).rounded()))k"
    }
    let s = String(format: "%.1f", Double(count) / 1_000_000.0)
    return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "M"
  }
}

/// 插件详情、来源绑定/切换与评分安装弹窗（对标 Web `PluginMarketDetailDialog.vue`，与版本历史弹窗独立分离）。
@MainActor
private struct NativePluginMarketDetailSheet: View {
  let session: NativeSession
  let plugin: NativeMarketPluginRecord
  let downloads: Int
  let ratingSummary: NativePluginRatingSummary?
  var onOpenVersionHistory: (() -> Void)? = nil
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @ObservedObject var appearance = NativeAppearanceStore.shared

  @State private var sourceOptions: PluginSourceOptions?
  @State private var selectedSourceRepo: String = ""
  @State private var selectedBindingKey: String?
  @State private var sourceChoicesOpen = false
  @State private var pendingSourceConfirmation: PluginSourceConfirmation?
  @State private var sourceError: String?
  @State private var sourceOutcome: PluginSourceInstallOutcome?
  @State private var sourceLoading = false
  @State private var isSourceBusy = false
  @State private var docURL: URL?
  @State private var liveRating: NativePluginRatingSummary?
  @State private var userStars = 0

  @State private var isLoading = true
  @State private var isInstalling = false
  @State private var isRatingSubmitting = false
  @State private var bannerMessage: String?
  @State private var bannerIsError = false

  private var canManageSource: Bool { session.user.isSuperuser }

  private var sourcePluginID: String {
    plugin.sourcePluginID?.isEmpty == false ? plugin.sourcePluginID! : plugin.id
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            heroSection
            if let bannerMessage {
              CinematicPanel(padding: 11) {
                HStack(spacing: 8) {
                  Image(
                    systemName: bannerIsError
                      ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                  )
                  .foregroundStyle(bannerIsError ? NativeTheme.warning : NativeTheme.success)
                  Text(bannerMessage).font(.caption).foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            sourceBindingSection
            ratingSection
            linksSection
          }
          .frame(maxWidth: 760)
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle(plugin.installed ? "插件详情" : "安装插件")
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
          .disabled(isSourceBusy)
          .accessibilityLabel("关闭")
        }
        if let onOpenVersionHistory {
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              onOpenVersionHistory()
            } label: {
              Image(systemName: "clock.arrow.circlepath")
            }
            .tint(.primary)
            .disabled(isSourceBusy)
            .accessibilityLabel("版本历史")
            .accessibilityIdentifier("native-plugin-detail-version-history")
          }
        }
      }
      .interactiveDismissDisabled(isSourceBusy)
      .alert(
        pendingSourceConfirmation?.title ?? "确认仓库操作",
        isPresented: Binding(
          get: { pendingSourceConfirmation != nil },
          set: { if !$0 && !isSourceBusy { pendingSourceConfirmation = nil } }
        ),
        presenting: pendingSourceConfirmation
      ) { pending in
        Button("取消", role: .cancel) {
          pendingSourceConfirmation = nil
        }
        Button(pending.actionLabel, role: pending.isThirdParty ? .destructive : nil) {
          Task { await applySourceConfirmation(pending) }
        }
      } message: { pending in
        Text(pending.description(pluginName: plugin.displayName))
      }
      .task { await bootstrap() }
    }
    .nativeGlassSheet()
  }

  private var heroSection: some View {
    CinematicPanel(padding: 15) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 13) {
          NativePluginIconView(
            session: session, iconReference: plugin.pluginIcon, size: 58, cornerRadius: 14,
            inactive: false)
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              Text(plugin.displayName)
                .font(.headline)
                .foregroundStyle(.primary)
              if !plugin.version.isEmpty {
                Text("v\(plugin.version)")
                  .font(.caption.monospacedDigit().weight(.semibold))
                  .foregroundStyle(NativeTheme.brand)
              }
            }
            Text("作者：\(plugin.author.isEmpty ? "MoviePilot" : plugin.author)")
              .font(.caption)
              .foregroundStyle(.secondary)
            HStack(spacing: 10) {
              if downloads > 0 {
                Label(
                  NativePluginCardSurface.formatInstallCount(downloads),
                  systemImage: "arrow.down.circle"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
              }
              let avg =
                liveRating?.averageRating ?? ratingSummary?.averageRating ?? plugin.averageRating
              let cnt = liveRating?.ratingCount ?? ratingSummary?.ratingCount ?? plugin.ratingCount
              if avg > 0 {
                Label(String(format: "%.1f (%d)", avg, cnt), systemImage: "star.fill")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(NativeTheme.warning)
              }
            }
          }
          Spacer(minLength: 0)
        }
        if !plugin.summary.isEmpty {
          Text(plugin.summary)
            .font(.subheadline)
            .foregroundStyle(.primary)
        }
        if !plugin.labels.isEmpty {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              ForEach(plugin.labels, id: \.self) { label in
                NativeAdaptiveBadge(label, tint: NativeTheme.brand)
              }
            }
          }
        }
        let ctaColor: Color = plugin.hasUpdate ? Color.orange : appearance.accentColor
        Button {
          Task { await installOrUpdate(releaseVersion: nil) }
        } label: {
          HStack(spacing: 6) {
            if isInstalling {
              ProgressView().controlSize(.small).tint(.white)
            } else {
              Image(
                systemName: plugin.installed
                  ? (plugin.hasUpdate ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                  : "arrow.down.to.line")
            }
            Text(
              isInstalling
                ? "正在处理…"
                : (plugin.installed
                  ? (plugin.hasUpdate ? "更新插件" : "重新安装") : "安装插件"))
          }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color.white)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 12)
          .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(ctaColor.opacity(isInstalling ? 0.65 : 1.0))
              .shadow(color: ctaColor.opacity(isInstalling ? 0 : 0.28), radius: 8, y: 3)
          }
        }
        .buttonStyle(.borderless)
        .disabled(isInstalling)
      }
    }
  }

  /// 插件源识别、绑定与显式换源区域（`GET /plugin/source/{id}/options`, `POST /plugin/source/{id}`）。
  private var sourceBindingSection: some View {
    let identity = sourceOptions?.identity
    let unsupportedType = identity?.hasUnsupportedTrustedType == true
    let isBound = identity?.hasTrustedOnlineSource == true && !unsupportedType
    let actionCandidates = sourceOptions?.actionCandidates ?? []
    let localCandidate = sourceOptions?.localCandidate
    let controlsEnabled = canManageSource && !sourceLoading && !isSourceBusy && !unsupportedType

    return CinematicPanel(padding: 15) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: isBound ? "checkmark.shield.fill" : "shield.lefthalf.filled")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(
              unsupportedType
                ? NativeTheme.warning : (isBound ? NativeTheme.success : appearance.accentColor))
          Text("来源绑定")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.primary)
          if canManageSource {
            if unsupportedType {
              NativeAdaptiveBadge("需更新客户端", tint: NativeTheme.warning)
            } else if sourceOptions != nil {
              NativeAdaptiveBadge(
                isBound ? "已绑定" : "未绑定",
                tint: isBound ? NativeTheme.success : NativeTheme.warning)
            } else if sourceError != nil {
              NativeAdaptiveBadge("读取失败", tint: NativeTheme.danger)
            }
          }
          Spacer(minLength: 0)
          if canManageSource {
            if sourceLoading || isSourceBusy {
              ProgressView()
                .controlSize(.small)
                .frame(width: 32, height: 32)
            } else {
              Button {
                Task { await loadSourceOptions(force: true, clearOutcome: true) }
              } label: {
                Image(systemName: "arrow.clockwise")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.secondary)
                  .frame(width: 32, height: 32)
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("重新读取来源")
            }
          }
        }

        if !canManageSource {
          sourceCallout(
            icon: "lock.fill",
            tint: .secondary,
            message: "仅管理员可查看和修改插件仓库绑定。"
          )
        } else if !plugin.installed {
          uninstalledSourceContent
        } else {
          if sourceLoading && sourceOptions == nil {
            HStack(spacing: 10) {
              ProgressView().controlSize(.small)
              Text("正在读取插件来源信息…")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(
              RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NativeTheme.chipFill))
          }

          if let sourceError {
            sourceCallout(
              icon: "exclamationmark.circle.fill",
              tint: NativeTheme.danger,
              message: sourceError,
              actionTitle: !sourceLoading && !isSourceBusy ? "重试" : nil
            ) {
              Task { await loadSourceOptions(force: true, clearOutcome: true) }
            }
          }

          if let opts = sourceOptions {
            VStack(spacing: 8) {
              HStack(spacing: 8) {
                Text("绑定仓库").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if isBound, let identity {
                  NativeAdaptiveBadge(
                    identity.trustedSourceType == "official" ? "官方" : "第三方",
                    tint: identity.trustedSourceType == "official"
                      ? NativeTheme.success : NativeTheme.warning)
                  Text(PluginSourceBinding.sourceKeyLabel(identity.trustedSourceKey))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                } else if unsupportedType, let identity {
                  Text(identity.trustedSourceType)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(NativeTheme.warning)
                    .lineLimit(1)
                } else {
                  Text("未绑定")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
              }

              if let identity, identity.shouldShowPayloadSource {
                Divider().overlay(NativeTheme.divider)
                HStack(spacing: 8) {
                  Text("运行来源").font(.caption).foregroundStyle(.secondary)
                  Spacer(minLength: 8)
                  if identity.payloadSourceType == "local" {
                    NativeAdaptiveBadge("本地", tint: NativeTheme.success)
                  } else {
                    Text(PluginSourceBinding.sourceKeyLabel(identity.payloadSourceKey))
                      .font(.caption)
                      .foregroundStyle(.primary)
                      .lineLimit(1)
                  }
                }
              }

              if let localCandidate {
                Divider().overlay(NativeTheme.divider)
                HStack(spacing: 8) {
                  Text("本地路径").font(.caption).foregroundStyle(.secondary)
                  Spacer(minLength: 8)
                  Label(
                    localCandidate.localDisplayPath ?? "已配置本地来源",
                    systemImage: "folder"
                  )
                  .font(.caption.monospaced())
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                }
              }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
              RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NativeTheme.chipFill))

            Text(
              unsupportedType
                ? "检测到新的来源类型，请升级客户端后再修改绑定。"
                : (isBound ? "插件只会从已绑定仓库接收更新。" : "当前插件尚未绑定在线仓库，请从下方选择后确认绑定。")
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            if localCandidate != nil {
              Text("本地载荷与在线仓库绑定分别管理，本地来源不可作为在线绑定目标。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if unsupportedType, let identity {
              sourceCallout(
                icon: "exclamationmark.triangle.fill",
                tint: NativeTheme.warning,
                message: "当前来源类型（\(identity.trustedSourceType)）暂不受此版本支持，已禁用修改以避免误操作。"
              )
            }

            if !opts.selectionReason.isEmpty {
              if opts.selectionStatus == "unavailable"
                || opts.selectionStatus == "incomplete"
                || opts.selectionStatus == "conflict"
              {
                sourceCallout(
                  icon: "exclamationmark.triangle.fill",
                  tint: NativeTheme.warning,
                  message: opts.selectionReason
                )
              } else {
                Text(opts.selectionReason)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
            }

            if !unsupportedType {
              if isBound && identity?.hasValidRevision != true {
                sourceCallout(
                  icon: "exclamationmark.triangle.fill",
                  tint: NativeTheme.warning,
                  message: "来源版本缺失或无效，请重新读取后再更换仓库。",
                  actionTitle: !sourceLoading && !isSourceBusy ? "重新读取" : nil
                ) {
                  Task { await loadSourceOptions(force: true, clearOutcome: true) }
                }
              } else if actionCandidates.isEmpty {
                Text(isBound ? "暂无其他可用在线仓库" : "当前没有可用于绑定的在线仓库")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              } else if !sourceChoicesOpen {
                Button {
                  selectedBindingKey = nil
                  sourceChoicesOpen = true
                } label: {
                  Label(
                    isBound ? "更换仓库" : "绑定仓库",
                    systemImage: isBound ? "arrow.left.arrow.right" : "checkmark.shield"
                  )
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(appearance.accentColor)
                  .frame(maxWidth: .infinity)
                  .frame(minHeight: 44)
                  .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                      .fill(appearance.accentColor.opacity(0.14))
                  }
                }
                .buttonStyle(.borderless)
                .disabled(!controlsEnabled)
              } else {
                VStack(alignment: .leading, spacing: 8) {
                  Text("选择目标在线仓库")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                  ForEach(Array(actionCandidates.enumerated()), id: \.offset) { _, candidate in
                    let isSelected = selectedBindingKey == candidate.sourceKey
                    let isOfficial = candidate.sourceType == "official"
                    Button {
                      selectedBindingKey = candidate.sourceKey
                    } label: {
                      HStack(spacing: 10) {
                        Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                          .font(.body)
                          .foregroundStyle(isSelected ? appearance.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                          HStack(spacing: 6) {
                            Text(candidate.displayLabel)
                              .font(.subheadline.weight(.semibold))
                              .foregroundStyle(.primary)
                              .lineLimit(1)
                            NativeAdaptiveBadge(
                              isOfficial ? "官方" : "第三方",
                              tint: isOfficial ? NativeTheme.success : NativeTheme.warning)
                          }
                          Text(
                            "v\(candidate.pluginVersion ?? "-") · \(candidate.packageGeneration.uppercased())"
                          )
                          .font(.caption2.monospaced())
                          .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                      }
                      .padding(.horizontal, 12)
                      .padding(.vertical, 10)
                      .frame(minHeight: 56)
                      .background {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                          .fill(
                            isSelected
                              ? appearance.accentColor.opacity(0.12) : NativeTheme.chipFill
                          )
                          .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                              .strokeBorder(
                                isSelected
                                  ? appearance.accentColor.opacity(0.55) : NativeTheme.divider,
                                lineWidth: isSelected ? 1 : 0.6)
                          }
                      }
                    }
                    .buttonStyle(.plain)
                    .disabled(!controlsEnabled)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                  }

                  HStack(spacing: 10) {
                    Button {
                      sourceChoicesOpen = false
                      selectedBindingKey = nil
                    } label: {
                      Text("取消")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background {
                          RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(NativeTheme.divider, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(isSourceBusy)

                    Button {
                      pendingSourceConfirmation = PluginSourceBinding.confirmation(
                        options: opts, selectedKey: selectedBindingKey)
                    } label: {
                      Text(isBound ? "更换仓库" : "绑定仓库")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background {
                          let canConfirm =
                            controlsEnabled
                            && PluginSourceBinding.confirmation(
                              options: opts, selectedKey: selectedBindingKey) != nil
                          RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(appearance.accentColor.opacity(canConfirm ? 1.0 : 0.40))
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(
                      !controlsEnabled
                        || PluginSourceBinding.confirmation(
                          options: opts, selectedKey: selectedBindingKey) == nil
                    )
                  }
                }
              }
            }
          }

          if sourcePluginID != plugin.id {
            sourceCallout(
              icon: "info.circle.fill",
              tint: NativeTheme.warning,
              message: "此绑定属于源插件 \(sourcePluginID)，更改将影响同源插件的所有实例。"
            )
          }

          if let sourceOutcome {
            sourceCallout(
              icon: sourceOutcome.restartRequired
                ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
              tint: sourceOutcome.restartRequired ? NativeTheme.warning : NativeTheme.success,
              message: sourceOutcome.message?.isEmpty == false
                ? sourceOutcome.message!
                : (sourceOutcome.restartRequired ? "请重启 MoviePilot 后完成依赖更新。" : "插件来源与当前版本已更新。"),
              title: sourceOutcome.restartRequired ? "已完成，需重启生效" : "仓库操作已完成"
            )
          }
        }
      }
    }
  }

  /// 未安装插件在市场详情中展示候选来源并用于显式安装。
  @ViewBuilder
  private var uninstalledSourceContent: some View {
    if sourceLoading && sourceOptions == nil {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("正在查询可用插件源…").font(.caption).foregroundStyle(.secondary)
      }
    } else if let sourceError {
      sourceCallout(
        icon: "exclamationmark.circle.fill",
        tint: NativeTheme.danger,
        message: sourceError,
        actionTitle: "重试"
      ) {
        Task { await loadSourceOptions(force: true, clearOutcome: true) }
      }
    } else if let opts = sourceOptions, !opts.installCandidates.isEmpty {
      if !opts.selectionReason.isEmpty {
        Text(opts.selectionReason).font(.caption2).foregroundStyle(.secondary)
      }
      ForEach(Array(opts.installCandidates.enumerated()), id: \.offset) { _, candidate in
        let repo = candidate.repoURL ?? ""
        let isSelected = !repo.isEmpty && selectedSourceRepo == repo
        let isOfficial = candidate.sourceType == "official"
        let isLocal = candidate.sourceType == "local"
        Button {
          selectedSourceRepo = repo
        } label: {
          HStack(spacing: 10) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
              .foregroundStyle(isSelected ? appearance.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 6) {
                Text(candidate.displayLabel)
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                NativeAdaptiveBadge(
                  candidate.sourceTypeLabel,
                  tint: isOfficial || isLocal ? NativeTheme.success : NativeTheme.warning)
              }
              Text(
                "v\(candidate.pluginVersion ?? "-") · \(candidate.packageGeneration.uppercased())"
              )
              .font(.caption2.monospaced())
              .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .frame(minHeight: 54)
          .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .fill(isSelected ? appearance.accentColor.opacity(0.12) : NativeTheme.chipFill)
              .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                  .strokeBorder(
                    isSelected ? appearance.accentColor.opacity(0.55) : NativeTheme.divider,
                    lineWidth: isSelected ? 1 : 0.6)
              }
          }
        }
        .buttonStyle(.plain)
      }
    } else {
      Text("当前未检测到多源配置，将使用默认市场源安装。")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  /// 统一的语义提示条（错误/警告/说明/成功），提供图标与可选恢复动作。
  private func sourceCallout(
    icon: String,
    tint: Color,
    message: String,
    title: String? = nil,
    actionTitle: String? = nil,
    onAction: (() -> Void)? = nil
  ) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: icon)
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.top, 2)
      VStack(alignment: .leading, spacing: 2) {
        if let title, !title.isEmpty {
          Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
        }
        Text(message)
          .font(.caption)
          .foregroundStyle(title == nil ? .primary : .secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      if let actionTitle, let onAction {
        Button(actionTitle, action: onAction)
          .font(.caption.weight(.semibold))
          .foregroundStyle(tint)
          .buttonStyle(.borderless)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(tint.opacity(0.12))
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(tint.opacity(0.30), lineWidth: 0.6)
        }
    }
  }

  /// 评分查看与提交区（已安装插件可交互打分）。
  private var ratingSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("社区评分")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
      CinematicPanel(padding: 13) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(plugin.installed ? "为该插件打分" : "安装后可参与社区评分")
              .font(.subheadline.weight(.medium))
            if let cnt = liveRating?.ratingCount ?? ratingSummary?.ratingCount, cnt > 0 {
              Text("共 \(cnt) 次评分")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
          }
          Spacer()
          HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { star in
              Button {
                guard plugin.installed, !isRatingSubmitting else { return }
                Task { await submitRating(star) }
              } label: {
                Image(systemName: star <= userStars ? "star.fill" : "star")
                  .font(.body)
                  .foregroundStyle(star <= userStars ? NativeTheme.warning : Color.secondary)
              }
              .buttonStyle(.plain)
              .disabled(!plugin.installed || isRatingSubmitting)
            }
          }
        }
      }
    }
  }

  /// 文档与仓库链接。
  @ViewBuilder
  private var linksSection: some View {
    let homeURL = plugin.projectHomeURL
    if docURL != nil || homeURL != nil {
      VStack(alignment: .leading, spacing: 8) {
        Text("文档与源码")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 4)
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            if let docURL {
              Button {
                openURL(docURL)
              } label: {
                HStack {
                  Label("使用说明与 README", systemImage: "book")
                  Spacer()
                  Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
              }
              .buttonStyle(.plain)
            }
            if docURL != nil && homeURL != nil {
              Divider().overlay(NativeTheme.divider)
            }
            if let homeURL {
              Button {
                openURL(homeURL)
              } label: {
                HStack {
                  Label("打开项目主页", systemImage: "safari")
                  Spacer()
                  Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }
  }

  private func bootstrap() async {
    isLoading = true
    defer { isLoading = false }
    selectedSourceRepo = plugin.repoURL ?? ""
    async let sourcesTask: Void = loadSourceOptions(force: false, clearOutcome: true)
    async let ratingTask: Void = loadRating()
    async let docTask: Void = loadDocumentation()
    _ = await (sourcesTask, ratingTask, docTask)
  }

  private func loadSourceOptions(force: Bool, clearOutcome: Bool) async {
    guard canManageSource else {
      sourceOptions = nil
      sourceError = nil
      sourceLoading = false
      return
    }
    sourceLoading = true
    sourceError = nil
    if clearOutcome { sourceOutcome = nil }
    selectedBindingKey = nil
    pendingSourceConfirmation = nil
    defer { sourceLoading = false }
    do {
      let query = force ? [URLQueryItem(name: "force", value: "true")] : []
      let ep = try APIEndpoint(
        path: ["plugin", "source", sourcePluginID, "options"], query: query,
        responseContract: .payload)
      let resp = try await session.request(
        ep, as: PluginSourceOptionsResponse.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      guard resp.success != false, let data = resp.options else {
        sourceOptions = nil
        sourceError = resp.message ?? "来源信息暂时无法读取，请稍后重试"
        return
      }
      guard data.pluginID == sourcePluginID else {
        sourceOptions = nil
        sourceError = "插件来源响应 ID 不匹配，请重新读取"
        return
      }
      sourceOptions = data
      if !plugin.installed, selectedSourceRepo.isEmpty,
        let first = data.installCandidates.first?.repoURL
      {
        selectedSourceRepo = first
      }
    } catch {
      sourceOptions = nil
      sourceError =
        error.localizedDescription.isEmpty
        ? "来源信息暂时无法读取，请稍后重试" : error.localizedDescription
    }
  }

  private func loadRating() async {
    guard let ep = try? APIEndpoint(path: ["plugin", "rating", sourcePluginID]),
      let loaded = try? await session.request(
        ep, as: NativePluginRatingSummary.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    else { return }
    liveRating = loaded
    userStars = Int((loaded.userRating ?? 0).rounded())
  }

  private func loadDocumentation() async {
    guard let repo = plugin.repoURL, !repo.isEmpty,
      let ep = try? APIEndpoint(
        path: ["plugin", "readme", sourcePluginID],
        query: [URLQueryItem(name: "repo_url", value: repo)]),
      let doc = try? await session.request(
        ep, as: NativePluginDocumentation.self,
        requiring: PermissionRequirement(category: .admin)
      ).value,
      let raw = doc.url ?? doc.readmeURL,
      let url = URL(string: raw),
      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
    else { return }
    docURL = url
  }

  private func installOrUpdate(releaseVersion: String?) async {
    isInstalling = true
    bannerMessage = nil
    defer { isInstalling = false }
    let chosenRepo = selectedSourceRepo.isEmpty ? (plugin.repoURL ?? "") : selectedSourceRepo
    do {
      if !plugin.installed, !chosenRepo.isEmpty, !chosenRepo.hasPrefix("local://"),
        (sourceOptions?.candidates.count ?? 0) > 1
      {
        let payload = NativePluginSourceInstallPayload(
          repoURL: chosenRepo, releaseVersion: releaseVersion, force: true)
        let body = try JSONEncoder().encode(payload)
        let ep = try APIEndpoint(
          path: ["plugin", "source", sourcePluginID, "install"],
          method: .post, body: body, responseContract: .payload, timeout: 90)
        let resp = try await session.request(
          ep, as: NativePluginSimpleResponse.self,
          requiring: PermissionRequirement(category: .admin)
        ).value
        if resp.success == false {
          bannerIsError = true
          bannerMessage = resp.message ?? "安装插件失败。"
          return
        }
      } else {
        var query = [URLQueryItem(name: "force", value: "true")]
        if !chosenRepo.isEmpty { query.append(URLQueryItem(name: "repo_url", value: chosenRepo)) }
        if let releaseVersion, !releaseVersion.isEmpty {
          query.append(URLQueryItem(name: "release_version", value: releaseVersion))
        }
        let ep = try APIEndpoint(
          path: ["plugin", "install", sourcePluginID], query: query,
          responseContract: .payload, timeout: 90)
        let resp = try await session.request(
          ep, as: NativePluginSimpleResponse.self,
          requiring: PermissionRequirement(category: .admin)
        ).value
        if resp.success == false {
          bannerIsError = true
          bannerMessage = resp.message ?? "安装插件失败。"
          return
        }
      }
      let verSuffix = releaseVersion.map { " (\($0))" } ?? ""
      onCompleted("「\(plugin.displayName)」\(verSuffix) 安装/更新已完成。")
      dismiss()
    } catch {
      bannerIsError = true
      bannerMessage = "安装/更新失败：\(error.localizedDescription)"
    }
  }

  private func applySourceConfirmation(_ pending: PluginSourceConfirmation) async {
    guard canManageSource, !isSourceBusy else { return }
    guard let repo = PluginSourceBinding.safeURL(pending.target.repoURL) else {
      sourceError = "请选择有效的在线仓库，本地来源不能用于在线绑定"
      pendingSourceConfirmation = nil
      return
    }
    if let rev = pending.expectedRevision, rev < 1 {
      sourceError = "来源版本无效，请重新读取后再更换仓库"
      pendingSourceConfirmation = nil
      return
    }
    isSourceBusy = true
    sourceError = nil
    sourceOutcome = nil
    bannerMessage = nil
    defer { isSourceBusy = false }
    do {
      let body: Data
      let path: [String]
      if let revision = pending.expectedRevision {
        let payload = NativePluginSourceChangePayload(
          repoURL: repo, expectedRevision: revision, releaseVersion: nil)
        body = try JSONEncoder().encode(payload)
        path = ["plugin", "source", sourcePluginID]
      } else {
        let payload = NativePluginSourceInstallPayload(
          repoURL: repo, releaseVersion: nil, force: true)
        body = try JSONEncoder().encode(payload)
        path = ["plugin", "source", sourcePluginID, "install"]
      }
      let ep = try APIEndpoint(
        path: path, method: .post, body: body, responseContract: .payload, timeout: 90)
      let resp = try await session.request(
        ep, as: NativePluginEnvelope<PluginSourceInstallOutcome>.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      pendingSourceConfirmation = nil
      sourceChoicesOpen = false
      selectedBindingKey = nil
      if resp.success == false {
        sourceOptions = nil
        sourceError = "\(resp.message ?? "仓库操作未能确认")。请重新读取来源信息确认结果，不要重复提交。"
        return
      }
      let outcome = PluginSourceInstallOutcome(
        restartRequired: resp.data?.restartRequired == true,
        message: resp.message
      )
      sourceOutcome = outcome
      onCompleted(
        outcome.restartRequired
          ? "「\(plugin.displayName)」仓库操作已完成，重启 MoviePilot 后完成依赖更新。"
          : "「\(plugin.displayName)」仓库操作已完成。")
      await loadSourceOptions(force: true, clearOutcome: false)
    } catch {
      pendingSourceConfirmation = nil
      sourceChoicesOpen = false
      selectedBindingKey = nil
      sourceOptions = nil
      sourceError = "\(error.localizedDescription)。请重新读取来源信息确认结果，不要重复提交。"
    }
  }

  private func submitRating(_ stars: Int) async {
    isRatingSubmitting = true
    defer { isRatingSubmitting = false }
    do {
      let body = try JSONEncoder().encode(["rating": stars])
      let ep = try APIEndpoint(
        path: ["plugin", "rating", sourcePluginID], method: .post, body: body,
        responseContract: .payload)
      let resp = try await session.request(
        ep, as: NativePluginEnvelope<NativePluginRatingSummary>.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      if resp.success == false {
        bannerIsError = true
        bannerMessage = resp.message ?? "评分提交失败。"
        return
      }
      userStars = stars
      if let updated = resp.data { liveRating = updated }
      bannerIsError = false
      bannerMessage = "已提交 \(stars) 星评分。"
    } catch {
      bannerIsError = true
      bannerMessage = "评分提交失败：\(error.localizedDescription)"
    }
  }
}

/// 独立版本历史与指定 Release 安装弹窗（对标 Web `PluginVersionHistoryDialog.vue`，与安装详情弹窗分离）。
@MainActor
private struct NativePluginVersionHistorySheet: View {
  enum ActionMode {
    case install
    case update
  }

  private struct MergedVersionRow: Identifiable {
    let versionKey: String
    let installVersion: String?
    let notes: String
    let isCurrent: Bool
    let isLatest: Bool

    var id: String { versionKey }
  }

  let session: NativeSession
  let plugin: NativeMarketPluginRecord
  let actionMode: ActionMode
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var releases: NativePluginReleaseData?
  @State private var declaredHistory: [String: String] = [:]
  @State private var isLoading = true
  @State private var isInstalling = false
  @State private var pendingVersion: String?
  @State private var bannerMessage: String?
  @State private var bannerIsError = false

  private var sourcePluginID: String {
    plugin.sourcePluginID?.isEmpty == false ? plugin.sourcePluginID! : plugin.id
  }

  private var mergedRows: [MergedVersionRow] {
    var notesByKey: [String: String] = [:]
    var releaseByKey: [String: NativePluginReleaseItem] = [:]
    for item in releases?.items ?? [] {
      let rawVer = (item.version ?? item.tagName ?? "").trimmingCharacters(
        in: .whitespacesAndNewlines)
      guard !rawVer.isEmpty else { continue }
      let key = Self.normalizeVersionKey(rawVer)
      releaseByKey[key] = item
      let body = (item.description ?? item.body ?? "").trimmingCharacters(
        in: .whitespacesAndNewlines)
      notesByKey[key] = declaredHistory[key] ?? declaredHistory[rawVer] ?? body
    }
    for (ver, desc) in declaredHistory {
      let key = Self.normalizeVersionKey(ver)
      if notesByKey[key] == nil || notesByKey[key]?.isEmpty == true {
        notesByKey[key] = desc
      }
    }
    let sortedKeys = notesByKey.keys.sorted { Self.compareVersions($0, $1) > 0 }
    let currentKey = Self.normalizeVersionKey(releases?.currentVersion ?? plugin.version)
    let latestKey =
      (releases?.latestVersion).map(Self.normalizeVersionKey) ?? sortedKeys.first ?? ""
    return sortedKeys.map { key in
      let release = releaseByKey[key]
      let installVer = release?.version ?? release?.tagName
      return MergedVersionRow(
        versionKey: key,
        installVersion: installVer,
        notes: notesByKey[key] ?? "",
        isCurrent: plugin.installed && !currentKey.isEmpty && key == currentKey,
        isLatest: !latestKey.isEmpty && key == latestKey
      )
    }
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            CinematicPanel(padding: 14) {
              HStack(spacing: 12) {
                NativePluginIconView(
                  session: session, iconReference: plugin.pluginIcon, size: 46, cornerRadius: 12,
                  inactive: false)
                VStack(alignment: .leading, spacing: 3) {
                  Text(plugin.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                  HStack(spacing: 8) {
                    if !plugin.version.isEmpty {
                      Text(plugin.installed ? "当前 v\(plugin.version)" : "最新 v\(plugin.version)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(appearance.accentColor)
                    }
                    if !plugin.author.isEmpty {
                      Text(plugin.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                  }
                }
                Spacer(minLength: 0)
              }
            }

            if let bannerMessage {
              CinematicPanel(padding: 11) {
                HStack(spacing: 8) {
                  Image(
                    systemName: bannerIsError
                      ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                  )
                  .foregroundStyle(bannerIsError ? NativeTheme.warning : NativeTheme.success)
                  Text(bannerMessage).font(.caption).foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            if isLoading && mergedRows.isEmpty {
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  ForEach(0..<4, id: \.self) { idx in
                    if idx > 0 { CinematicFormDivider() }
                    VStack(alignment: .leading, spacing: 6) {
                      HStack(spacing: 8) {
                        NativeSkeletonBlock(width: 58, height: 15, cornerRadius: 5)
                        if idx == 0 {
                          NativeSkeletonBlock(width: 52, height: 18, cornerRadius: 9)
                        }
                        Spacer(minLength: 4)
                        if idx > 0 {
                          NativeSkeletonBlock(width: 64, height: 24, cornerRadius: 12)
                        }
                      }
                      NativeSkeletonBlock(height: 12, cornerRadius: 4)
                      NativeSkeletonBlock(width: 196, height: 12, cornerRadius: 4)
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                  }
                }
              }
              .nativeSkeletonShimmer()
              .transition(.opacity)
            } else if mergedRows.isEmpty {
              CinematicPanel(padding: 16) {
                Text("暂无版本更新历史记录")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, minHeight: 80)
              }
            } else {
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  ForEach(Array(mergedRows.enumerated()), id: \.element.id) { idx, row in
                    if idx > 0 { CinematicFormDivider() }
                    VStack(alignment: .leading, spacing: 6) {
                      HStack(spacing: 8) {
                        Text(row.versionKey)
                          .font(.subheadline.monospaced().weight(.semibold))
                          .foregroundStyle(.primary)
                        if row.isCurrent {
                          NativeAdaptiveBadge("当前版本", tint: NativeTheme.success)
                        } else if row.isLatest {
                          NativeAdaptiveBadge("最新", tint: appearance.accentColor)
                        }
                        Spacer(minLength: 4)
                        if let installVer = row.installVersion, !installVer.isEmpty, !row.isCurrent
                        {
                          Button {
                            pendingVersion = installVer
                          } label: {
                            Text(actionMode == .update ? "安装此版" : "安装")
                              .font(.caption.weight(.semibold))
                              .foregroundStyle(appearance.accentColor)
                              .padding(.horizontal, 10)
                              .padding(.vertical, 5)
                              .background(appearance.accentColor.opacity(0.14), in: Capsule())
                          }
                          .buttonStyle(.plain)
                          .disabled(isInstalling)
                        }
                      }
                      if !row.notes.isEmpty {
                        Text(row.notes)
                          .font(.caption)
                          .foregroundStyle(.secondary)
                          .fixedSize(horizontal: false, vertical: true)
                      }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                  }
                }
              }
            }
          }
          .frame(maxWidth: 760)
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle("版本历史")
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
        }
      }
      .alert(
        "安装指定版本",
        isPresented: Binding(
          get: { pendingVersion != nil }, set: { if !$0 { pendingVersion = nil } }),
        presenting: pendingVersion
      ) { version in
        Button("确认安装") {
          Task { await installRelease(version) }
        }
        Button("取消", role: .cancel) {}
      } message: { version in
        Text("确认安装「\(plugin.displayName)」的 \(version) 版本吗？")
      }
      .task { await loadVersionHistory() }
    }
    .nativeGlassSheet()
  }

  private func loadVersionHistory() async {
    isLoading = true
    defer { isLoading = false }
    if let dict = plugin.history {
      declaredHistory = dict
    }
    async let releasesTask: Void = loadReleases()
    async let historyTask: Void = loadDeclaredHistory()
    _ = await (releasesTask, historyTask)
  }

  private func loadReleases() async {
    var query: [URLQueryItem] = []
    if let repo = plugin.repoURL, !repo.isEmpty {
      query.append(URLQueryItem(name: "repo_url", value: repo))
    }
    guard let ep = try? APIEndpoint(path: ["plugin", "releases", sourcePluginID], query: query),
      let loaded = try? await session.request(
        ep, as: NativePluginReleaseData.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    else { return }
    releases = loaded
  }

  private func loadDeclaredHistory() async {
    guard
      let ep = try? APIEndpoint(
        path: ["plugin", "history", sourcePluginID],
        query: [URLQueryItem(name: "force", value: "false")]),
      let loaded = try? await session.request(
        ep, as: NativeMarketPluginRecord.self,
        requiring: PermissionRequirement(category: .admin)
      ).value,
      let dict = loaded.history, !dict.isEmpty
    else { return }
    declaredHistory = dict
  }

  private func installRelease(_ version: String) async {
    isInstalling = true
    bannerMessage = nil
    defer { isInstalling = false }
    do {
      var query = [
        URLQueryItem(name: "force", value: "true"),
        URLQueryItem(name: "release_version", value: version),
      ]
      if let repo = plugin.repoURL, !repo.isEmpty {
        query.append(URLQueryItem(name: "repo_url", value: repo))
      }
      let ep = try APIEndpoint(
        path: ["plugin", "install", sourcePluginID], query: query,
        responseContract: .payload, timeout: 90)
      let resp = try await session.request(
        ep, as: NativePluginSimpleResponse.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      if resp.success == false {
        bannerIsError = true
        bannerMessage = resp.message ?? "安装指定版本失败。"
        return
      }
      onCompleted("「\(plugin.displayName)」(\(version)) 安装已完成。")
      dismiss()
    } catch {
      bannerIsError = true
      bannerMessage = "安装失败：\(error.localizedDescription)"
    }
  }

  private static func normalizeVersionKey(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    return trimmed.lowercased().hasPrefix("v") ? trimmed : "v\(trimmed)"
  }

  private static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
    let lp = versionParts(lhs)
    let rp = versionParts(rhs)
    let n = max(lp.count, rp.count)
    for i in 0..<n {
      let a = i < lp.count ? lp[i] : 0
      let b = i < rp.count ? rp[i] : 0
      if a != b { return a < b ? -1 : 1 }
    }
    return 0
  }

  private static func versionParts(_ raw: String) -> [Int] {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased().hasPrefix("v") { trimmed.removeFirst() }
    return trimmed.split(whereSeparator: { $0 == "." || $0 == "-" }).map { Int($0) ?? 0 }
  }
}

/// 创建/恢复插件分身弹窗（对标 Web `PluginCloneDialog.vue`，采用 iOS 设置分组表单风格）：
/// 自动查询 `GET /api/v1/plugin/clone/{id}/restorable` 并提交 `POST /api/v1/plugin/clone/{id}`。
@MainActor
private struct NativePluginCloneSheet: View {
  let session: NativeSession
  let plugin: NativeMarketPluginRecord
  let onCloned: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var suffix = ""
  @State private var name: String
  @State private var descriptionText: String
  @State private var iconText: String
  @State private var restorePrevious = true
  @State private var restorable: [NativeRestorableClone] = []
  @State private var isSubmitting = false
  @State private var errorMessage: String?

  init(
    session: NativeSession,
    plugin: NativeMarketPluginRecord,
    onCloned: @escaping (String) -> Void
  ) {
    self.session = session
    self.plugin = plugin
    self.onCloned = onCloned
    _name = State(initialValue: "\(plugin.displayName) 分身")
    _descriptionText = State(initialValue: plugin.summary)
    _iconText = State(initialValue: plugin.pluginIcon ?? "")
  }

  private var suffixValidationError: String? {
    let trimmed = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed.count > 20 { return "后缀最长 20 个字符" }
    let valid = trimmed.unicodeScalars.allSatisfy {
      ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90)
        || ($0.value >= 97 && $0.value <= 122)
    }
    return valid ? nil : "后缀仅允许英文字母或数字（A-Z, a-z, 0-9）"
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            if let errorMessage {
              CinematicPanel(padding: 12) {
                HStack(spacing: 8) {
                  Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(NativeTheme.danger)
                  Text(errorMessage).font(.caption).foregroundStyle(NativeTheme.danger)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            if !restorable.isEmpty {
              VStack(alignment: .leading, spacing: 8) {
                Text("可恢复的已停用分身")
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 8)
                CinematicPanel(padding: 0) {
                  VStack(spacing: 0) {
                    ForEach(Array(restorable.enumerated()), id: \.element.id) { idx, item in
                      if idx > 0 { CinematicFormDivider() }
                      let selected = suffix.lowercased() == item.suffix.lowercased()
                      Button {
                        suffix = item.suffix
                        if let oldName = item.name, !oldName.isEmpty { name = oldName }
                      } label: {
                        HStack(spacing: 10) {
                          VStack(alignment: .leading, spacing: 2) {
                            Text(item.name?.isEmpty == false ? item.name! : item.instanceID)
                              .font(.subheadline.weight(.medium))
                              .foregroundStyle(.primary)
                            Text("后缀：\(item.suffix) · \(item.instanceID)")
                              .font(.caption.monospaced())
                              .foregroundStyle(.secondary)
                          }
                          Spacer()
                          if selected {
                            Image(systemName: "checkmark")
                              .font(.subheadline.weight(.semibold))
                              .foregroundStyle(appearance.accentColor)
                          }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                      }
                      .buttonStyle(.plain)
                    }
                  }
                }
                Text("点选已有记录可快速填入对应后缀与名称。")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 8)
              }
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("基本信息")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  settingsInputRow(
                    title: "分身后缀", placeholder: "留空自动分配，如 2 或 alt", text: $suffix)
                  CinematicFormDivider()
                  settingsInputRow(title: "分身名称", placeholder: "输入分身展示名", text: $name)
                  CinematicFormDivider()
                  settingsInputRow(title: "分身描述", placeholder: "可选", text: $descriptionText)
                  CinematicFormDivider()
                  settingsInputRow(title: "自定义图标", placeholder: "可选图标名或链接", text: $iconText)
                }
              }
              if let suffixValidationError {
                Text(suffixValidationError)
                  .font(.caption)
                  .foregroundStyle(NativeTheme.danger)
                  .padding(.horizontal, 8)
              } else {
                Text("后缀仅允许英文字母或数字（A-Z, a-z, 0-9），最长 20 位，留空自动分配。")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 8)
              }
            }

            VStack(alignment: .leading, spacing: 8) {
              Text("配置恢复")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                Toggle("恢复历史配置", isOn: $restorePrevious)
                  .font(.body)
                  .tint(appearance.accentColor)
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                  .frame(minHeight: 52)
              }
              Text("若该后缀留有已停用的历史配置，创建分身时自动恢复原配置。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            }
          }
          .frame(maxWidth: 740, alignment: .leading)
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle("创建插件分身")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await submitClone() }
          } label: {
            if isSubmitting {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text("创建").fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(isSubmitting || suffixValidationError != nil)
        }
      }
      .task { await loadRestorable() }
    }
    .nativeGlassSheet()
  }

  private func settingsInputRow(title: String, placeholder: String, text: Binding<String>)
    -> some View
  {
    HStack(spacing: 12) {
      Text(title)
        .font(.body)
        .foregroundStyle(.primary)
        .frame(width: 88, alignment: .leading)
      TextField(placeholder, text: text)
        .font(.subheadline)
        .multilineTextAlignment(.trailing)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(minHeight: 52)
  }

  private func loadRestorable() async {
    guard let ep = try? APIEndpoint(path: ["plugin", "clone", plugin.id, "restorable"]),
      let loaded = try? await session.request(
        ep, as: [NativeRestorableClone].self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    else { return }
    restorable = loaded
  }

  private func submitClone() async {
    isSubmitting = true
    errorMessage = nil
    defer { isSubmitting = false }
    let trimmedSuffix = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
    let payload = NativePluginClonePayload(
      suffix: trimmedSuffix.isEmpty ? nil : trimmedSuffix,
      name: name.trimmingCharacters(in: .whitespacesAndNewlines),
      description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
      icon: iconText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? nil : iconText.trimmingCharacters(in: .whitespacesAndNewlines),
      restorePrevious: restorePrevious)
    do {
      let body = try JSONEncoder().encode(payload)
      let ep = try APIEndpoint(
        path: ["plugin", "clone", plugin.id], method: .post, body: body,
        responseContract: .payload, timeout: 45)
      let resp = try await session.request(
        ep, as: NativePluginEnvelope<NativePluginCloneOutcome>.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      if resp.success == false {
        errorMessage = resp.message ?? "创建插件分身失败。"
        return
      }
      let newID = resp.data?.instanceID ?? ""
      onCloned(newID.isEmpty ? "已成功创建「\(plugin.displayName)」的分身。" : "已创建分身：\(newID)。")
      dismiss()
    } catch {
      errorMessage = "创建插件分身失败：\(error.localizedDescription)"
    }
  }
}

/// 插件日志弹窗直接复用实时日志工具，只注入插件文件名、标题和关闭入口。
@MainActor
private struct NativePluginLogSheet: View {
  let session: NativeSession
  let plugin: NativeMarketPluginRecord

  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      NativeDiagnosticsToolsPage(
        session: session, initialTool: .liveLog,
        logfile: "plugins/\(plugin.id.lowercased()).log",
        logTitle: "\(plugin.displayName) 日志"
      )
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
          }
          .tint(.primary)
          .accessibilityLabel("关闭")
          .accessibilityIdentifier("native-plugin-log-close")
        }
      }
    }
    .nativeGlassSheet()
  }

}

/// 插件运行能力只读诊断弹窗（`GET /api/v1/plugin/runtime/capabilities?plugin_id={id}`）。
@MainActor
private struct NativePluginCapabilitiesSheet: View {
  let session: NativeSession
  let plugin: NativeMarketPluginRecord

  @Environment(\.dismiss) private var dismiss
  @State private var capabilities: NativePluginCapabilitiesData?
  @State private var isLoading = true

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if isLoading {
              VStack(alignment: .leading, spacing: 14) {
                ForEach(["注册命令", "定时服务", "工作流动作"], id: \.self) { sectionTitle in
                  VStack(alignment: .leading, spacing: 6) {
                    Text(sectionTitle)
                      .font(.caption.weight(.semibold))
                      .foregroundStyle(.secondary)
                      .padding(.horizontal, 4)
                    CinematicPanel(padding: 13) {
                      VStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<2, id: \.self) { idx in
                          if idx > 0 { Divider().overlay(NativeTheme.divider) }
                          HStack {
                            NativeSkeletonBlock(width: 112, height: 14, cornerRadius: 5)
                            Spacer(minLength: 8)
                            NativeSkeletonBlock(width: 84, height: 12, cornerRadius: 4)
                          }
                        }
                      }
                    }
                  }
                }
              }
              .nativeSkeletonShimmer()
              .transition(.opacity)
            } else if let cap = capabilities {
              capabilityCard(
                title: "注册命令 (\(cap.commands.count))",
                rows: cap.commands.map { ($0.cmd, $0.desc ?? "") })
              capabilityCard(
                title: "定时服务 (\(cap.services.count))",
                rows: cap.services.map { ($0.name ?? $0.id, $0.trigger ?? "") })
              let flatActions = cap.actions.flatMap(\.actions)
              capabilityCard(
                title: "工作流动作 (\(flatActions.count))",
                rows: flatActions.map { ($0.name ?? $0.id, $0.id) })
            } else {
              Text("暂未读取到插件运行能力").font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 140)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
      }
      .navigationTitle("运行能力")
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
        }
      }
      .task { await load() }
    }
    .nativeGlassSheet()
  }

  private func capabilityCard(title: String, rows: [(String, String)]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(
        .horizontal, 4)
      CinematicPanel(padding: 13) {
        if rows.isEmpty {
          Text("无").font(.caption).foregroundStyle(.secondary).frame(
            maxWidth: .infinity, alignment: .leading)
        } else {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
              if idx > 0 { Divider().overlay(NativeTheme.divider) }
              HStack {
                Text(row.0).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if !row.1.isEmpty {
                  Text(row.1).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
              }
            }
          }
        }
      }
    }
  }

  private func load() async {
    defer { isLoading = false }
    guard
      let ep = try? APIEndpoint(
        path: ["plugin", "runtime", "capabilities"],
        query: [URLQueryItem(name: "plugin_id", value: plugin.id)],
        responseContract: .payload),
      let resp = try? await session.request(
        ep, as: NativePluginEnvelope<NativePluginCapabilitiesData>.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    else { return }
    capabilities = resp.data
  }
}

/// 插件持久化数据键摘要弹窗（`GET /api/v1/plugin/runtime/{id}/data/summary`，不含敏感原值）。
@MainActor
private struct NativePluginDataSummarySheet: View {
  let session: NativeSession
  let plugin: NativeMarketPluginRecord

  @Environment(\.dismiss) private var dismiss
  @State private var summary: NativePluginDataSummaryData?
  @State private var isLoading = true

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if isLoading {
              VStack(alignment: .leading, spacing: 14) {
                CinematicPanel(padding: 13) {
                  HStack {
                    VStack(alignment: .leading, spacing: 5) {
                      Text("持久化键总数").font(.caption).foregroundStyle(.secondary)
                      NativeSkeletonBlock(width: 48, height: 22, cornerRadius: 6)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 5) {
                      Text("总字符估算").font(.caption).foregroundStyle(.secondary)
                      NativeSkeletonBlock(width: 68, height: 22, cornerRadius: 6)
                    }
                  }
                }
                CinematicPanel(padding: 13) {
                  VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<4, id: \.self) { idx in
                      if idx > 0 { Divider().overlay(NativeTheme.divider) }
                      HStack {
                        NativeSkeletonBlock(width: 128, height: 13, cornerRadius: 4)
                        Spacer()
                        NativeSkeletonBlock(width: 48, height: 18, cornerRadius: 9)
                      }
                    }
                  }
                }
              }
              .nativeSkeletonShimmer()
              .transition(.opacity)
            } else if let s = summary {
              CinematicPanel(padding: 13) {
                HStack {
                  VStack(alignment: .leading, spacing: 3) {
                    Text("持久化键总数").font(.caption).foregroundStyle(.secondary)
                    Text("\(s.count)").font(.title3.monospacedDigit().bold())
                  }
                  Spacer()
                  VStack(alignment: .trailing, spacing: 3) {
                    Text("总字符估算").font(.caption).foregroundStyle(.secondary)
                    Text("\(s.totalChars)").font(.title3.monospacedDigit().bold())
                  }
                }
              }
              if !s.keys.isEmpty {
                CinematicPanel(padding: 13) {
                  VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(s.keys.enumerated()), id: \.offset) { idx, item in
                      if idx > 0 { Divider().overlay(NativeTheme.divider) }
                      HStack {
                        Text(item.key).font(.caption.monospaced().weight(.medium))
                        Spacer()
                        NativeAdaptiveBadge(item.valueType, tint: NativeTheme.info)
                      }
                    }
                  }
                }
              }
            } else {
              Text("暂未读取到插件数据摘要").font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 140)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
      }
      .navigationTitle("数据摘要")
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
        }
      }
      .task { await load() }
    }
    .nativeGlassSheet()
  }

  private func load() async {
    defer { isLoading = false }
    guard
      let ep = try? APIEndpoint(
        path: ["plugin", "runtime", plugin.id, "data", "summary"], responseContract: .payload),
      let resp = try? await session.request(
        ep, as: NativePluginEnvelope<NativePluginDataSummaryData>.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
    else { return }
    summary = resp.data
  }
}

/// 插件实例管理弹窗（对标 Web `PluginInstanceManageDialog.vue`）：
/// 管理本体与各分身的启停、默认调用目标及独立日志等级覆盖。
@MainActor
private struct NativePluginInstanceManageSheet: View {
  let session: NativeSession
  let plugin: NativeMarketPluginRecord
  let allInstalled: [NativeMarketPluginRecord]
  let onUpdated: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var logLevels: [String: NativePluginLogLevelItem] = [:]
  @State private var busyID: String?
  @State private var statusMessage: String?

  private var sourceID: String {
    plugin.isInstance ? (plugin.sourcePluginID ?? plugin.id) : plugin.id
  }

  private var relatedInstances: [NativeMarketPluginRecord] {
    allInstalled.filter { item in
      let sid = item.isInstance ? (item.sourcePluginID ?? item.id) : item.id
      return sid.lowercased() == sourceID.lowercased()
    }
  }

  private let levels = ["DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"]

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if let statusMessage {
              CinematicPanel(padding: 11) {
                Text(statusMessage).font(.caption).foregroundStyle(.primary)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            ForEach(relatedInstances) { inst in
              let levelInfo = logLevels[inst.id] ?? logLevels[inst.id.lowercased()]
              CinematicPanel(padding: 13) {
                VStack(alignment: .leading, spacing: 10) {
                  HStack {
                    VStack(alignment: .leading, spacing: 2) {
                      HStack(spacing: 6) {
                        Text(inst.displayName).font(.subheadline.weight(.semibold))
                        if !inst.isInstance {
                          NativeAdaptiveBadge("本体", tint: NativeTheme.brand)
                        } else {
                          NativeAdaptiveBadge("分身", tint: NativeTheme.info)
                        }
                        if inst.isDefaultTarget {
                          NativeAdaptiveBadge("默认目标", tint: NativeTheme.success)
                        }
                      }
                      Text(inst.id).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busyID == inst.id {
                      ProgressView().controlSize(.small)
                    }
                  }

                  Divider().overlay(NativeTheme.divider)

                  HStack(spacing: 10) {
                    Menu {
                      ForEach(levels, id: \.self) { level in
                        Button(level) {
                          Task { await setLogLevel(instanceID: inst.id, level: level) }
                        }
                      }
                      Divider()
                      Button("恢复全局日志等级") {
                        Task { await clearLogLevel(instanceID: inst.id) }
                      }
                    } label: {
                      Label(
                        "日志：\(levelInfo?.effectiveLevel ?? "默认")",
                        systemImage: "slider.horizontal.3"
                      )
                      .font(.caption.weight(.medium))
                      .foregroundStyle(NativeTheme.brand)
                      .padding(.horizontal, 10)
                      .padding(.vertical, 6)
                      .background { Capsule().fill(NativeTheme.brand.opacity(0.14)) }
                    }

                    if relatedInstances.count > 1 {
                      Button {
                        Task {
                          await toggleDefaultTarget(
                            instanceID: inst.id, currentlyDefault: inst.isDefaultTarget)
                        }
                      } label: {
                        Text(inst.isDefaultTarget ? "取消默认目标" : "设为默认目标")
                          .font(.caption.weight(.medium))
                          .foregroundStyle(.primary)
                          .padding(.horizontal, 10)
                          .padding(.vertical, 6)
                          .background { Capsule().fill(NativeTheme.chipFill) }
                      }
                      .buttonStyle(.plain)
                    }

                    Spacer(minLength: 0)
                  }
                }
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
      }
      .navigationTitle("实例管理")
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
        }
      }
      .task { await loadLogLevels() }
    }
    .nativeGlassSheet()
  }

  private func loadLogLevels() async {
    guard
      let ep = try? APIEndpoint(
        path: ["plugin", "loglevel", sourceID], responseContract: .payload),
      let resp = try? await session.request(
        ep, as: NativePluginEnvelope<NativePluginLogLevelOverview>.self,
        requiring: PermissionRequirement(category: .admin)
      ).value,
      let items = resp.data?.instances
    else { return }
    var map: [String: NativePluginLogLevelItem] = [:]
    for item in items {
      map[item.instanceID] = item
      map[item.instanceID.lowercased()] = item
    }
    logLevels = map
  }

  private func setLogLevel(instanceID: String, level: String) async {
    busyID = instanceID
    defer { busyID = nil }
    do {
      let body = try JSONEncoder().encode(["level": level])
      let ep = try APIEndpoint(
        path: ["plugin", "loglevel", sourceID, instanceID], method: .put, body: body)
      try await session.perform(ep, requiring: PermissionRequirement(category: .admin))
      statusMessage = "已将 \(instanceID) 日志等级设为 \(level)。"
      await loadLogLevels()
    } catch {
      statusMessage = "设置日志等级失败：\(error.localizedDescription)"
    }
  }

  private func clearLogLevel(instanceID: String) async {
    busyID = instanceID
    defer { busyID = nil }
    do {
      let ep = try APIEndpoint(
        path: ["plugin", "loglevel", sourceID, instanceID], method: .delete)
      try await session.perform(ep, requiring: PermissionRequirement(category: .admin))
      statusMessage = "已清除 \(instanceID) 的独立日志等级覆盖。"
      await loadLogLevels()
    } catch {
      statusMessage = "清除日志等级失败：\(error.localizedDescription)"
    }
  }

  private func toggleDefaultTarget(instanceID: String, currentlyDefault: Bool) async {
    busyID = instanceID
    defer { busyID = nil }
    do {
      let ep = try APIEndpoint(
        path: ["plugin", "instances", sourceID, instanceID, "default_target"],
        method: currentlyDefault ? .delete : .put)
      try await session.perform(ep, requiring: PermissionRequirement(category: .admin))
      onUpdated(currentlyDefault ? "已取消 \(instanceID) 的默认调用目标。" : "已将 \(instanceID) 设为默认调用目标。")
      dismiss()
    } catch {
      statusMessage = "更新默认调用目标失败：\(error.localizedDescription)"
    }
  }
}

// MARK: - Models

private struct NativePluginMarketFeedback {
  let isError: Bool
  let message: String
}

private struct NativePluginSimpleResponse: Decodable, Sendable {
  let success: Bool?
  let message: String?
}

private struct NativePluginEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
  let success: Bool?
  let message: String?
  let data: T?
}

private struct NativePluginRatingSummary: Decodable, Sendable {
  let averageRating: Double
  let ratingCount: Int
  let userRating: Double?

  /// 从市场页公开指标初始化详情，个人评分留待详情接口补齐。
  init(averageRating: Double, ratingCount: Int) {
    self.averageRating = averageRating
    self.ratingCount = ratingCount
    userRating = nil
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    averageRating = (try? c.decodeIfPresent(Double.self, forKey: .averageRating)) ?? 0
    ratingCount = (try? c.decodeIfPresent(Int.self, forKey: .ratingCount)) ?? 0
    userRating = try? c.decodeIfPresent(Double.self, forKey: .userRating)
  }

  private enum CodingKeys: String, CodingKey {
    case averageRating = "average_rating"
    case ratingCount = "rating_count"
    case userRating = "user_rating"
  }
}

private struct NativeMarketPluginRecord: Codable, Sendable, Identifiable, Equatable {
  let id: String
  let sourcePluginID: String?
  let isInstance: Bool
  let isDefaultTarget: Bool
  let pluginName: String?
  let pluginDesc: String?
  let pluginIcon: String?
  let pluginColor: String?
  let pluginVersion: String?
  let pluginLabel: String?
  let pluginAuthor: String?
  let authorURL: String?
  var installed: Bool
  var hasUpdate: Bool
  let hasPage: Bool
  let renderMode: String?
  let state: Bool?
  var repoURL: String?
  var installCount: Int
  let addTime: Int
  var averageRating: Double
  var ratingCount: Int
  let history: [String: String]?

  var isVuePlugin: Bool { renderMode?.lowercased() == "vue" }

  var displayName: String {
    if let pluginName, !pluginName.isEmpty { return pluginName }
    return id
  }

  var summary: String { pluginDesc ?? "" }
  var version: String { pluginVersion ?? "" }
  var author: String { pluginAuthor ?? "" }
  var isRunning: Bool { state ?? false }

  var labels: [String] {
    (pluginLabel ?? "")
      .split(whereSeparator: { $0 == "," || $0 == "，" })
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  /// 优先解析 GitHub 项目主页，回退至作者主页。
  var projectHomeURL: URL? {
    let candidate: String?
    if let repo = repoURL, !repo.isEmpty, !repo.hasPrefix("local://") {
      if repo.contains("raw.githubusercontent.com"), let rawURL = URL(string: repo) {
        let comps = rawURL.pathComponents.filter { $0 != "/" }
        candidate = comps.count >= 2 ? "https://github.com/\(comps[0])/\(comps[1])" : repo
      } else {
        candidate = repo
      }
    } else {
      candidate = authorURL
    }
    guard let candidate, let url = URL(string: candidate),
      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
    else { return nil }
    return url
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
    let rawSource = (try? container.decodeIfPresent(String.self, forKey: .sourcePluginID))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if let rawSource, !rawSource.isEmpty,
      rawSource.caseInsensitiveCompare("none") != .orderedSame,
      rawSource.caseInsensitiveCompare("null") != .orderedSame
    {
      sourcePluginID = rawSource
    } else {
      sourcePluginID = nil
    }
    isInstance = (try? container.decodeIfPresent(Bool.self, forKey: .isInstance)) ?? false
    isDefaultTarget = (try? container.decodeIfPresent(Bool.self, forKey: .isDefaultTarget)) ?? false
    pluginName = try? container.decodeIfPresent(String.self, forKey: .pluginName)
    pluginDesc = try? container.decodeIfPresent(String.self, forKey: .pluginDesc)
    pluginIcon = try? container.decodeIfPresent(String.self, forKey: .pluginIcon)
    pluginColor = try? container.decodeIfPresent(String.self, forKey: .pluginColor)
    pluginVersion = try? container.decodeIfPresent(String.self, forKey: .pluginVersion)
    pluginLabel = try? container.decodeIfPresent(String.self, forKey: .pluginLabel)
    pluginAuthor = try? container.decodeIfPresent(String.self, forKey: .pluginAuthor)
    authorURL = try? container.decodeIfPresent(String.self, forKey: .authorURL)
    installed = (try? container.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
    hasUpdate = (try? container.decodeIfPresent(Bool.self, forKey: .hasUpdate)) ?? false
    hasPage = (try? container.decodeIfPresent(Bool.self, forKey: .hasPage)) ?? false
    renderMode = try? container.decodeIfPresent(String.self, forKey: .renderMode)
    state = try? container.decodeIfPresent(Bool.self, forKey: .state)
    repoURL = try? container.decodeIfPresent(String.self, forKey: .repoURL)
    installCount = (try? container.decodeIfPresent(Int.self, forKey: .installCount)) ?? 0
    addTime = (try? container.decodeIfPresent(Int.self, forKey: .addTime)) ?? 0
    averageRating = (try? container.decodeIfPresent(Double.self, forKey: .averageRating)) ?? 0
    ratingCount = (try? container.decodeIfPresent(Int.self, forKey: .ratingCount)) ?? 0
    history = try? container.decodeIfPresent([String: String].self, forKey: .history)
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case sourcePluginID = "source_plugin_id"
    case isInstance = "is_instance"
    case isDefaultTarget = "is_default_target"
    case pluginName = "plugin_name"
    case pluginDesc = "plugin_desc"
    case pluginIcon = "plugin_icon"
    case pluginColor = "plugin_color"
    case pluginVersion = "plugin_version"
    case pluginLabel = "plugin_label"
    case pluginAuthor = "plugin_author"
    case authorURL = "author_url"
    case installed
    case hasUpdate = "has_update"
    case hasPage = "has_page"
    case renderMode = "render_mode"
    case state
    case repoURL = "repo_url"
    case installCount = "install_count"
    case addTime = "add_time"
    case averageRating = "average_rating"
    case ratingCount = "rating_count"
    case history
  }
}

private struct NativePluginSourceInstallPayload: Encodable, Sendable {
  let repoURL: String
  let releaseVersion: String?
  let force: Bool

  private enum CodingKeys: String, CodingKey {
    case repoURL = "repo_url"
    case releaseVersion = "release_version"
    case force
  }
}

private struct NativePluginSourceChangePayload: Encodable, Sendable {
  let repoURL: String
  let expectedRevision: Int
  let releaseVersion: String?

  private enum CodingKeys: String, CodingKey {
    case repoURL = "repo_url"
    case expectedRevision = "expected_revision"
    case releaseVersion = "release_version"
  }
}

private struct NativePluginReleaseItem: Decodable, Sendable {
  let version: String?
  let tagName: String?
  let description: String?
  let body: String?

  private enum CodingKeys: String, CodingKey {
    case version
    case tagName = "tag_name"
    case description, body
  }
}

private struct NativePluginReleaseData: Decodable, Sendable {
  let releaseSupported: Bool?
  let latestVersion: String?
  let currentVersion: String?
  let items: [NativePluginReleaseItem]?

  private enum CodingKeys: String, CodingKey {
    case releaseSupported = "release_supported"
    case latestVersion = "latest_version"
    case currentVersion = "current_version"
    case items
  }
}

private struct NativePluginDocumentation: Decodable, Sendable {
  let url: String?
  let readmeURL: String?

  private enum CodingKeys: String, CodingKey {
    case url
    case readmeURL = "readme_url"
  }
}

private struct NativeRestorableClone: Decodable, Sendable, Identifiable {
  let instanceID: String
  let suffix: String
  let name: String?

  var id: String { instanceID }

  private enum CodingKeys: String, CodingKey {
    case instanceID = "instance_id"
    case suffix, name
  }
}

private struct NativePluginClonePayload: Encodable, Sendable {
  let suffix: String?
  let name: String
  let description: String
  let icon: String?
  let restorePrevious: Bool

  private enum CodingKeys: String, CodingKey {
    case suffix, name, description, icon
    case restorePrevious = "restore_previous"
  }
}

private struct NativePluginCloneOutcome: Decodable, Sendable {
  let instanceID: String?
  private enum CodingKeys: String, CodingKey {
    case instanceID = "instance_id"
  }
}

private struct NativePluginCapabilitiesData: Decodable, Sendable {
  struct CommandItem: Decodable, Sendable {
    let cmd: String
    let desc: String?
  }
  struct ActionItem: Decodable, Sendable {
    let id: String
    let name: String?
  }
  struct ActionGroup: Decodable, Sendable {
    let actions: [ActionItem]
  }
  struct ServiceItem: Decodable, Sendable {
    let id: String
    let name: String?
    let trigger: String?
  }
  let commands: [CommandItem]
  let actions: [ActionGroup]
  let services: [ServiceItem]
}

private struct NativePluginDataSummaryData: Decodable, Sendable {
  struct KeyItem: Decodable, Sendable {
    let key: String
    let valueType: String
    private enum CodingKeys: String, CodingKey {
      case key
      case valueType = "value_type"
    }
  }
  let count: Int
  let totalChars: Int
  let keys: [KeyItem]

  private enum CodingKeys: String, CodingKey {
    case count
    case totalChars = "total_chars"
    case keys
  }
}

private struct NativePluginLogLevelItem: Decodable, Sendable {
  let instanceID: String
  let configuredLevel: String?
  let effectiveLevel: String?

  private enum CodingKeys: String, CodingKey {
    case instanceID = "instance_id"
    case configuredLevel = "configured_level"
    case effectiveLevel = "effective_level"
  }
}

private struct NativePluginLogLevelOverview: Decodable, Sendable {
  let instances: [NativePluginLogLevelItem]?
}
