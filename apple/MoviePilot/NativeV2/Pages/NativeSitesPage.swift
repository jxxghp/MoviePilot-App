import Charts
import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 站点接口要求管理权限及站点功能，普通管理成员无需系统管理员权限。
let siteManagement = PermissionRequirement(category: .manage, feature: "manage.site")

/// 站点管理页提供搜索、配置编辑、连通检测与历史流量，管理员可进入站点设置。
@MainActor
struct NativeSitesPage: View {
  /// 单站连通检测的界面状态。
  private enum TestState: Equatable {
    case testing
    case passed
    case failed
  }

  let session: NativeSession

  @State private var sites: [NativeSiteItem] = []
  @State private var userdataByDomain: [String: NativeSiteUserData] = [:]
  @State private var userdataByName: [String: NativeSiteUserData] = [:]
  @State private var searchText = ""
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var listVersion = 0
  @State private var attempt = 0
  @State private var testStates: [Int: TestState] = [:]
  @State private var showsPolicy = false
  @State private var showsCreateSheet = false
  @State private var editingSite: NativeSiteItem?
  @State private var inspectingSite: NativeSiteItem?
  @State private var pendingDeleteSite: NativeSiteItem?
  @State private var feedback: (isError: Bool, text: String)?
  @State private var containerWidth: CGFloat = 0
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
              HStack(spacing: 8) {
                Image(
                  systemName: feedback.isError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback.text).font(.caption.weight(.medium))
                Spacer()
              }
            }
          }

          if isLoading && sites.isEmpty {
            NativeCardListSkeletonView(
              count: columnCount * 3,
              style: .siteCard,
              columns: columnCount
            )
            .transition(.opacity)
          } else {
            if loadFailed { failureCard }
            if filteredSites.isEmpty && !loadFailed { emptyCard }
            let gridColumns = Array(
              repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columnCount)
            LazyVGrid(columns: gridColumns, spacing: 12) {
              ForEach(filteredSites) { site in
                siteCard(site)
              }
            }
          }
        }
        .frame(maxWidth: resolvedWidth >= 740 ? 1180 : 840)
        .padding(.horizontal, NativeDeviceLayout.horizontalMargin(for: resolvedWidth))
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .nativeTrackContainerWidth($containerWidth)
      .scrollIndicators(.hidden)
      .refreshable { await load(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-sites-scroll")
    }
    .navigationTitle(sites.isEmpty ? "站点管理" : "站点管理 (\(sites.count))")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .searchable(text: $searchText, prompt: "搜索站点名称或域名")
    .toolbar {
      if session.user.isSuperuser {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            showsPolicy = true
          } label: {
            Image(systemName: "gearshape")
          }
          .tint(.primary).accessibilityLabel("站点设置").accessibilityIdentifier("native-site-policy")
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          showsCreateSheet = true
        } label: {
          Image(systemName: "plus")
        }
        .tint(.primary)
        .accessibilityLabel("新增站点")
        .accessibilityIdentifier("native-sites-add")
      }
    }
    .sheet(isPresented: $showsPolicy) {
      NativeSitePolicySheet(session: session) {
        sites = []
        userdataByDomain = [:]
        userdataByName = [:]
        testStates = [:]
        feedback = (false, "站点已重置，同步任务已启动。")
        NativePageDataCache.shared.remove("sites|all", session: session)
        NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
        attempt += 1
      }
    }
    .sheet(isPresented: $showsCreateSheet) {
      NativeSiteEditorSheet(session: session, existing: nil) { message in
        feedback = (false, message)
        NativePageDataCache.shared.remove("sites|all", session: session)
        NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
        attempt += 1
      }
    }
    .sheet(item: $editingSite) { target in
      NativeSiteEditorSheet(
        session: session,
        existing: target,
        onDelete: {
          editingSite = nil
          pendingDeleteSite = target
        }
      ) { message in
        feedback = (false, message)
        NativePageDataCache.shared.remove("sites|all", session: session)
        NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
        attempt += 1
      }
    }
    .sheet(item: $inspectingSite) { target in
      NativeSiteDataSheet(
        session: session,
        site: target,
        onRefresh: {
          NativePageDataCache.shared.remove("sites|all", session: session)
          attempt += 1
        },
        onEdit: {
          inspectingSite = nil
          editingSite = target
        },
        onDelete: {
          inspectingSite = nil
          pendingDeleteSite = target
        }
      )
    }
    .alert(
      "删除站点",
      isPresented: Binding(
        get: { pendingDeleteSite != nil },
        set: { if !$0 { pendingDeleteSite = nil } }),
      presenting: pendingDeleteSite
    ) { target in
      Button("删除", role: .destructive) {
        Task { await deleteSite(target) }
      }
      Button("取消", role: .cancel) {}
    } message: { target in
      Text("确认删除站点「\(target.name)」吗？删除后将无法恢复。")
    }
    .task(id: attempt) { await load(forceRefresh: attempt > 0) }
  }

  /// 按站点名称、域名或完整地址筛选。
  private var filteredSites: [NativeSiteItem] {
    let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return sites }
    return sites.filter { site in
      site.name.lowercased().contains(trimmed)
        || (site.domain ?? "").lowercased().contains(trimmed)
        || (site.url ?? "").lowercased().contains(trimmed)
    }
  }

  /// 展示站点状态、流量与快捷操作。
  private func siteCard(_ site: NativeSiteItem) -> some View {
    let active = site.isActive ?? true
    let state = testStates[site.id]
    let stats = trafficStats(for: site)
    return CinematicPanel(padding: 13) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .center, spacing: 12) {
          NativeSiteIconView(session: session, siteID: site.id, size: 42, active: active)
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              Text(site.name)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
              NativeAdaptiveBadge(
                active ? "已启用" : "已停用", tint: active ? NativeTheme.success : nil)
            }
            HStack(spacing: 8) {
              if let domain = site.domain, !domain.isEmpty {
                Text(domain)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              if let pri = site.pri {
                Text("优先级 \(pri)")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
            }
            if let state {
              testResultBadge(state)
            }
          }
          Spacer(minLength: 4)
          Button {
            Task { await testSite(site) }
          } label: {
            HStack(spacing: 4) {
              if state == .testing {
                ProgressView().controlSize(.mini).tint(.primary)
              } else {
                Image(systemName: "antenna.radiowaves.left.and.right")
                  .font(.caption2.weight(.semibold))
              }
              Text(state == .testing ? "检测中" : "测试")
                .font(.caption.weight(.semibold))
            }
            .foregroundStyle(NativeTheme.chipText)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background {
              Capsule()
                .fill(NativeTheme.chipFill)
                .overlay { Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.6) }
            }
            .frame(minHeight: 34)
          }
          .buttonStyle(.plain)
          .disabled(state == .testing)
          .accessibilityIdentifier("native-site-test-\(site.id)")

          Menu {
            siteMenuActions(site)
          } label: {
            Image(systemName: "ellipsis")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.secondary)
              .frame(width: 32, height: 32)
              .background(NativeTheme.chipFill, in: Circle())
              .frame(minWidth: 44, minHeight: 44)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(L10n.text("更多操作"))
          .accessibilityIdentifier("native-site-more-\(site.id)")
        }

        if let stats {
          siteTrafficBar(stats)
        }
      }
    }
    .contentShape(RoundedRectangle(cornerRadius: CinematicStyle.radius, style: .continuous))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-site-card-\(site.id)")
    .onTapGesture {
      inspectingSite = site
    }
    .contextMenu {
      siteMenuActions(site)
    }
  }

  /// PT 站点卡片共用的操作菜单项，供显式 `···` 按钮与长按菜单共享。
  @ViewBuilder
  private func siteMenuActions(_ site: NativeSiteItem) -> some View {
    Button {
      editingSite = site
    } label: {
      Label(L10n.text("编辑站点"), systemImage: "pencil")
    }
    Divider()
    Button(role: .destructive) {
      pendingDeleteSite = site
    } label: {
      Label(L10n.text("删除站点"), systemImage: "trash")
    }
  }

  /// 按上传与下载占比绘制站点流量条。
  private func siteTrafficBar(_ stats: NativeSiteUserData) -> some View {
    let up = max(stats.upload, 0)
    let down = max(stats.download, 0)
    let total = max(up + down, 1)
    let upRatio = min(max(up / total, 0.04), 0.96)
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 12) {
        HStack(spacing: 4) {
          Image(systemName: "arrow.up")
            .font(.caption2.weight(.bold))
            .foregroundStyle(NativeTheme.success)
          Text(Self.formatBytes(up))
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.primary.opacity(0.92))
        }
        HStack(spacing: 4) {
          Image(systemName: "arrow.down")
            .font(.caption2.weight(.bold))
            .foregroundStyle(NativeTheme.pink)
          Text(Self.formatBytes(down))
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.primary.opacity(0.84))
        }
        Spacer(minLength: 4)
        if stats.ratio > 0 {
          Text(String(format: "分享率 %.2f", stats.ratio))
            .font(.caption2.monospacedDigit().weight(.medium))
            .foregroundStyle(NativeTheme.brand)
        }
        if stats.seeding > 0 {
          Text("做种 \(stats.seeding)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
      GeometryReader { bar in
        let width = max(bar.size.width, 1)
        HStack(spacing: 2) {
          Capsule()
            .fill(
              LinearGradient(
                colors: [NativeTheme.success, NativeTheme.brand],
                startPoint: .leading, endPoint: .trailing)
            )
            .frame(width: up > 0 ? max(width * upRatio - 1, 6) : 0)
          Capsule()
            .fill(NativeTheme.pink.opacity(0.85))
            .frame(width: down > 0 ? max(width * (1 - upRatio) - 1, 6) : 0)
        }
      }
      .frame(height: 5)
    }
    .padding(.top, 2)
  }

  /// 优先按域名匹配最新流量，旧记录回退到名称。
  private func trafficStats(for site: NativeSiteItem) -> NativeSiteUserData? {
    if let domain = site.domain?.lowercased(), let matched = userdataByDomain[domain] {
      return matched
    }
    return userdataByName[site.name.lowercased()]
  }

  /// 按系统单位格式化字节数。
  fileprivate static func formatBytes(_ bytes: Double) -> String {
    let value = Int64(exactly: min(max(0, bytes), Double(Int64.max - 1)).rounded(.towardZero)) ?? 0
    return ByteCountFormatter.string(fromByteCount: value, countStyle: .binary)
  }

  /// 给出当前站点的连通检测状态。
  @ViewBuilder
  private func testResultBadge(_ state: TestState) -> some View {
    switch state {
    case .testing:
      Text("正在测试站点连通性…").font(.caption2).foregroundStyle(.secondary)
    case .passed:
      Label("连接正常", systemImage: "checkmark.circle.fill")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(NativeTheme.success)
        .accessibilityIdentifier("native-site-test-passed")
    case .failed:
      Label("连接测试失败", systemImage: "exclamationmark.triangle.fill")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(NativeTheme.danger)
    }
  }

  private var emptyCard: some View {
    CinematicPanel {
      VStack(spacing: 10) {
        Image(systemName: "globe")
          .font(.largeTitle)
          .foregroundStyle(.secondary)
        Text(sites.isEmpty ? "暂无站点，点击右上角「+」新增站点" : "未找到匹配的站点").font(.subheadline).foregroundStyle(
          .secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 140)
    }
  }

  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法载入站点清单", systemImage: "exclamationmark.triangle").font(.headline)
        Button("重试") { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-sites-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 在当前会话内读取站点和最新流量，刷新时绕过缓存。
  private func load(forceRefresh: Bool = false) async {
    listVersion += 1
    let version = listVersion
    guard session.user.allows(siteManagement) else {
      sites = []
      isLoading = false
      loadFailed = true
      return
    }
    let cacheKey = "sites|all"
    if !forceRefresh,
      let cached:
        (
          sites: [NativeSiteItem],
          byDomain: [String: NativeSiteUserData],
          byName: [String: NativeSiteUserData]
        ) = NativePageDataCache.shared.get(cacheKey, session: session)
    {
      sites = cached.sites
      userdataByDomain = cached.byDomain
      userdataByName = cached.byName
      isLoading = false
      loadFailed = false
      return
    }
    if sites.isEmpty { isLoading = true }
    loadFailed = false
    defer { if version == listVersion { isLoading = false } }
    do {
      let endpoint = try APIEndpoint(path: ["site"], trailingSlash: true)
      async let sitesTask = session.request(
        endpoint, as: [NativeSiteItem].self, requiring: siteManagement
      ).value
      async let trafficTask = loadLatestTraffic()
      let (loaded, traffic) = try await (sitesTask, trafficTask)
      try Task.checkCancellation()
      guard version == listVersion else { return }
      var ids = Set<Int>()
      guard loaded.allSatisfy({ $0.id > 0 && ids.insert($0.id).inserted }) else {
        throw APIError.invalidResponse
      }
      sites = loaded
      var byDomain: [String: NativeSiteUserData] = [:]
      var byName: [String: NativeSiteUserData] = [:]
      for row in traffic {
        if let d = row.domain?.lowercased(), !d.isEmpty { byDomain[d] = row }
        if let n = row.name?.lowercased(), !n.isEmpty { byName[n] = row }
      }
      userdataByDomain = byDomain
      userdataByName = byName
      NativePageDataCache.shared.set(
        (sites: loaded, byDomain: byDomain, byName: byName),
        for: cacheKey, session: session)
    } catch is CancellationError {
      return
    } catch {
      if version == listVersion { loadFailed = true }
    }
  }

  /// 独立读取站点流量，统计不可用时仍允许查看站点。
  private func loadLatestTraffic() async -> [NativeSiteUserData] {
    do {
      let endpoint = try APIEndpoint(path: ["site", "userdata", "latest"])
      return try await session.request(
        endpoint, as: [NativeSiteUserData].self, requiring: siteManagement
      ).value
    } catch {
      return []
    }
  }

  /// 请求服务端检查选中站点的连通性。
  private func testSite(_ site: NativeSiteItem) async {
    testStates[site.id] = .testing
    do {
      let endpoint = try APIEndpoint(path: ["site", "test", String(site.id)], timeout: 30)
      try await session.perform(endpoint, requiring: siteManagement)
      try Task.checkCancellation()
      testStates[site.id] = .passed
    } catch is CancellationError {
      testStates.removeValue(forKey: site.id)
    } catch {
      testStates[site.id] = .failed
    }
  }

  /// 收到删除成功回执后移除站点并清理摘要缓存。
  private func deleteSite(_ site: NativeSiteItem) async {
    do {
      let ep = try APIEndpoint(path: ["site", String(site.id)], method: .delete)
      try await session.perform(ep, requiring: siteManagement)
      listVersion += 1
      isLoading = false
      sites.removeAll { $0.id == site.id }
      NativePageDataCache.shared.remove("sites|all", session: session)
      NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
      feedback = (false, "已删除站点「\(site.name)」。")
    } catch {
      feedback = (true, "删除站点失败，请稍后重试。")
    }
  }
}

// MARK: - 站点数据详情弹窗（`GET/POST /api/v1/site/userdata/{id}`）

/// 站点流量历史、用户资料与管理操作。
@MainActor
private struct NativeSiteDataSheet: View {
  let session: NativeSession
  let site: NativeSiteItem
  let onRefresh: () -> Void
  let onEdit: () -> Void
  let onDelete: () -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var history: [NativeSiteUserData] = []
  @State private var isLoading = true
  @State private var isRefreshing = false
  @State private var message: String?
  @State private var selectedHistoryIndex: Int?
  @State private var selectedSeedingIndex: Int?

  private static let seedingPointLimit = 200

  /// 最新一天站点统计数据（按统计日期升序排列后取末位，与 Web 保持一致）。
  private var latestData: NativeSiteUserData? { history.last }

  /// 最近两次统计的增量差值。
  private var previousData: NativeSiteUserData? {
    history.count >= 2 ? history[history.count - 2] : nil
  }

  /// 流量历史折线面积图采样序列（单位：GB，按时间从旧到新）。
  private var trafficPoints: [NativeSiteTrafficPoint] {
    history.enumerated().map { idx, row in
      NativeSiteTrafficPoint(
        index: idx,
        rawDay: row.updatedDay ?? "记录 #\(idx + 1)",
        shortDay: Self.formatShortDate(row.updatedDay ?? "记录 #\(idx + 1)"),
        uploadGB: row.upload / 1_073_741_824.0,
        downloadGB: row.download / 1_073_741_824.0,
        uploadBytes: row.upload,
        downloadBytes: row.download
      )
    }
  }

  /// 最新一天的做种分布散点（最多等距采样 200 个点并保留首尾，与 Web 保持一致）。
  private var seedingPoints: [NativeSiteSeedingPoint] {
    guard let source = latestData?.seedingInfo, !source.isEmpty else { return [] }
    let limit = Self.seedingPointLimit
    let sampled: [(Int, Double)]
    if source.count <= limit {
      sampled = source
    } else {
      sampled = (0..<limit).map { idx in
        let pos = Int(
          (Double(idx) * Double(source.count - 1) / Double(max(limit - 1, 1))).rounded())
        return source[min(max(pos, 0), source.count - 1)]
      }
    }
    return sampled.enumerated().map { idx, pair in
      NativeSiteSeedingPoint(
        index: idx,
        count: pair.0,
        volumeGB: pair.1 / 1_073_741_824.0,
        sizeBytes: pair.1
      )
    }
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            // 站点头部
            CinematicPanel(padding: 15) {
              HStack(spacing: 12) {
                NativeSiteIconView(
                  session: session, siteID: site.id, size: 46, active: site.isActive ?? true)
                VStack(alignment: .leading, spacing: 3) {
                  Text(site.name).font(.headline)
                  Text(site.url ?? site.domain ?? "").font(.caption.monospaced())
                    .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button {
                  Task { await refreshLiveData() }
                } label: {
                  HStack(spacing: 4) {
                    if isRefreshing {
                      ProgressView().controlSize(.mini).tint(.white)
                    } else {
                      Image(systemName: "arrow.clockwise").font(.caption2.weight(.semibold))
                    }
                    Text("刷新数据").font(.caption.weight(.semibold))
                  }
                  .foregroundStyle(.white)
                  .padding(.horizontal, 12).padding(.vertical, 7)
                  .background(appearance.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isRefreshing || isLoading).accessibilityIdentifier("native-site-refresh")
              }
            }

            if let message {
              CinematicPanel(padding: 11) {
                Text(message).font(.caption).foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            if isLoading {
              siteDataSkeleton
                .transition(.opacity)
            } else if let latest = latestData {
              LazyVGrid(
                columns: [
                  GridItem(.flexible(), spacing: 10, alignment: .top),
                  GridItem(.flexible(), spacing: 10, alignment: .top),
                ],
                spacing: 10
              ) {
                metricTile(
                  "上传量",
                  value: NativeSitesPage.formatBytes(latest.upload),
                  delta: previousData.map { Self.formatSignedBytes(latest.upload - $0.upload) },
                  deltaPositive: previousData.map { latest.upload >= $0.upload },
                  tint: NativeTheme.success)
                metricTile(
                  "下载量",
                  value: NativeSitesPage.formatBytes(latest.download),
                  delta: previousData.map { Self.formatSignedBytes(latest.download - $0.download) },
                  deltaPositive: previousData.map { latest.download >= $0.download },
                  tint: NativeTheme.warning)
                metricTile(
                  "分享率",
                  value: latest.download == 0 && latest.ratio == 0
                    ? "∞" : String(format: "%.2f", latest.ratio),
                  delta: previousData.map { Self.formatSignedDouble(latest.ratio - $0.ratio) },
                  deltaPositive: previousData.map { latest.ratio >= $0.ratio },
                  tint: NativeTheme.info)
                metricTile(
                  "做种数 / 体积",
                  value: "\(latest.seeding) · \(NativeSitesPage.formatBytes(latest.seedingSize))",
                  delta: previousData.map {
                    Self.formatSignedInt(latest.seeding - $0.seeding)
                  },
                  deltaPositive: previousData.map { latest.seeding >= $0.seeding },
                  tint: NativeTheme.brand)
                metricTile(
                  "魔力 / 积分",
                  value: latest.bonus.formatted(.number.precision(.fractionLength(1))),
                  delta: previousData.map { Self.formatSignedDouble(latest.bonus - $0.bonus) },
                  deltaPositive: previousData.map { latest.bonus >= $0.bonus },
                  tint: NativeTheme.warning)
                metricTile(
                  "用户等级", value: latest.userLevel?.isEmpty == false ? latest.userLevel! : "-",
                  tint: NativeTheme.cyan)
              }

              // 流量历史面积折线图（对标 Web 上传量/下载量 GB 双曲线趋势图）
              if !trafficPoints.isEmpty {
                trafficHistoryChartCard
              }

              // 做种分布散点图（对标 Web 做种数 × 做种体积 GB 散点图）
              if !seedingPoints.isEmpty {
                seedingDistributionChartCard(totalCount: latest.seedingInfo.count)
              }

              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  if let username = latest.username, !username.isEmpty {
                    kvRow("站点账号", value: username)
                    CinematicFormDivider()
                  }
                  if let joinAt = latest.joinAt, !joinAt.isEmpty {
                    kvRow("加入时间", value: joinAt)
                    CinematicFormDivider()
                  }
                  if let updated = latest.updatedDay, !updated.isEmpty {
                    kvRow("统计日期", value: updated)
                    CinematicFormDivider()
                  }
                  kvRow("未读消息", value: "\(latest.messageUnread)")
                }
              }
            } else {
              CinematicPanel(padding: 16) {
                Text("暂无该站点的流量统计记录，可点击上方「刷新数据」实时抓取。")
                  .font(.subheadline).foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, minHeight: 80)
              }
            }

            // 快捷操作
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                Button(action: onEdit) {
                  HStack {
                    Image(systemName: "pencil").foregroundStyle(.primary)
                    Text("编辑站点配置").font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                  }
                  .padding(.horizontal, 15).padding(.vertical, 12)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                CinematicFormDivider()
                Button(role: .destructive, action: onDelete) {
                  HStack {
                    Image(systemName: "trash").foregroundStyle(NativeTheme.danger)
                    Text("删除此站点").font(.subheadline.weight(.medium)).foregroundStyle(
                      NativeTheme.danger)
                    Spacer()
                  }
                  .padding(.horizontal, 15).padding(.vertical, 12)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
            }
          }
          .frame(maxWidth: 680)
          .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 14)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("native-site-data-scroll")
      }
      .navigationTitle("站点数据")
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
          .accessibilityIdentifier("native-site-data-close")
        }
      }
      .task { await loadUserData() }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  /// 站点流量详情加载期间的 1:1 占位骨架：2×3 指标网格 + 趋势折线图卡 + 4 行键值对面板。
  private var siteDataSkeleton: some View {
    VStack(alignment: .leading, spacing: 16) {
      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: 10, alignment: .top),
          GridItem(.flexible(), spacing: 10, alignment: .top),
        ],
        spacing: 10
      ) {
        ForEach(0..<6, id: \.self) { _ in
          CinematicPanel(padding: 13, cornerRadius: 18, style: .subtle) {
            VStack(alignment: .leading, spacing: 7) {
              NativeSkeletonBlock(width: 56, height: 11, cornerRadius: 4)
              NativeSkeletonBlock(width: 88, height: 20, cornerRadius: 6)
              NativeSkeletonBlock(width: 44, height: 10, cornerRadius: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }

      CinematicPanel(padding: 15) {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            NativeSkeletonBlock(width: 108, height: 15, cornerRadius: 5)
            Spacer()
            NativeSkeletonBlock(width: 72, height: 11, cornerRadius: 4)
          }
          NativeSkeletonBlock(height: 164, cornerRadius: 12)
        }
      }

      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          ForEach(0..<4, id: \.self) { idx in
            if idx > 0 { CinematicFormDivider() }
            HStack {
              NativeSkeletonBlock(width: 64, height: 14, cornerRadius: 5)
              Spacer()
              NativeSkeletonBlock(width: 96, height: 14, cornerRadius: 5)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
          }
        }
      }
    }
    .nativeSkeletonShimmer()
  }

  /// 历史流量双曲线面积图（上传量绿色 + 下载量琥珀色，支持手指滑动查看每日明细）。
  private var trafficHistoryChartCard: some View {
    let points = trafficPoints
    let activePoint: NativeSiteTrafficPoint? =
      (points.count == 1 ? 0 : selectedHistoryIndex).flatMap { idx in
        points.indices.contains(idx) ? points[idx] : nil
      }
    let xTicks: [Int] = {
      guard points.count > 1 else { return points.isEmpty ? [] : [0] }
      let lastIdx = points.count - 1
      let step = max(1, Int((Double(lastIdx) / 4.0).rounded()))
      var values = Array(stride(from: 0, to: lastIdx, by: step))
      // 若倒数第二个刻度距末位过近，移除以避免与右对齐末位日期标签重叠。
      if let prev = values.last, lastIdx - prev <= max(1, step / 2) {
        values.removeLast()
      }
      values.append(lastIdx)
      return values
    }()
    return CinematicPanel(padding: 15) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .center, spacing: 8) {
          Image(systemName: "chart.xyaxis.line")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
          Text("历史流量趋势")
            .font(.subheadline.weight(.semibold))
          Spacer()
          Text("最近 \(points.count) 天 · GB")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }

        if let active = activePoint {
          HStack(spacing: 12) {
            Text(active.rawDay)
              .font(.caption2.monospacedDigit().weight(.semibold))
              .foregroundStyle(.primary)
            Spacer()
            Text("↑ \(NativeSitesPage.formatBytes(active.uploadBytes))")
              .font(.caption2.monospacedDigit().weight(.semibold))
              .foregroundStyle(NativeTheme.success)
            Text("↓ \(NativeSitesPage.formatBytes(active.downloadBytes))")
              .font(.caption2.monospacedDigit().weight(.semibold))
              .foregroundStyle(NativeTheme.warning)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(
            NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        Chart {
          ForEach(points) { pt in
            AreaMark(
              x: .value("日期", pt.index),
              y: .value("上传量", pt.uploadGB),
              series: .value("类型", "上传量"),
              stacking: .unstacked
            )
            .interpolationMethod(.catmullRom)
            .foregroundStyle(
              LinearGradient(
                colors: [NativeTheme.success.opacity(0.32), NativeTheme.success.opacity(0.02)],
                startPoint: .top,
                endPoint: .bottom
              )
            )
            LineMark(
              x: .value("日期", pt.index),
              y: .value("上传量", pt.uploadGB),
              series: .value("类型", "上传量")
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .foregroundStyle(NativeTheme.success)

            AreaMark(
              x: .value("日期", pt.index),
              y: .value("下载量", pt.downloadGB),
              series: .value("类型", "下载量"),
              stacking: .unstacked
            )
            .interpolationMethod(.catmullRom)
            .foregroundStyle(
              LinearGradient(
                colors: [NativeTheme.warning.opacity(0.30), NativeTheme.warning.opacity(0.02)],
                startPoint: .top,
                endPoint: .bottom
              )
            )
            LineMark(
              x: .value("日期", pt.index),
              y: .value("下载量", pt.downloadGB),
              series: .value("类型", "下载量")
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .foregroundStyle(NativeTheme.warning)
          }

          if let active = activePoint {
            if points.count > 1 {
              RuleMark(x: .value("选中", active.index))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(.primary.opacity(0.35))
            }
            PointMark(
              x: .value("日期", active.index),
              y: .value("上传量", active.uploadGB)
            )
            .symbolSize(46)
            .foregroundStyle(NativeTheme.success)
            PointMark(
              x: .value("日期", active.index),
              y: .value("下载量", active.downloadGB)
            )
            .symbolSize(46)
            .foregroundStyle(NativeTheme.warning)
          }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: (points.count == 1 ? -1 : 0)...max(points.count - 1, 1))
        .chartXAxis {
          AxisMarks(values: xTicks) { value in
            if let idx = value.as(Int.self), points.indices.contains(idx) {
              let anchor: UnitPoint =
                points.count == 1
                ? .top : (idx == points.count - 1 ? .topTrailing : (idx == 0 ? .topLeading : .top))
              AxisValueLabel(anchor: anchor) {
                Text(points[idx].shortDay)
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .fixedSize()
              }
            }
          }
        }
        .chartYAxis {
          AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [4, 4]))
              .foregroundStyle(NativeTheme.divider)
            AxisValueLabel {
              if let gb = value.as(Double.self) {
                Text(Self.formatCompactGB(gb))
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
        .chartOverlay { proxy in
          GeometryReader { geo in
            Rectangle()
              .fill(.clear)
              .contentShape(Rectangle())
              .gesture(
                DragGesture(minimumDistance: 12)
                  .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else {
                      return
                    }
                    let origin = geo[proxy.plotAreaFrame].origin
                    let xPos = value.location.x - origin.x
                    if let rawIndex: Double = proxy.value(atX: xPos) {
                      let clamped = min(max(Int(rawIndex.rounded()), 0), points.count - 1)
                      selectedHistoryIndex = clamped
                    }
                  }
                  .onEnded { _ in
                    selectedHistoryIndex = nil
                  }
              )
          }
        }
        .frame(height: 196)

        HStack(spacing: 16) {
          HStack(spacing: 6) {
            Circle().fill(NativeTheme.success).frame(width: 8, height: 8)
            Text("上传量").font(.caption2).foregroundStyle(.secondary)
          }
          HStack(spacing: 6) {
            Circle().fill(NativeTheme.warning).frame(width: 8, height: 8)
            Text("下载量").font(.caption2).foregroundStyle(.secondary)
          }
          Spacer()
          if points.count > 1 {
            Text("按住图表滑动查看每日数值")
              .font(.caption2)
              .foregroundStyle(.secondary.opacity(0.75))
          }
        }
      }
    }
  }

  /// 做种分布散点图（横轴做种数、纵轴做种体积 GB，与 Web `seeding_info` 图表对齐）。
  private func seedingDistributionChartCard(totalCount: Int) -> some View {
    let points = seedingPoints
    let activePoint: NativeSiteSeedingPoint? =
      selectedSeedingIndex.flatMap { idx in
        points.indices.contains(idx) ? points[idx] : nil
      }
    return CinematicPanel(padding: 15) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .center, spacing: 8) {
          Image(systemName: "chart.dots.scatter")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
          Text("做种分布")
            .font(.subheadline.weight(.semibold))
          Spacer()
          Text("GB")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }

        if let active = activePoint {
          HStack(spacing: 10) {
            Text("做种数 \(active.count)")
              .font(.caption2.monospacedDigit().weight(.semibold))
            Spacer()
            Text("体积 \(NativeSitesPage.formatBytes(active.sizeBytes))")
              .font(.caption2.monospacedDigit().weight(.semibold))
              .foregroundStyle(appearance.accentColor)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(
            NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        Chart(points) { pt in
          PointMark(
            x: .value("做种数", pt.count),
            y: .value("体积", pt.volumeGB)
          )
          .symbolSize(activePoint?.id == pt.id ? 64 : 34)
          .foregroundStyle(
            activePoint?.id == pt.id
              ? appearance.accentColor
              : appearance.accentColor.opacity(0.72)
          )
        }
        .chartXAxis {
          AxisMarks(values: .automatic(desiredCount: 5)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [4, 4]))
              .foregroundStyle(NativeTheme.divider)
            AxisValueLabel {
              if let count = value.as(Int.self) {
                Text("\(count)")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
        .chartYAxis {
          AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [4, 4]))
              .foregroundStyle(NativeTheme.divider)
            AxisValueLabel {
              if let gb = value.as(Double.self) {
                Text(Self.formatCompactGB(gb))
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
        .chartOverlay { proxy in
          GeometryReader { geo in
            Rectangle()
              .fill(.clear)
              .contentShape(Rectangle())
              .gesture(
                DragGesture(minimumDistance: 12)
                  .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else {
                      return
                    }
                    let origin = geo[proxy.plotAreaFrame].origin
                    let xPos = value.location.x - origin.x
                    if let targetX: Double = proxy.value(atX: xPos) {
                      selectedSeedingIndex =
                        points.enumerated().min {
                          abs(Double($0.element.count) - targetX)
                            < abs(Double($1.element.count) - targetX)
                        }?.offset
                    }
                  }
                  .onEnded { _ in
                    selectedSeedingIndex = nil
                  }
              )
          }
        }
        .frame(height: 176)

        HStack(spacing: 12) {
          HStack(spacing: 6) {
            Circle().fill(appearance.accentColor).frame(width: 8, height: 8)
            Text("做种体积（横轴：做种数）").font(.caption2).foregroundStyle(.secondary)
          }
          Spacer()
          if totalCount > Self.seedingPointLimit {
            Text("采样 \(Self.seedingPointLimit) / \(totalCount) 点")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(.secondary)
          }
        }
      }
    }
  }

  /// 显示统计值和相对上次采样的增量。
  private func metricTile(
    _ title: String,
    value: String,
    delta: String? = nil,
    deltaPositive: Bool? = nil,
    tint: Color
  ) -> some View {
    CinematicPanel(padding: 13, cornerRadius: 18, style: .subtle) {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 4) {
          Text(title).font(.caption2).foregroundStyle(.secondary)
          Spacer(minLength: 2)
          if let delta, !delta.isEmpty, delta != "0" {
            Text(delta)
              .font(.caption2.monospacedDigit().weight(.medium))
              .foregroundStyle(
                deltaPositive == false ? NativeTheme.danger : NativeTheme.success
              )
              .lineLimit(1)
              .minimumScaleFactor(0.7)
          }
        }
        Text(value)
          .font(.subheadline.monospacedDigit().weight(.bold))
          .foregroundStyle(tint)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 生成图表横轴的短日期。
  private static func formatShortDate(_ raw: String) -> String {
    let clean = raw.split(separator: " ").first.map(String.init) ?? raw
    let parts = clean.split(separator: "-")
    if parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) {
      return "\(m)/\(d)"
    }
    return clean
  }

  /// 缩写图表中的流量数值。
  private static func formatCompactGB(_ gb: Double) -> String {
    guard gb.isFinite else { return "—" }
    if gb >= 10_000 { return String(format: "%.1fT", gb / 1024.0) }
    if gb == 0 { return "0" }
    return String(format: abs(gb) < 10 ? "%.3g" : "%.0f", gb)
  }

  /// 按方向标记字节变化。
  private static func formatSignedBytes(_ diff: Double) -> String {
    if abs(diff) < 1 { return "0" }
    let sign = diff > 0 ? "+" : "-"
    return "\(sign)\(NativeSitesPage.formatBytes(abs(diff)))"
  }

  /// 保留小数并标明变化方向。
  private static func formatSignedDouble(_ diff: Double) -> String {
    if abs(diff) < 0.01 { return "0" }
    return diff.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))
  }

  /// 标记计数变化的正负方向。
  private static func formatSignedInt(_ diff: Int) -> String {
    if diff == 0 { return "0" }
    return diff > 0 ? "+\(diff)" : "\(diff)"
  }

  /// 对齐统计表中的标签与数值。
  private func kvRow(_ k: String, value: String) -> some View {
    HStack {
      Text(k).font(.subheadline).foregroundStyle(.secondary)
      Spacer()
      Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(.primary)
    }
    .padding(.horizontal, 15).padding(.vertical, 11)
  }

  /// 查询当前站点近九十次流量采样。
  private func loadUserData(refreshed: Bool = false) async {
    isLoading = true
    defer { isLoading = false }
    do {
      let ep = try APIEndpoint(
        path: ["site", "userdata", String(site.id)],
        query: [
          URLQueryItem(name: "page", value: "1"),
          URLQueryItem(name: "count", value: "90"),
          URLQueryItem(name: "latest_seeding_only", value: "true"),
        ],
        responseContract: .payload)
      let reply = try await session.request(
        ep, as: NativeSiteUserDataEnvelope.self, requiring: siteManagement
      ).value
      guard let rows = reply.data,
        reply.success == true || (!refreshed && rows.isEmpty && reply.success == false)
      else {
        throw APIError.invalidResponse
      }
      let sorted = rows.sorted {
        ($0.updatedDay ?? "", $0.updatedTime ?? "") < ($1.updatedDay ?? "", $1.updatedTime ?? "")
      }
      history = Array(sorted.suffix(90))
      selectedHistoryIndex = nil
      selectedSeedingIndex = nil
      if refreshed { message = "已刷新最新站点流量与做种统计。" }
    } catch {
      if !Task.isCancelled { message = "读取站点历史失败，请重试。" }
    }
  }

  /// 在线刷新后重读当前站点的数据。
  private func refreshLiveData() async {
    guard !isRefreshing, !isLoading else { return }
    isRefreshing = true
    message = nil
    defer { isRefreshing = false }
    do {
      let ep = try APIEndpoint(
        path: ["site", "userdata", String(site.id)], method: .post, timeout: 45)
      try await session.perform(ep, requiring: siteManagement)
      onRefresh()
      await loadUserData(refreshed: true)
    } catch {
      message = "实时刷新失败，请检查站点 Cookie 或代理状态。"
    }
  }
}

// MARK: - 站点新增 / 编辑弹窗（iOS 原生分组列表风格）

/// 新建和编辑共用分组、校验与保存流程，详情读取失败时仅显示重试入口。
@MainActor
private struct NativeSiteEditorSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession
  let existing: NativeSiteItem?
  var onDelete: (() -> Void)? = nil
  let onSaved: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var editor: SiteEditor?
  @State private var draft = SiteDraft()
  @State private var downloaderOptions: [String] = []
  @State private var optionsFailed = false
  @State private var attempt = 0
  @State private var loadFailed = false
  @State private var isSubmitting = false
  @State private var errorMsg: String?
  private var isCreate: Bool { existing == nil }
  private var invalid: String? { draft.validationError(creating: isCreate) }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        if editor != nil {
          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
              basicFields
              credentialFields
              requestFields
              limitFields
              if let invalid, !draft.url.isEmpty {
                Text(invalid).foregroundStyle(NativeTheme.danger).font(.caption)
              }
              if let onDelete {
                CinematicPanel(padding: 0) {
                  Button(role: .destructive, action: onDelete) {
                    Text("删除此站点").font(.subheadline.weight(.semibold)).foregroundStyle(
                      NativeTheme.danger
                    )
                    .frame(maxWidth: .infinity, minHeight: 46)
                  }.buttonStyle(.plain)
                }
              }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
          }
          .scrollDismissesKeyboard(.immediately)
          .disabled(isSubmitting)
          .accessibilityIdentifier("native-site-editor")
        } else if loadFailed {
          VStack(spacing: 12) {
            Label("无法读取完整站点配置", systemImage: "exclamationmark.triangle")
            Button("重试") { attempt += 1 }.accessibilityIdentifier("native-site-retry")
          }
        } else {
          ProgressView()
        }
      }
      .navigationTitle(isCreate ? "新增站点" : "编辑站点")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }.disabled(isSubmitting).tint(.primary)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("保存") { Task { await submit() } }
            .accessibilityIdentifier("native-site-save")
            .fontWeight(.semibold).tint(.primary)
            .disabled(isSubmitting || editor == nil || invalid != nil)
        }
      }
      .interactiveDismissDisabled(isSubmitting)
      .alert(
        "保存失败", isPresented: Binding(get: { errorMsg != nil }, set: { if !$0 { errorMsg = nil } })
      ) {
        Button("好", role: .cancel) {}
      } message: {
        Text(errorMsg ?? "")
      }
      .task(id: attempt) { await loadEditor() }
      .task { await loadDownloaderOptions() }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  /// 站点各组共用设置页标题、面板和行距。
  private func section<Content: View>(_ title: String, @ViewBuilder fields: () -> Content)
    -> some View
  {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(
        .horizontal, 8)
      CinematicPanel(padding: 0) { VStack(spacing: 0) { fields() } }
    }
  }

  private var basicFields: some View {
    section("基本信息") {
      if !isCreate {
        rowField("站点名称", text: $draft.name, key: "name", placeholder: "必填")
        CinematicFormDivider()
      }
      rowField("站点地址", text: $draft.url, key: "url", placeholder: "https://example.com")
      CinematicFormDivider()
      rowField("搜索优先级", text: $draft.priority, key: "priority", number: true)
      CinematicFormDivider()
      toggle("启用站点", $draft.active, key: "active")
    }
  }

  private var credentialFields: some View {
    section("认证凭据与 RSS") {
      rowField("RSS 地址", text: $draft.rss, key: "rss", secure: true)
      CinematicFormDivider()
      rowField("Cookie", text: $draft.cookie, key: "cookie", secure: true)
      CinematicFormDivider()
      rowField("User-Agent", text: $draft.ua, key: "ua")
      CinematicFormDivider()
      rowField("API Key", text: $draft.apiKey, key: "apikey", secure: true)
      CinematicFormDivider()
      rowField("Token", text: $draft.token, key: "token", secure: true)
    }
  }

  private var requestFields: some View {
    section("请求与下载选项") {
      toggle("使用代理访问", $draft.proxy, key: "proxy")
      CinematicFormDivider()
      if !policyStore.policy.isLite {
        toggle("浏览器仿真渲染", $draft.render, key: "render")
      }
      CinematicFormDivider()
      rowField("请求超时（秒）", text: $draft.timeout, key: "timeout", number: true)
      CinematicFormDivider()
      Menu {
        Button("默认下载器") { draft.downloader = "" }
        ForEach(clients, id: \.self) { name in
          Button {
            draft.downloader = name
          } label: {
            if draft.downloader == name {
              Label(name, systemImage: "checkmark")
            } else {
              Text(name)
            }
          }
        }
      } label: {
        HStack(spacing: 10) {
          Text("指定下载器").font(.body).foregroundStyle(.primary)
          Spacer(minLength: 8)
          Text(draft.downloader.isEmpty ? "默认" : draft.downloader).font(.subheadline)
            .foregroundStyle(.secondary)
          Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }.padding(.horizontal, 16).padding(.vertical, 13).frame(minHeight: 52).contentShape(
          Rectangle())
      }.buttonStyle(.plain).accessibilityIdentifier("native-site-downloader")
      if optionsFailed { Text("下载器列表暂不可用").font(.caption).foregroundStyle(.secondary) }
      CinematicFormDivider()
      rowField("过滤规则", text: $draft.filter, key: "filter", placeholder: "可选正则")
    }
  }

  /// 不可用的原引用允许切回，只有选择默认才清空。
  private var clients: [String] {
    guard let original = editor?.initial.downloader, !original.isEmpty,
      !downloaderOptions.contains(original)
    else { return downloaderOptions }
    return downloaderOptions + [original]
  }

  private var limitFields: some View {
    section("访问限制") {
      toggle("启用限流", $draft.limited, key: "limited")
      if draft.limited {
        CinematicFormDivider()
        rowField("单位周期（秒）", text: $draft.interval, key: "interval", number: true)
        CinematicFormDivider()
        rowField("周期内访问次数", text: $draft.count, key: "count", number: true)
        CinematicFormDivider()
        rowField("访问间隔（秒）", text: $draft.seconds, key: "seconds", number: true)
      }
    }
  }

  /// 统一各开关的触摸高度与强调色。
  private func toggle(_ title: String, _ value: Binding<Bool>, key: String) -> some View {
    Toggle(title, isOn: value).font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
      .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 52)
      .accessibilityIdentifier("native-site-" + key)
  }

  /// 敏感项目使用安全输入框，清除操作独立于未修改的原值。
  private func rowField(
    _ label: String, text: Binding<String>, key: String, placeholder: String = "可选",
    secure: Bool = false, number: Bool = false
  ) -> some View {
    HStack(spacing: 12) {
      Text(label).font(.body).foregroundStyle(.primary).layoutPriority(1)
      Spacer(minLength: 8)
      Group {
        if secure {
          SecureField(placeholder, text: text)
        } else {
          TextField(placeholder, text: text).keyboardType(number ? .numberPad : .default)
        }
      }
      .textFieldStyle(.plain).font(.subheadline).foregroundStyle(.primary)
      .multilineTextAlignment(.trailing).textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .accessibilityLabel(label).accessibilityIdentifier("native-site-" + key)
      if !text.wrappedValue.isEmpty {
        Button {
          text.wrappedValue = ""
        } label: {
          Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(
            Color.secondary.opacity(0.8))
        }.buttonStyle(.plain).accessibilityLabel("清空" + label).accessibilityIdentifier(
          "native-site-clear-" + key)
      }
    }.padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 52)
  }

  /// 读取原始响应以保留嵌套扩展中的大整数。
  private func readDetail(_ id: Int) async throws -> SiteEditor {
    let ep = try APIEndpoint(path: ["site", String(id)], responseContract: .payload)
    let response = try await session.requestPayload(ep, requiring: siteManagement).value
    return try SiteEditor(response: response, expectedID: id)
  }

  /// 详情读取失败时禁止创建一份可保存的空白草稿。
  private func loadEditor() async {
    loadFailed = false
    do {
      let snapshot: SiteEditor
      if let existing {
        snapshot = try await readDetail(existing.id)
      } else {
        snapshot = SiteEditor()
      }
      try session.checkActive(requiring: siteManagement)
      draft = snapshot.initial
      editor = snapshot
    } catch { if !Task.isCancelled { loadFailed = true } }
  }

  /// 从可用下载器列表读取名称，站点管理员无需访问完整系统配置。
  private func loadDownloaderOptions() async {
    /// 下载器选择只消费公开的实例名。
    struct Client: Decodable, Sendable { let name: String }
    do {
      let ep = try APIEndpoint(path: ["download", "clients"])
      let rows = try await session.request(ep, as: [Client].self, requiring: siteManagement).value
      var seen = Set<String>()
      downloaderOptions = rows.map(\.name).filter { !$0.isEmpty && seen.insert($0).inserted }
    } catch { optionsFailed = true }
  }

  /// 提交前重新读取当前站点，遇到冲突保留草稿并阻止覆盖。
  private func submit() async {
    guard !isSubmitting, let editor, invalid == nil else { return }
    isSubmitting = true
    defer { isSubmitting = false }
    do {
      var latest: SiteEditor?
      if let existing { latest = try await readDetail(existing.id) }
      let body = try editor.payload(draft, latest: latest, isLite: policyStore.policy.isLite)
      let ep = try APIEndpoint(
        path: ["site"], method: isCreate ? .post : .put, body: body, trailingSlash: true)
      try await session.perform(ep, requiring: siteManagement)
      onSaved(isCreate ? "已新增站点。" : "已更新站点「\(draft.name)」。")
      dismiss()
    } catch SiteEditor.Failure.conflict {
      errorMsg = "站点配置已变化，请重新打开。"
    } catch { errorMsg = "站点保存失败，请检查配置后重试。" }
  }
}

