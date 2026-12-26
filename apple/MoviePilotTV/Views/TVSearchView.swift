import SwiftUI

/// TV 分屏搜索页：左侧 Liquid Glass 检索面板 + 右侧默认预填热门影视墙（告别空白空态）并实时切换搜索结果。
struct TVSearchView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager

  @State private var query: String = ""
  @State private var libraryResults: [TVMediaCard] = []
  @State private var discoverResults: [TVMediaCard] = []
  @State private var recommendations: [TVMediaCard] = []
  @State private var selectedScope: Scope = .all
  @State private var focusedBackdropURL: String?
  @State private var isSearching = false
  @State private var searchTask: Task<Void, Never>?

  enum Scope: String, CaseIterable, Identifiable {
    case all = "全部"
    case library = "媒体库"
    case discover = "可订阅"
    var id: String { rawValue }
  }

  private let hotKeywords = ["星际", "流浪", "异形", "哈利", "沙丘", "进击", "庆余年", "海贼王"]
  private let resultColumns = Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 4)

  private var isQueryEmpty: Bool {
    query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var visibleCards: [TVMediaCard] {
    if isQueryEmpty { return recommendations }
    switch selectedScope {
    case .all: return libraryResults + discoverResults
    case .library: return libraryResults
    case .discover: return discoverResults
    }
  }

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL
          ?? visibleCards.first?.backdropURL
          ?? visibleCards.first?.posterURL,
        blurRadius: 50,
        dimAmount: 0.50,
        bottomFeatherStart: 0.14
      )

      HStack(alignment: .top, spacing: 52) {
        // 左侧：Liquid Glass 搜索输入与热门检索词面板
        VStack(alignment: .leading, spacing: 26) {
          Text("搜索")
            .font(.system(size: 38, weight: .bold))
            .foregroundStyle(.white)

          TextField("片名、剧集、演员或语音听写…", text: $query)
            .font(.system(size: 22))
            .onSubmit { triggerSearch(immediate: true) }
            .onChange(of: query) { _, _ in triggerSearch(immediate: false) }

          HStack(spacing: 12) {
            Button {
              triggerSearch(immediate: true)
            } label: {
              Label("立即搜索", systemImage: "magnifyingglass")
            }
            .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 24, verticalPadding: 11))

            if !query.isEmpty {
              Button("清空") {
                query = ""
                libraryResults = []
                discoverResults = []
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))
            }
          }

          VStack(alignment: .leading, spacing: 14) {
            Text("热门检索词")
              .font(.system(size: 18, weight: .semibold))
              .foregroundStyle(Color.white.opacity(0.60))
            LazyVGrid(
              columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
              spacing: 12
            ) {
              ForEach(hotKeywords, id: \.self) { kw in
                Button {
                  query = kw
                  triggerSearch(immediate: true)
                } label: {
                  Text(kw)
                    .font(.system(size: 19, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(
                  TVGlassRowButtonStyle(
                    cornerRadius: 14,
                    isSelected: query == kw,
                    focusScale: 1.04
                  )
                )
              }
            }
          }

          Spacer()

          Text("同时检索媒体库已入库影片与 TMDB / 豆瓣可订阅影视。")
            .font(.system(size: 16))
            .foregroundStyle(Color.white.opacity(0.46))
        }
        .padding(32)
        .frame(width: 450)
        .tvLiquidGlass(cornerRadius: 30, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.30)

        // 右侧：热门预填或实时搜索结果海报墙
        VStack(alignment: .leading, spacing: 26) {
          HStack(spacing: 16) {
            if isQueryEmpty {
              Text("热门与最新推荐")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.94))
            } else {
              HStack(spacing: 4) {
                ForEach(Scope.allCases) { scope in
                  let count =
                    scope == .all
                    ? libraryResults.count + discoverResults.count
                    : (scope == .library ? libraryResults.count : discoverResults.count)
                  Button("\(scope.rawValue) (\(count))") {
                    selectedScope = scope
                  }
                  .buttonStyle(
                    TVTabItemButtonStyle(
                      isSelected: selectedScope == scope,
                      horizontalPadding: 20,
                      verticalPadding: 9
                    )
                  )
                }
              }
              .padding(5)
              .tvLiquidGlass(cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)
            }

            Spacer()

            if isSearching {
              ProgressView().tint(.white)
            }
          }

          if !isQueryEmpty && !isSearching && visibleCards.isEmpty {
            TVEmptyStateView(
              icon: "text.magnifyingglass",
              title: "未找到相关内容",
              message: "尝试缩短关键词，或切换到「全部」范围。"
            )
          } else {
            ScrollView(.vertical, showsIndicators: false) {
              LazyVGrid(columns: resultColumns, spacing: 36) {
                ForEach(visibleCards) { card in
                  TVPosterCardView(
                    card: card,
                    width: 266,
                    onFocusChanged: { focused in
                      if focused {
                        focusedBackdropURL = card.backdropURL ?? card.posterURL
                      }
                    }
                  ) {
                    onOpenDetail(card)
                  }
                }
              }
              .padding(.top, 10)
              .padding(.bottom, 96)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 84)
      .padding(.top, 134)
      .padding(.bottom, 40)
    }
    .task(id: session.activeAccount?.id) {
      await loadRecommendations()
    }
  }

  private func loadRecommendations() async {
    guard recommendations.isEmpty, let api = TVMediaAPI.current() else { return }
    var pool: [TVMediaCard] = []
    if let srv = try? await api.fetchMediaServerClients().first?.name,
      let latest = try? await api.fetchLatest(server: srv)
    {
      pool.append(contentsOf: latest.prefix(8))
    }
    if let hot = try? await api.fetchDiscoverMovies(page: 1) {
      let seen = Set(pool.map(\.title))
      pool.append(contentsOf: hot.filter { !seen.contains($0.title) }.prefix(8))
    }
    recommendations = pool
  }

  private func triggerSearch(immediate: Bool) {
    searchTask?.cancel()
    let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else {
      libraryResults = []
      discoverResults = []
      isSearching = false
      return
    }
    searchTask = Task {
      if !immediate {
        try? await Task.sleep(for: .milliseconds(380))
      }
      guard !Task.isCancelled, let api = TVMediaAPI.current() else { return }
      isSearching = true
      defer { isSearching = false }
      async let libTask = (try? api.searchMediaServer(title: keyword)) ?? []
      async let discTask = (try? api.searchDiscoverMedia(title: keyword)) ?? []
      let (libs, discs) = await (libTask, discTask)
      guard !Task.isCancelled else { return }
      libraryResults = libs
      discoverResults = discs
    }
  }
}
