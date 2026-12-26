import SwiftUI

/// TV 订阅中心：简洁展示当前追剧进度与列表，支持「添加订阅（热门发现）」与「取消订阅（二次确认）」，
/// 不包含复杂的规则编辑器。
struct TVSubscribeView: View {
  enum Tab: String, CaseIterable, Identifiable {
    case all = "全部"
    case tv = "电视剧"
    case movie = "电影"
    case music = "音乐"
    case discover = "添加订阅"

    var id: String { rawValue }
  }

  var initialTab: Tab = .all
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var activeTab: Tab = .all
  @State private var subscriptions: [TVSubscribeItem] = []
  @State private var discoverPool: [TVMediaCard] = []
  @State private var isLoading = true
  @State private var errorMessage: String?
  @State private var pendingCancel: TVSubscribeItem?
  @State private var busyID: String?
  @State private var toastMessage: String?
  @State private var toastIsError = false

  private var filteredSubscriptions: [TVSubscribeItem] {
    switch activeTab {
    case .all: subscriptions
    case .tv: subscriptions.filter { ($0.type ?? "").contains("电视") || ($0.type ?? "").lowercased().contains("tv") }
    case .movie: subscriptions.filter { ($0.type ?? "").contains("电影") || ($0.type ?? "").lowercased().contains("movie") }
    case .music: subscriptions.filter { ($0.type ?? "").contains("音乐") || ($0.type ?? "").lowercased().contains("music") }
    case .discover: []
    }
  }

  private var totalCompletedEpisodes: Int {
    subscriptions.reduce(0) { $0 + $1.completedEpisodes }
  }

  private var totalEpisodes: Int {
    subscriptions.reduce(0) { $0 + max(0, $1.totalEpisode ?? 0) }
  }

  private var overallPercent: Int {
    guard totalEpisodes > 0 else { return 0 }
    return Int((Double(totalCompletedEpisodes) / Double(totalEpisodes) * 100).rounded())
  }