/// 管理员站点设置只持有本次弹窗所需的字段。同步和重置使用已保存的配置。
@MainActor
private struct NativeSitePolicySheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession
  let onReset: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var policy: SitePolicy?
  @State private var draft: [String: String] = [:]
  @State private var notice = ""
  @State private var busy = false
  @State private var confirm = false
  @State private var attempt = 0
  private var changed: Bool { policy?.initial != draft }
  private var valid: Bool { SitePolicy.validPages(draft["SEARCH_RESOURCE_PAGES"] ?? "") }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        VStack(spacing: 0) {
          if !notice.isEmpty || (policy != nil && !valid) {
            Text(policy != nil && !valid ? "搜索资源页数应为正整数" : notice)
              .font(.subheadline).multilineTextAlignment(.center).padding(12).frame(
                maxWidth: .infinity
              ).background(.thickMaterial)
          }
          if policy != nil {
            ScrollView {
              VStack(alignment: .leading, spacing: 16) {
                group(cloud: false)
                group(cloud: true)
                CinematicPanel(padding: 0) {
                  VStack(spacing: 0) {
                    Button("立即同步 CookieCloud") { Task { await maintain(reset: false) } }
                      .frame(maxWidth: .infinity, minHeight: 48).accessibilityIdentifier(
                        "site-policy-sync")
                    CinematicFormDivider()
                    Button("重置站点", role: .destructive) { confirm = true }
                      .frame(maxWidth: .infinity, minHeight: 48).accessibilityIdentifier(
                        "site-policy-reset")
                  }.disabled(changed)
                }
              }.frame(maxWidth: 680).padding(.horizontal, CinematicStyle.margin).padding(
                .vertical, 14
              )
              .frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.immediately).disabled(busy).accessibilityIdentifier(
              "site-policy-scroll")
          } else if !notice.isEmpty {
            Button("重试") { attempt += 1 }.accessibilityIdentifier("site-policy-retry")
          } else {
            ProgressView()
          }
        }

      }
      .navigationTitle("站点设置").navigationBarTitleDisplayMode(.inline).nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }.disabled(busy).tint(.primary).accessibilityIdentifier(
            "site-policy-cancel")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("保存") { Task { await save() } }.disabled(
            busy || policy == nil || !valid || !changed
          )
          .tint(.primary).fontWeight(.semibold).accessibilityIdentifier("site-policy-save")
        }
      }
      .interactiveDismissDisabled(busy)
      .alert("重置所有站点？", isPresented: $confirm) {
        Button("取消", role: .cancel) {}
        Button("确认重置", role: .destructive) { Task { await maintain(reset: true) } }
      } message: {
        Text("将清空站点数据及影视、音乐的订阅和搜索站点范围，随后重新同步 CookieCloud。此操作无法撤销。")
      }
      .task(id: attempt) {
        notice = ""
        do {
          let loaded = try await read()
          draft = loaded.initial
          policy = loaded
        } catch { notice = "无法读取站点设置" }
      }
    }.nativeGlassSheet().nativeAdaptiveSheetSizing()
  }

  /// 根据仿真方式与本地服务开关筛选可编辑行。
  private func group(cloud: Bool) -> some View {
    let rows = SiteFormOptions.fields.filter {
      (!policyStore.policy.isLite || !["BROWSER_EMULATION", "FLARESOLVERR_URL"].contains($0.key))
        && $0.key.hasPrefix("COOKIECLOUD_") == cloud && SitePolicy.visible($0.key, in: draft)
    }
    return VStack(alignment: .leading, spacing: 8) {
      Text(cloud ? "CookieCloud" : "站点选项").font(.subheadline.weight(.medium)).foregroundStyle(
        .secondary
      ).padding(.horizontal, 8)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          ForEach(rows, id: \.key) { row in
            if row.key != rows.first?.key { CinematicFormDivider() }
            field(key: row.key, title: row.title, kind: row.kind)
          }
        }
      }
    }
  }

  /// 使用系统菜单、开关和安全输入框，保留旧版本自定义选项。
  private func field(key: String, title: String, kind: String) -> some View {
    let value = Binding(
      get: { draft[key] ?? "" },
      set: {
        draft[key] = $0
        notice = ""
      })
    let choices = SitePolicy.choices(kind)
    let original = policy?.initial[key] ?? ""
    return HStack(spacing: 10) {
      if kind == "toggle" {
        Toggle(
          title,
          isOn: Binding(
            get: { value.wrappedValue == "true" }, set: { value.wrappedValue = String($0) })
        )
        .accessibilityIdentifier("site-policy-" + key)
      } else {
        Text(title).layoutPriority(1)
        Spacer(minLength: 6)
        if !choices.isEmpty {
          Picker(title, selection: value) {
            ForEach(choices, id: \.key) { item in Text(item.title).tag(item.key) }
            if !choices.contains(where: { $0.key == original }) {
              Text(original.isEmpty ? "默认" : original).tag(original)
            }
          }.labelsHidden().tint(.secondary).accessibilityIdentifier("site-policy-" + key)
        } else {
          Group {
            if kind == "secret" {
              SecureField("可选", text: value)
            } else {
              TextField(kind == "pages" ? "必填" : "可选", text: value).keyboardType(
                kind == "pages" ? .numberPad : .default)
            }
          }.textFieldStyle(.plain).multilineTextAlignment(.trailing).textInputAutocapitalization(
            .never
          )
          .autocorrectionDisabled().font(.subheadline).accessibilityLabel(title)
          .accessibilityIdentifier("site-policy-" + key)
          if !value.wrappedValue.isEmpty {
            Button {
              value.wrappedValue = ""
            } label: {
              Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).accessibilityLabel("清空" + title).accessibilityIdentifier(
              "site-policy-clear-" + key)
          }
        }
      }
    }.padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 52)
  }

  /// 验证管理员身份和业务回执，禁止配置缺失时回落到默认表单。
  private func read() async throws -> SitePolicy {
    guard session.user.isSuperuser else { throw SitePolicy.Failure.invalid }
    let endpoint = try APIEndpoint(path: ["system", "env"])
    let env = try await session.request(
      endpoint, as: [String: JSONValue].self, requiring: .init(category: .admin)
    ).value
    return try SitePolicy(environment: env)
  }

  /// 保存前重新读取，保留部分失败的输入以便用户重试。
  private func save() async {
    guard let policy, valid, changed, !busy else { return }
    busy = true
    defer { busy = false }
    do {
      let latest = try await read()
      let patch = try policy.patch(draft, latest: latest)
      if !patch.isEmpty {
        let endpoint = try APIEndpoint(
          path: ["system", "env"], method: .post, body: JSONEncoder().encode(patch))
        try await session.perform(endpoint, requiring: .init(category: .admin))
      }
      dismiss()
    } catch SitePolicy.Failure.conflict { notice = "站点设置已变化，请重新打开" } catch {
      notice = "未能保存全部设置，请重试"
    }
  }

  /// 同步只确认任务已启动。重置成功后清理列表并重新读取站点。
  private func maintain(reset: Bool) async {
    guard !busy, !changed, session.user.isSuperuser else { return }
    busy = true
    defer { busy = false }
    do {
      let endpoint = try APIEndpoint(
        path: ["site", reset ? "reset" : "cookiecloud"], method: .post)
      try await session.perform(endpoint, requiring: .init(category: .admin))
      if reset {
        onReset()
        dismiss()
      } else {
        notice = "同步任务已启动"
      }
    } catch { notice = "操作未确认，请检查站点状态" }
  }
}

