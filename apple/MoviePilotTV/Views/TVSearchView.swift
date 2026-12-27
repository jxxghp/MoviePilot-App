import SwiftUI

/// TV 分屏搜索页：左侧暗色玻璃搜索面板（含按实例+账号持久化的搜索历史与热门词）+ 右侧热门预填与分域实时结果海报墙。
struct TVSearchView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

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
    repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 4)

  private var isQueryEmpty: Bool {
    query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// 按当前实例地址与账号隔离的搜索历史存储键。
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

  /// 计算当前搜索范围内的可见结果数。
  private func count(for scope: Scope) -> Int {
    switch scope {
    case .all: allMergedResults.count
    case .library: libraryResults.count
    case .discover: discoverResults.count
    case .music: musicResults.count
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

      HStack(alignment: .top, spacing: 44) {
        // 左侧：Liquid Glass 搜索输入、最近搜索历史与热门检索词面板（预留水平内边距防止焦点缩放裁切）
        ScrollView(.vertical, showsIndicators: false) {
          VStack(alignment: .leading, spacing: 24) {
            Text("搜索")
              .font(.system(size: 38, weight: .bold))
              .foregroundStyle(.white)

            // 暗色玻璃底搜索输入框
            HStack(spacing: 12) {
              Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.72))
              TextField("片名、剧集、音乐或语音听写…", text: $query)
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .tint(prefs.accentColor)
                .onSubmit { triggerSearch(immediate: true) }
                .onChange(of: query) { _, _ in
                  if skipNextQueryOnChange {
                    skipNextQueryOnChange = false
                    return
                  }
                  triggerSearch(immediate: false)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background {
              RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.46))
                .overlay {
                  RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                }
            }

            HStack(spacing: 12) {
              Button {
                triggerSearch(immediate: true)
              } label: {
                Label("立即搜索", systemImage: "magnifyingglass")
              }
              .buttonStyle(
                TVPillButtonStyle(variant: .primary, horizontalPadding: 24, verticalPadding: 11))

              if !query.isEmpty {
                Button("清空") {
                  skipNextQueryOnChange = true
                  query = ""
                  clearSearchState()
                }
                .buttonStyle(
                  TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))
              }
            }

            // 按实例 + 账号持久化的最近搜索历史（上限 12 条，支持点击重搜、单条删除与一键清空）
            if !searchHistory.isEmpty {
              VStack(alignment: .leading, spacing: 12) {
                HStack {
                  Text("最近搜索")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.76))
                  Spacer()
                  Button("清空历史") {
                    clearHistory()
                  }
                  .buttonStyle(
                    TVPillButtonStyle(variant: .glass, horizontalPadding: 16, verticalPadding: 7))
                }

                VStack(spacing: 10) {
                  ForEach(searchHistory, id: \.self) { term in
                    HStack(spacing: 10) {
                      Button {
                        applyQuickKeyword(term)
                      } label: {
                        HStack(spacing: 10) {
                          Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 16, weight: .medium))
                            .opacity(0.72)
                          Text(term)
                            .font(.system(size: 19, weight: .medium))
                            .lineLimit(1)
                          Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                      }
                      .buttonStyle(
                        TVGlassRowButtonStyle(
                          cornerRadius: 14,
                          isSelected: query == term,
                          focusScale: 1.03
                        )
                      )

                      Button {
                        removeHistory(term)
                      } label: {
                        Image(systemName: "xmark")
                          .font(.system(size: 16, weight: .semibold))
                          .frame(width: 44, height: 44)
                      }
                      .buttonStyle(
                        TVGlassRowButtonStyle(cornerRadius: 14, focusScale: 1.05)
                      )
                      .accessibilityLabel("删除历史记录 \(term)")
                    }
                  }
                }
              }
            }

            VStack(alignment: .leading, spacing: 14) {
              Text("热门检索词")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.76))
              LazyVGrid(
                columns: [
                  GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12),
                ],
                spacing: 12
              ) {
                ForEach(hotKeywords, id: \.self) { kw in
                  Button {
                    applyQuickKeyword(kw)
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

            Text("同时检索媒体库已入库影片、TMDB / 豆瓣可订阅影视与音乐曲库。")
              .font(.system(size: 16))
              .foregroundStyle(Color.white.opacity(0.68))
              .padding(.top, 4)
          }
          .padding(.horizontal, 28)
          .padding(.vertical, 28)
        }
        .frame(width: 480)
        .tvLiquidGlass(cornerRadius: 30, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.30)

        // 右侧：热门预填或实时搜索结果海报墙
        VStack(alignment: .leading, spacing: 24) {
          HStack(spacing: 16) {
            if isQueryEmpty {
              Text("热门与最新推荐")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.94))
            } else {
              HStack(spacing: 4) {
                ForEach(Scope.allCases) { scope in
                  Button("\(scope.rawValue) (\(count(for: scope)))") {
                    selectedScope = scope
                  }
                  .buttonStyle(
                    TVTabItemButtonStyle(
                      isSelected: selectedScope == scope,
                      horizontalPadding: 18,
                      verticalPadding: 9
                    )
                  )
                }
              }
              .padding(5)
              .tvLiquidGlass(
                cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)
            }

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
          .padding(.horizontal, 20)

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
              message: "尝试缩短关键词，或切换到「全部」或「音乐」分域。"
            )
          } else {
            ScrollView(.vertical, showsIndicators: false) {
              LazyVGrid(columns: resultColumns, spacing: 36) {
                ForEach(visibleCards) { card in
                  TVPosterCardView(
                    card: card,
                    width: 256,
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
              .padding(.horizontal, 22)
              .padding(.top, 16)
              .padding(.bottom, 96)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 76)
      .padding(.top, 134)
      .padding(.bottom, 40)
    }
    .task(id: session.activeAccount?.id) {
      loadHistory()
      await loadRecommendations()
    }
  }

  /// 点击热词或历史词时跳过下一次 `onChange` 防抖，直接触发即时检索。
  private func applyQuickKeyword(_ keyword: String) {
    skipNextQueryOnChange = true
    query = keyword
    triggerSearch(immediate: true)
  }

  /// 清空结果并使未返回的请求失效。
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
      pool.append(contentsOf: latest.prefix(8))
    }
    if let hot = try? await api.fetchDiscoverMovies(page: 1) {
      let seen = Set(pool.map(\.title))
      pool.append(contentsOf: hot.filter { !seen.contains($0.title) }.prefix(8))
    }
    recommendations = pool
  }

  /// 执行防抖或即时搜索：输入非空立即进入检索态消除 380ms 闪烁，区分全路失败错误态与空结果态。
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
        try? await Task.sleep(for: .milliseconds(380))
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
        recordHistory(keyword)
      }
    }
  }

  // MARK: - 搜索历史持久化（按实例 + 账号隔离，最多 12 条）

  /// 恢复当前账号在此实例上的搜索词。
  private func loadHistory() {
    let saved = UserDefaults.standard.stringArray(forKey: historyStorageKey) ?? []
    searchHistory = Array(saved.prefix(Self.maxHistoryCount))
  }

  /// 将最近使用的关键词移动到列表顶部。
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
  }

  /// 删除指定历史词并同步本机存储。
  private func removeHistory(_ term: String) {
    let updated = searchHistory.filter { $0 != term }
    searchHistory = updated
    UserDefaults.standard.set(updated, forKey: historyStorageKey)
  }

  /// 清理当前实例和账号的全部本机检索记录。
  private func clearHistory() {
    searchHistory = []
    UserDefaults.standard.removeObject(forKey: historyStorageKey)
  }
}
