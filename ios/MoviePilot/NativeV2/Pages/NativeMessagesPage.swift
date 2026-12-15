import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生消息中心：直连 `GET /api/v1/message/web` 展示系统/订阅/整理/下载通知时间线。
@MainActor
struct NativeMessagesPage: View {
  /// 消息类型快捷过滤。
  private enum Category: String, CaseIterable, Identifiable {
    case all = "全部"
    case subscribe = "订阅"
    case transfer = "整理"
    case download = "下载"
    case site = "站点"

    /// 固定分类标签作为标识。
    var id: String { rawValue }
  }

  private static let pageSize = 20
  private static let cacheKey = "messages|list"
  let session: NativeSession

  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @ObservedObject private var routeHub = NativeSystemRouteHub.shared
  @State private var messages: [NativeMessageItem] = []
  @State private var category: Category = .all
  @State private var page = 1
  @State private var hasMore = false
  @State private var isLoading = true
  @State private var isLoadingMore = false
  @State private var loadFailed = false
  @State private var loadMoreFailed = false
  @State private var generation = 0
  @State private var attempt = 0

  /// 统一深色紫玫瑰渐变背景、分类筛选胶囊与带配图的透色通知卡片。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          categoryBar
          if isLoading && messages.isEmpty {
            NativeCardListSkeletonView(count: 4, style: .messageCard)
              .transition(.opacity)
          } else {
            if loadFailed { failureCard }
            if filteredMessages.isEmpty {
              if !loadFailed { emptyCard }
            } else {
              LazyVStack(spacing: 12) {
                ForEach(Array(filteredMessages.enumerated()), id: \.element.id) { index, item in
                  messageCard(item)
                    .onAppear { loadMoreIfNeeded(at: index) }
                }
              }
            }
            if !isLoading && !loadFailed { paginationFooter }
          }
        }
        .frame(maxWidth: 840)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await reload(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-messages-scroll")
    }
    .navigationTitle("消息中心")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Section("筛选消息") {
            ForEach(visibleCategories) { option in
              Button {
                category = option
              } label: {
                if category == option {
                  Label(option.rawValue, systemImage: "checkmark")
                } else {
                  Text(option.rawValue)
                }
              }
            }
          }
        } label: {
          Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .tint(.primary)
        .accessibilityLabel("筛选消息")
        .accessibilityIdentifier("native-messages-filter")
      }
    }
    .task(id: attempt) { await reload(forceRefresh: attempt > 0) }
    .onDisappear {
      generation += 1
      isLoadingMore = false
    }
    .onAppear {
      if !policyStore.isResourceSearchEnabled && category == .site {
        category = .all
      }
    }
    .onChange(of: policyStore.isResourceSearchEnabled) { enabled in
      if !enabled && category == .site {
        category = .all
      }
    }
    .onChange(of: routeHub.messagesRefreshRevision) { _ in
      category = .all
      Task { await reload(forceRefresh: true) }
    }
  }

  /// 按资源搜索开关过滤可见的消息分类列表。
  private var visibleCategories: [Category] {
    policyStore.isResourceSearchEnabled
      ? Category.allCases : Category.allCases.filter { $0 != .site }
  }

  /// 经分类过滤后的消息列表。
  private var filteredMessages: [NativeMessageItem] {
    guard category != .all else { return messages }
    return messages.filter { ($0.mtype ?? "").contains(category.rawValue) }
  }

  /// 顶部分类胶囊栏。
  private var categoryBar: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(visibleCategories) { option in
          let selected = category == option
          Button {
            category = option
          } label: {
            Text(option.rawValue)
              .font(.subheadline.weight(selected ? .semibold : .regular))
              .foregroundStyle(.primary.opacity(selected ? 0.98 : 0.78))
              .padding(.horizontal, 13)
              .padding(.vertical, 7)
              .background {
                Capsule()
                  .fill(selected ? NativeTheme.brand.opacity(0.18) : NativeTheme.chipFill)
                  .overlay {
                    Capsule().strokeBorder(.primary.opacity(selected ? 0.28 : 0.14), lineWidth: 0.6)
                  }
              }
              .frame(minHeight: 36)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-messages-filter-\(option.rawValue)")
        }
      }
    }
    .scrollIndicators(.hidden)
  }

  /// 单条通知玻璃卡片：媒体配图置顶于标题和正文上方，随后呈现分类徽标、时间戳、标题与正文。
  private func messageCard(_ item: NativeMessageItem) -> some View {
    let artworkURL = NativeMediaDetailPage.resolveArtwork(
      item.image ?? item.poster, source: "themoviedb")
    return CinematicPanel(padding: 13) {
      VStack(alignment: .leading, spacing: 10) {
        if let artworkURL {
          NativeMediaArtwork(
            session: session, reference: artworkURL, role: .continueWatching, maximumWidth: 720
          )
          .frame(maxWidth: .infinity)
          .frame(height: 156)
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
          }
        }
        HStack(spacing: 8) {
          if let mtype = item.mtype, !mtype.isEmpty {
            Text(mtype)
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.primary)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background {
                Capsule().fill(Color(red: 0.44, green: 0.34, blue: 0.68).opacity(0.65))
              }
          }
          Spacer()
          if let time = item.regTime, !time.isEmpty {
            Text(time)
              .font(.caption2.monospacedDigit())
              .foregroundStyle(.primary.opacity(0.58))
          }
        }
        if let title = item.title, !title.isEmpty {
          Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
        }
        if let text = item.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
          Text(text)
            .font(.footnote)
            .lineSpacing(3)
            .foregroundStyle(.primary.opacity(0.76))
        }
      }
    }
  }

  /// 原始时间线还有后续页时，只声明当前范围没有匹配。
  private var emptyCard: some View {
    CinematicPanel {
      VStack(spacing: 10) {
        Image(systemName: "bell")
          .font(.largeTitle)
          .foregroundStyle(.primary.opacity(0.55))
        Text(hasMore ? "已载入的消息中暂无匹配" : "暂无通知消息").font(.headline)
      }
      .frame(maxWidth: .infinity, minHeight: 150)
    }
  }

  /// 空分类可主动翻页，下一页失败可按原页重试。
  @ViewBuilder private var paginationFooter: some View {
    if hasMore {
      Group {
        if isLoadingMore {
          ProgressView().tint(.primary)
        } else {
          Button(loadMoreFailed ? "读取失败，重试" : "查看更早消息") {
            Task { await loadMore() }
          }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-messages-next-page")
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 12)
    }
  }

  /// 刷新失败时保留已载入的时间线。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label("暂时无法载入消息中心", systemImage: "exclamationmark.triangle").font(.headline)
        Button("重试") { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-messages-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 重新加载第一页消息；命中页面缓存时静默复用，下拉刷新强制重拉。
  private func reload(forceRefresh: Bool = false) async {
    generation += 1
    let requestGeneration = generation
    isLoading = true
    isLoadingMore = false
    loadFailed = false
    loadMoreFailed = false
    defer {
      if generation == requestGeneration { isLoading = false }
    }
    if !forceRefresh,
      let cached: (messages: [NativeMessageItem], page: Int, hasMore: Bool) =
        NativePageDataCache.shared.get(Self.cacheKey, session: session)
    {
      messages = cached.messages
      page = cached.page
      hasMore = cached.hasMore
      return
    }
    do {
      let loaded = try await fetchPage(1)
      try Task.checkCancellation()
      guard generation == requestGeneration else { return }
      var existing = Set<Int>()
      messages = loaded.filter { existing.insert($0.id).inserted }
      page = 2
      hasMore = loaded.count >= Self.pageSize
      cacheTimeline()
    } catch is CancellationError {
      return
    } catch {
      if generation == requestGeneration { loadFailed = true }
    }
  }

  /// 可见消息靠近底部时保持现有自动加载行为，失败后转为手动重试。
  private func loadMoreIfNeeded(at index: Int) {
    guard !loadMoreFailed, index >= max(filteredMessages.count - 3, 0) else { return }
    Task { await loadMore() }
  }

  /// 类别只作用于显示，服务端返回的原始条数决定是否继续翻页。
  private func loadMore() async {
    guard hasMore && !isLoading && !isLoadingMore && !loadFailed else { return }
    let requestGeneration = generation
    let nextPage = page
    isLoadingMore = true
    loadMoreFailed = false
    defer {
      if generation == requestGeneration { isLoadingMore = false }
    }
    do {
      let loaded = try await fetchPage(nextPage)
      try Task.checkCancellation()
      guard generation == requestGeneration else { return }
      var existing = Set(messages.map(\.id))
      messages.append(contentsOf: loaded.filter { existing.insert($0.id).inserted })
      page = nextPage + 1
      hasMore = loaded.count >= Self.pageSize
      cacheTimeline()
    } catch is CancellationError {
      return
    } catch {
      if generation == requestGeneration { loadMoreFailed = true }
    }
  }

  /// 缓存完整原始分页游标，返回消息中心时可以继续浏览。
  private func cacheTimeline() {
    NativePageDataCache.shared.set(
      (messages: messages, page: page, hasMore: hasMore), for: Self.cacheKey, session: session)
  }

  /// 请求指定页的 Web 消息接口。
  private func fetchPage(_ pageNumber: Int) async throws -> [NativeMessageItem] {
    let endpoint = try APIEndpoint(
      path: ["message", "web"],
      query: [
        URLQueryItem(name: "page", value: String(pageNumber)),
        URLQueryItem(name: "count", value: String(Self.pageSize)),
      ])
    return try await session.request(endpoint, as: [NativeMessageItem].self).value
  }
}

/// `GET /api/v1/message/web` 单条消息投影。
private struct NativeMessageItem: Decodable, Sendable, Identifiable {
  let id: Int
  let mtype: String?
  let title: String?
  let text: String?
  let image: String?
  let poster: String?
  let regTime: String?

  /// 对应后端消息时间线字段。
  private enum CodingKeys: String, CodingKey {
    case id
    case mtype
    case title
    case text
    case image
    case poster
    case regTime = "reg_time"
  }
}