// MARK: - 站点解码模型

/// 列表与卡片所需的站点基本资料。
private struct NativeSiteItem: Decodable, Sendable, Identifiable {
  let id: Int
  let name: String
  let domain: String?
  let url: String?
  let isActive: Bool?
  let pri: Int?

  /// 列表仅解码展示属性，完整配置仅在编辑时加载。
  private enum CodingKeys: String, CodingKey {
    case id, name, domain, url, pri
    case isActive = "is_active"
  }
}

/// 流量历史的服务端响应。
private struct NativeSiteUserDataEnvelope: Decodable, Sendable {
  let success: Bool?
  let data: [NativeSiteUserData]?
}

/// 每日上传、下载与横轴位置。
private struct NativeSiteTrafficPoint: Identifiable {
  let index: Int
  let rawDay: String
  let shortDay: String
  let uploadGB: Double
  let downloadGB: Double
  let uploadBytes: Double
  let downloadBytes: Double

  var id: Int { index }
}

/// 按日期汇总的做种数量和体积。
private struct NativeSiteSeedingPoint: Identifiable {
  let index: Int
  let count: Int
  let volumeGB: Double
  let sizeBytes: Double

  var id: Int { index }
}

/// 单个站点的流量、做种和账户指标。
private struct NativeSiteUserData: Decodable, Sendable {
  let domain: String?
  let name: String?
  let username: String?
  let userLevel: String?
  let joinAt: String?
  let updatedDay: String?
  let updatedTime: String?
  let upload: Double
  let download: Double
  let ratio: Double
  let seeding: Int
  let seedingSize: Double
  let seedingInfo: [(Int, Double)]
  let bonus: Double
  let messageUnread: Int

