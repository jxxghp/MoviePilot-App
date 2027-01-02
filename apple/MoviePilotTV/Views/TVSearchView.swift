import SwiftUI

/// TV 原生单屏搜索页：
/// - 基于 tvOS 原生 `NavigationStack` + `.searchable` + `.searchScopes` + `.searchSuggestions` 构建；
/// - 顶部原生横向单行键盘与语音输入零遮挡直达，配合本地 64 位位掩码分层补全索引实时高亮候选；
/// - 下方直接呈现「最佳结果」与全部网格海报墙，并自动为已入库作品标注「已入库」徽标。
struct TVSearchView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore
  @ObservedObject private var suggestionIndex = TVSearchSuggestionIndex.shared

  @State private var query: String = ""
  @State private var libraryResults: [TVMediaCard] = []
  @State private var discoverResults: [TVMediaCard] = []
  @State private var musicResults: [TVMediaCard] = []
  @State private var recommendations: [TVMediaCard] = []
  @State private var searchHistory: [String] = []
  @State private var selectedScope: Scope = .all
  @State private var focusedBackdropURL: String?
  @State private var isSearching = false
  @State private var searchError: String?
  @State private var searchTask: Task<Void, Never>?
  @State private var searchGeneration = UUID()
  @State private var skipNextQueryOnChange = false

  enum Scope: String, CaseIterable, Identifiable {
    case all = "全部"
    case library = "媒体库"
    case discover = "可订阅"
    case music = "音乐"
    var id: String { rawValue }
  }

  private static let maxHistoryCount = 12
  private let hotKeywords = ["星际", "流浪", "异形", "哈利", "沙丘", "进击", "庆余年", "海贼王"]
  private let resultColumns = Array(
    repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 5)

  private var isQueryEmpty: Bool {
    query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var historyStorageKey: String {
    let server = session.activeAccount?.serverURL ?? "none"
    let user = session.activeAccount?.username ?? "guest"
    return "tv.search.history.\(server)|\(user)"
  }

  private var allMergedResults: [TVMediaCard] {
    var seen = Set<String>()
    var merged: [TVMediaCard] = []
    for card in libraryResults + discoverResults + musicResults {
      if seen.insert(card.id).inserted {
        merged.append(card)
      }
    }
    return merged
  }

  private var visibleCards: [TVMediaCard] {
    if isQueryEmpty { return recommendations }
    switch selectedScope {
    case .all: return allMergedResults
    case .library: return libraryResults
    case .discover: return discoverResults
    case .music: return musicResults
    }
  }

  /// 基于本地分层索引生成的毫秒级联想建议。
  private var liveSuggestions: [TVSearchSuggestionIndex.Suggestion] {
    guard !isQueryEmpty else { return [] }
    return suggestionIndex.suggestions(for: query, limit: 8)
  }

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL
          ?? visibleCards.first?.backdropURL
          ?? visibleCards.first?.posterURL,
        blurRadius: 48,
        dimAmount: 0.48,
        bottomFeatherStart: 0.16
      )

      NavigationStack {
        searchBodyContent
          .searchable(
            text: $query,
            prompt: "片名、剧集、音乐或按住 Siri 语音搜索…"
          )
          .searchScopes($selectedScope) {
            ForEach(Scope.allCases) { scope in
              Text(scope.rawValue).tag(scope)
            }
          }
          .searchSuggestions {
            if isQueryEmpty {
              ForEach(searchHistory.prefix(5), id: \.self) { term in
                Label(term, systemImage: "clock.arrow.circlepath")
                  .searchCompletion(term)
              }
              ForEach(hotKeywords.prefix(5), id: \.self) { kw in
                Label(kw, systemImage: "flame.fill")
                  .searchCompletion(kw)
              }
            } else {
              ForEach(liveSuggestions) { suggestion in
                HStack(spacing: 10) {
                  Image(
                    systemName: suggestion.isInLibrary
                      ? "play.tv.fill"
                      : (suggestion.tier == .personal
                        ? "clock.arrow.circlepath" : "magnifyingglass")
                  )
                  Text(highlightedSuggestionTitle(suggestion.title, matching: query))
                  if suggestion.isInLibrary {
                    Text("已入库")
                      .font(.caption2.bold())
                      .foregroundStyle(Color(hex: 0x8CF0B4))
                  }
                }
                .searchCompletion(suggestion.title)
              }
            }
          }
          .onSubmit(of: .search) {
            triggerSearch(immediate: true)
          }
          .onChange(of: query) { _, _ in
            if skipNextQueryOnChange {
              skipNextQueryOnChange = false
              return
            }
            triggerSearch(immediate: false)
          }
      }
      .padding(.top, 118)
    }
    .task(id: session.activeAccount?.id) {
      loadHistory()
      await loadRecommendations()
    }
  }

  private var searchBodyContent: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 34) {
        // 输入为空时：最近搜索胶囊（热门检索词已由上方原生键盘联想条承接，避免重复占用首屏高度）
        if isQueryEmpty {
          if !searchHistory.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
              HStack {
                Text("最近搜索")
                  .font(.system(size: 24, weight: .bold))
                  .foregroundStyle(Color.white.opacity(0.92))
                Spacer()
                Button("清空历史") { clearHistory() }
                  .buttonStyle(
                    TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 8))
              }
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                  ForEach(searchHistory, id: \.self) { term in
                    Button {
                      applyQuickKeyword(term)
                    } label: {
                      Label(term, systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(
                      TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10)
                    )
                  }
                }
                .padding(.vertical, 8)
              }
            }
          }
        } else {
          // 实时本地补全胶囊 + 分域计数状态条
          if !liveSuggestions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 12) {
                ForEach(liveSuggestions) { item in
                  Button {
                    if let card = item.card {
                      onOpenDetail(card)
                    } else {
                      applyQuickKeyword(item.title)
                    }
                  } label: {
                    HStack(spacing: 8) {
                      Image(systemName: item.isInLibrary ? "play.tv.fill" : "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                      Text(highlightedSuggestionTitle(item.title, matching: query))
                      if item.isInLibrary {
                        Text("已入库")
                          .font(.system(size: 14, weight: .bold))
                          .foregroundStyle(Color(hex: 0x8CF0B4))
                      }
                    }
                  }
                  .buttonStyle(
                    TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 9))
                }
              }
              .padding(.vertical, 6)
            }
          }

          HStack(spacing: 16) {
            Text("搜索「\(query)」")
              .font(.system(size: 26, weight: .bold))
              .foregroundStyle(.white)
            TVBadge(
              text:
                "媒体库 \(libraryResults.count) · 可订阅 \(discoverResults.count) · 音乐 \(musicResults.count)",
              tone: .neutral
            )
            Spacer()
            if isSearching {
              HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("正在检索…")
                  .font(.system(size: 18, weight: .medium))
                  .foregroundStyle(Color.white.opacity(0.76))
              }
            }
          }
        }

        // 最佳结果横栏（有搜索词且命中媒体库或发现首位时突出展示）
        if !isQueryEmpty && !isSearching && !visibleCards.isEmpty {
          let topMatches = Array(visibleCards.prefix(4))
          VStack(alignment: .leading, spacing: 16) {
            Text("最佳结果")
              .font(.system(size: 24, weight: .bold))
              .foregroundStyle(Color.white.opacity(0.92))
            ScrollView(.horizontal, showsIndicators: false) {
              LazyHStack(spacing: 26) {
                ForEach(topMatches) { card in
                  TVWideCardView(
                    title: card.title,
                    subtitle: [card.year, card.itemType, card.isInLibrary ? "已入库" : "可订阅"]
                      .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                    imageURL: card.backdropURL ?? card.posterURL,
                    badgeText: card.isInLibrary ? "已入库" : card.itemType,
                    progressPercent: card.progressPercent,
                    width: 400,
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
              .padding(.vertical, 16)
            }
          }
        }

        // 结果网格 / 推荐网格 / 空态 / 错误态
        if let searchError, !isQueryEmpty, !isSearching {
          TVEmptyStateView(
            icon: "exclamationmark.triangle",
            title: "搜索暂时失败",
            message: searchError,
            actionTitle: "重试搜索"
          ) {
            triggerSearch(immediate: true)
          }
        } else if !isQueryEmpty && !isSearching && visibleCards.isEmpty {
          TVEmptyStateView(
            icon: "text.magnifyingglass",
            title: "未找到相关内容",
            message: "尝试缩短关键词，或切换顶部搜索范围（媒体库 / 可订阅 / 音乐）。"
          )
        } else if !visibleCards.isEmpty {
          VStack(alignment: .leading, spacing: 16) {
            Text(isQueryEmpty ? "热门与最新推荐" : "全部结果（\(visibleCards.count)）")
              .font(.system(size: 24, weight: .bold))
              .foregroundStyle(Color.white.opacity(0.92))
            LazyVGrid(columns: resultColumns, spacing: 34) {
              ForEach(visibleCards) { card in
                TVPosterCardView(
                  card: card,
                  width: 268,
                  badgeOverride: card.isInLibrary ? ("已入库", .success) : nil,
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
            .padding(.top, 8)
          }
        }
      }
      .padding(.horizontal, 84)
      .padding(.top, 16)
      .padding(.bottom, 96)
    }
  }

  /// 对补全标题中命中当前输入的前缀/子串加粗高亮。
  private func highlightedSuggestionTitle(_ title: String, matching needle: String)
    -> AttributedString
  {
    var attr = AttributedString(title)
    let clean = needle.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty,
      let range = title.range(of: clean, options: [.caseInsensitive, .diacriticInsensitive]),
      let attrRange = Range(range, in: attr)
    else { return attr }
    attr[attrRange].inlinePresentationIntent = .stronglyEmphasized
    return attr
  }

  private func applyQuickKeyword(_ keyword: String) {
    skipNextQueryOnChange = true
    query = keyword
    triggerSearch(immediate: true)
  }

  private func clearSearchState() {
    searchTask?.cancel()
    searchGeneration = UUID()
    libraryResults = []
    discoverResults = []
    musicResults = []
    searchError = nil
    isSearching = false
  }

  private func loadRecommendations() async {
    guard recommendations.isEmpty, let api = TVMediaAPI.current() else { return }
    var pool: [TVMediaCard] = []
    if let srv = try? await api.fetchMediaServerClients().first?.name,
      let latest = try? await api.fetchLatest(server: srv)
    {
      pool.append(contentsOf: latest.prefix(10))
      suggestionIndex.ingest(cards: latest, tier: .library)
    }
    if let hot = try? await api.fetchDiscoverMovies(page: 1) {
      let seen = Set(pool.map(\.title))
      pool.append(contentsOf: hot.filter { !seen.contains($0.title) }.prefix(10))
      suggestionIndex.ingest(cards: hot, tier: .discovery)
    }
    recommendations = pool
  }

  private func triggerSearch(immediate: Bool) {
    searchTask?.cancel()
    let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !keyword.isEmpty else {
      clearSearchState()
      return
    }
    let generation = UUID()
    searchGeneration = generation
    isSearching = true
    searchError = nil

    searchTask = Task {
      if !immediate {
        try? await Task.sleep(for: .milliseconds(340))
      }
      guard !Task.isCancelled, searchGeneration == generation else { return }
      guard let api = TVMediaAPI.current() else {
        searchError = "未连接到 MoviePilot 实例，请先检查连接状态。"
        isSearching = false
        return
      }
      defer {
        if searchGeneration == generation {
          isSearching = false
        }
      }

      async let libResult: Result<[TVMediaCard], Error> = {
        do { return .success(try await api.searchMediaServer(title: keyword)) } catch {
          return .failure(error)
        }
      }()
      async let discResult: Result<[TVMediaCard], Error> = {
        do { return .success(try await api.searchDiscoverMedia(title: keyword)) } catch {
          return .failure(error)
        }
      }()
      async let musicResult: Result<[TVMediaCard], Error> = {
        do { return .success(try await api.searchDiscoverMusic(title: keyword)) } catch {
          return .failure(error)
        }
      }()

      let (libRes, discRes, musicRes) = await (libResult, discResult, musicResult)
      guard !Task.isCancelled, searchGeneration == generation else { return }

      var succeededCount = 0
      var libs: [TVMediaCard] = []
      var discs: [TVMediaCard] = []
      var musics: [TVMediaCard] = []

      if case .success(let items) = libRes {
        succeededCount += 1
        libs = items.filter { !$0.isMusic }
        musics.append(contentsOf: items.filter(\.isMusic))
      }
      if case .success(let items) = discRes {
        succeededCount += 1
        discs = items
      }
      if case .success(let items) = musicRes {
        succeededCount += 1
        let existingIDs = Set(musics.map(\.id))
        musics.append(contentsOf: items.filter { !existingIDs.contains($0.id) })
      }

      if succeededCount == 0 {
        libraryResults = []
        discoverResults = []
        musicResults = []
        searchError = "搜索请求失败，请检查网络连接或实例状态后重试。"
      } else {
        searchError = nil
        libraryResults = libs
        discoverResults = discs
        musicResults = musics
        suggestionIndex.ingest(cards: libs, tier: .library)
        suggestionIndex.ingest(cards: discs, tier: .related)
        recordHistory(keyword)
      }
    }
  }

  private func loadHistory() {
    let saved = UserDefaults.standard.stringArray(forKey: historyStorageKey) ?? []
    searchHistory = Array(saved.prefix(Self.maxHistoryCount))
    suggestionIndex.ingestHistory(searchHistory)
  }

  private func recordHistory(_ raw: String) {
    let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return }
    var updated = searchHistory.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
    updated.insert(term, at: 0)
    if updated.count > Self.maxHistoryCount {
      updated = Array(updated.prefix(Self.maxHistoryCount))
    }
    searchHistory = updated
    UserDefaults.standard.set(updated, forKey: historyStorageKey)
    suggestionIndex.ingestHistory([term])
  }

  private func clearHistory() {
    searchHistory = []
    UserDefaults.standard.removeObject(forKey: historyStorageKey)
  }
}