  private let discoverColumns = Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 6)
  private let subColumns = Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 2)

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 30) {
        // 顶部精简汇总条（千分位 + 无 .0）
        HStack(spacing: 28) {
          VStack(alignment: .leading, spacing: 6) {
            Text("我的订阅")
              .font(.system(size: 40, weight: .bold))
              .foregroundStyle(.white)
            Text("TV 端支持浏览进度、添加与取消订阅；复杂规则请前往手机端或 Web 端调整")
              .font(.system(size: 19))
              .foregroundStyle(Color.white.opacity(0.60))
          }
          Spacer()
          summaryMetric(label: "在追/订阅总数", value: TVFormatters.count(subscriptions.count))
          if totalEpisodes > 0 {
            summaryMetric(
              label: "集数进度 (\(overallPercent)%)",
              value: "\(TVFormatters.count(totalCompletedEpisodes))/\(TVFormatters.count(totalEpisodes))"
            )
          }
        }

        // 分区 Tab 胶囊
        HStack(spacing: 14) {
          ForEach(Tab.allCases) { tab in
            Button {
              activeTab = tab
              if tab == .discover && discoverPool.isEmpty {
                Task { await loadDiscover() }
              }
            } label: {
              HStack(spacing: 8) {
                if tab == .discover {
                  Image(systemName: "plus.circle.fill")
                }
                Text(tab.rawValue)
              }
            }
            .buttonStyle(
              TVPillButtonStyle(
                variant: activeTab == tab ? .selected : .glass,
                horizontalPadding: 26,
                verticalPadding: 12
              )
            )
          }
          Spacer()
          Button {
            Task { await loadSubscriptions() }
          } label: {
            Label("刷新", systemImage: "arrow.clockwise")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 12))
        }

        if activeTab == .discover {
          discoverGrid
        } else {
          subscriptionList
        }
      }
      .padding(.horizontal, 80)
      .padding(.top, 130)
      .padding(.bottom, 96)
    }
    .alert(
      "取消订阅确认",
      isPresented: Binding(
        get: { pendingCancel != nil },
        set: { if !$0 { pendingCancel = nil } }
      )
    ) {
      Button("取消订阅", role: .destructive) {
        if let target = pendingCancel {
          Task { await cancelSubscription(target) }
        }
      }
      Button("保留", role: .cancel) { pendingCancel = nil }
    } message: {
      Text("确定要取消订阅《\(pendingCancel?.name ?? "")》吗？已下载入库的媒体文件不会被删除。")
    }
    .overlay(alignment: .bottom) {
      if let toastMessage {
        TVToastBanner(message: toastMessage, isError: toastIsError)
          .padding(.bottom, 48)
      }
    }
    .task(id: session.activeAccount?.id) {
      activeTab = initialTab
      await loadSubscriptions()
      if activeTab == .discover && discoverPool.isEmpty {
        await loadDiscover()
      }
    }
    .onChange(of: initialTab) { _, next in
      activeTab = next
      if next == .discover && discoverPool.isEmpty {
        Task { await loadDiscover() }
      }
    }
  }

  private func summaryMetric(label: String, value: String) -> some View {
    VStack(alignment: .trailing, spacing: 4) {
      Text(value)
        .font(.system(size: 34, weight: .bold))
        .foregroundStyle(.white)
        .monospacedDigit()
      Text(label)
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(Color.white.opacity(0.60))
    }
    .padding(.horizontal, 26)
    .padding(.vertical, 16)
    .tvGlassCard(cornerRadius: 20, opacity: 0.09)
  }

  private var subscriptionList: some View {
    Group {
      if isLoading && subscriptions.isEmpty {
        VStack(spacing: 16) {
          ProgressView().tint(.white)
          Text("正在加载订阅列表…")
            .font(.system(size: 22))
            .foregroundStyle(Color.white.opacity(0.68))
        }
        .frame(maxWidth: .infinity, minHeight: 380)
      } else if let errorMessage, subscriptions.isEmpty {
        TVEmptyStateView(
          icon: "bookmark.slash",
          title: "订阅加载失败",
          message: errorMessage,
          actionTitle: "重试"
        ) {
          Task { await loadSubscriptions() }
        }
      } else if filteredSubscriptions.isEmpty {
        TVEmptyStateView(
          icon: "bookmark",
          title: "暂无\(activeTab == .all ? "" : activeTab.rawValue)订阅",
          message: "切换到「添加订阅」标签即可从热门影视一键订阅。",
          actionTitle: "去添加订阅"
        ) {
          activeTab = .discover
          Task { await loadDiscover() }
        }
      } else {
        LazyVGrid(columns: subColumns, spacing: 24) {
          ForEach(filteredSubscriptions) { item in
            subscriptionCard(item)
          }
        }
      }
    }
  }

  private func subscriptionCard(_ item: TVSubscribeItem) -> some View {
    let countdown = TVFormatters.airDateCountdown(from: item.nextAirDate ?? item.date)
    return HStack(spacing: 22) {
      TVRemoteImage(
        url: TVMediaAPI.imageURL(raw: item.poster ?? item.backdrop, maxWidth: 420),
        authToken: session.activeToken,
        instanceOrigin: session.activeOrigin,
        fallbackIcon: "bookmark"
      )
      .frame(width: 132, height: 198)
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          TVBadge(text: item.displayType, tone: .info)
          if item.isPaused {
            TVBadge(text: "已暂停", tone: .neutral)
          } else {
            TVBadge(text: countdown.text, tone: countdown.tone)
          }
          if let score = TVFormatters.rating(item.vote) {
            TVBadge(text: "★ \(score)", tone: .warning)
          }
        }

        Text(item.name)
          .font(.system(size: 26, weight: .bold))
          .foregroundStyle(.white)
          .lineLimit(1)

        let meta = [item.year?.value, item.season.map { "第 \($0) 季" }]
          .compactMap { $0 }
          .filter { !$0.isEmpty }
          .joined(separator: " · ")
        if !meta.isEmpty {
          Text(meta)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.68))
        }

        if let total = item.totalEpisode, total > 0 {
          VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
              ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(prefs.accentColor)
                  .frame(width: geo.size.width * item.progressFraction)
              }
            }
            .frame(height: 6)
            Text("已获取 \(TVFormatters.count(item.completedEpisodes)) / \(TVFormatters.count(total)) 集")
              .font(.system(size: 16))
              .foregroundStyle(Color.white.opacity(0.65))
              .monospacedDigit()
          }
        }

        HStack(spacing: 14) {
          if let card = item.targetMediaCard {
            Button("查看详情") {
              onOpenDetail(card)
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
          }
          Button("取消订阅") {
            pendingCancel = item
          }
          .buttonStyle(TVPillButtonStyle(variant: .destructive, horizontalPadding: 20, verticalPadding: 9))
          .disabled(busyID == "sub:\(item.id)")
        }
        .padding(.top, 2)
      }
      Spacer(minLength: 0)
    }
    .padding(20)
    .tvGlassCard(cornerRadius: 24, opacity: 0.08)
  }

  private var discoverGrid: some View {
    Group {
      if discoverPool.isEmpty {
        VStack(spacing: 16) {
          ProgressView().tint(.white)
          Text("正在加载热门影视…")
            .font(.system(size: 22))
            .foregroundStyle(Color.white.opacity(0.68))
        }
        .frame(maxWidth: .infinity, minHeight: 380)
      } else {
        LazyVGrid(columns: discoverColumns, spacing: 30) {
          ForEach(discoverPool) { card in
            VStack(alignment: .leading, spacing: 10) {
              TVPosterCardView(card: card, width: 268) {
                onOpenDetail(card)
              }
              Button {
                Task { await quickAddSubscription(card) }
              } label: {
                Label(
                  isCardSubscribed(card) ? "已订阅" : "添加订阅",
                  systemImage: isCardSubscribed(card) ? "checkmark" : "plus"
                )
                .font(.system(size: 18, weight: .semibold))
                .frame(maxWidth: .infinity)
              }
              .buttonStyle(
                TVPillButtonStyle(
                  variant: isCardSubscribed(card) ? .selected : .primary,
                  horizontalPadding: 14,
                  verticalPadding: 10
                )
              )
              .disabled(busyID == card.id || isCardSubscribed(card))
            }
          }
        }
      }
    }
  }

  private func isCardSubscribed(_ card: TVMediaCard) -> Bool {
    subscriptions.contains { sub in
      if let t = card.tmdbID, let st = sub.tmdbID, t == st { return true }
      return sub.name == card.title && (sub.year?.value == card.year || card.year == nil)
    }
  }

  private func loadSubscriptions() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    do {
      subscriptions = try await api.fetchSubscriptions()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func loadDiscover() async {
    guard let api = TVMediaAPI.current() else { return }
    async let movies = (try? api.fetchDiscoverMovies(page: 1)) ?? []
    async let tvs = (try? api.fetchDiscoverTVs(page: 1)) ?? []
    let (m, t) = await (movies, tvs)
    discoverPool = m + t
  }

  private func quickAddSubscription(_ card: TVMediaCard) async {
    guard let api = TVMediaAPI.current() else { return }
    busyID = card.id
    defer { busyID = nil }
    do {
      var mSource: String?
      var mID: String?
      if case .discover(let s, let id, _) = card.source {
        mSource = s
        mID = id
      }
      _ = try await api.addSubscription(
        name: card.title,
        mediaType: card.itemType ?? "电影",
        year: card.year,
        tmdbID: card.tmdbID,
        mediaSource: mSource,
        mediaID: mID
      )
      showToast("已添加《\(card.title)》订阅")
      await loadSubscriptions()
    } catch {
      showToast("添加订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  private func cancelSubscription(_ item: TVSubscribeItem) async {
    guard let api = TVMediaAPI.current() else { return }
    busyID = "sub:\(item.id)"
    defer {
      busyID = nil
      pendingCancel = nil
    }
    do {
      try await api.cancelSubscription(id: item.id)
      subscriptions.removeAll { $0.id == item.id }
      showToast("已取消订阅《\(item.name)》")
    } catch {
      showToast("取消订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  private func showToast(_ msg: String, isError: Bool = false) {
    toastIsError = isError
    withAnimation { toastMessage = msg }
    Task {
      try? await Task.sleep(for: .seconds(2.2))
      withAnimation {
        if toastMessage == msg { toastMessage = nil }
      }
    }
  }
}