  /// 支持缺失的可选统计值和做种明细。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    domain = try? c.decodeIfPresent(String.self, forKey: .domain)
    name = try? c.decodeIfPresent(String.self, forKey: .name)
    username = try? c.decodeIfPresent(String.self, forKey: .username)
    userLevel = try? c.decodeIfPresent(String.self, forKey: .userLevel)
    joinAt = try? c.decodeIfPresent(String.self, forKey: .joinAt)
    updatedTime = try? c.decodeIfPresent(String.self, forKey: .updatedTime)
    updatedDay = try? c.decodeIfPresent(String.self, forKey: .updatedDay)
    upload = (try? c.decodeIfPresent(Double.self, forKey: .upload)) ?? 0
    download = (try? c.decodeIfPresent(Double.self, forKey: .download)) ?? 0
    ratio = (try? c.decodeIfPresent(Double.self, forKey: .ratio)) ?? 0
    seeding = (try? c.decodeIfPresent(Int.self, forKey: .seeding)) ?? 0
    seedingSize = (try? c.decodeIfPresent(Double.self, forKey: .seedingSize)) ?? 0
    if let rawPairs = try? c.decodeIfPresent([[Double]].self, forKey: .seedingInfo) {
      seedingInfo = rawPairs.compactMap { pair in
        guard pair.count >= 2 else { return nil }
        guard let size = Int(exactly: pair[0].rounded()) else { return nil }
        return (size, pair[1])
      }
    } else {
      seedingInfo = []
    }
    bonus = (try? c.decodeIfPresent(Double.self, forKey: .bonus)) ?? 0
    messageUnread = (try? c.decodeIfPresent(Int.self, forKey: .messageUnread)) ?? 0
  }

  /// 服务端的流量与做种统计字段。
  private enum CodingKeys: String, CodingKey {
    case domain, name, username, upload, download, ratio, seeding, bonus
    case userLevel = "user_level"
    case joinAt = "join_at"
    case updatedDay = "updated_day"
    case updatedTime = "updated_time"
    case seedingSize = "seeding_size"
    case seedingInfo = "seeding_info"
    case messageUnread = "message_unread"
  }
}
