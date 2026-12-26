import SwiftUI

/// TV 分屏搜索页：左侧支持遥控器原生键盘/快捷词，右侧实时展示「媒体库已入库」与「可订阅影视」结果。
struct TVSearchView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager

  @State private var query: String = ""
  @State private var libraryResults: [TVMediaCard] = []
  @State private var discoverResults: [TVMediaCard] = []
  @State private var selectedScope: Scope = .all
  @State private var isSearching = false
  @State private var searchTask: Task<Void, Never>?

  enum Scope: String, CaseIterable, Identifiable {
    case all = "全部"
    case library = "媒体库"
    case discover = "可订阅"
    var id: String { rawValue }
  }

  private let hotKeywords = ["星际", "流浪", "异形", "哈利", "沙丘", "进击", "庆余年", "海贼王"]
  private let resultColumns = Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: 4)

  private var visibleCards: [TVMediaCard] {
    switch selectedScope {
    case .all: libraryResults + discoverResults
    case .library: libraryResults
    case .discover: discoverResults
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: 50) {
      // 左侧：搜索输入 + 热门词 + 快捷字符
      VStack(alignment: .leading, spacing: 26) {
        Text("搜索")
          .font(.system(size: 40, weight: .bold))
          .foregroundStyle(.white)

        TextField("搜索片名、剧集或演员…", text: $query)
          .font(.system(size: 24))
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
          Text("快捷检索词")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.65))
          LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 12
          ) {
            ForEach(hotKeywords, id: \.self) { kw in
              Button(kw) {
                query = kw
                triggerSearch(immediate: true)
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 18, verticalPadding: 10))
            }
          }
        }

        Spacer()
        Text("同时搜索已入库媒体（可直接播放）与 TMDB/豆瓣影视（可一键订阅）。")
          .font(.system(size: 17))
          .foregroundStyle(Color.white.opacity(0.48))
      }
      .frame(width: 470)

      // 右侧：实时结果网格
      VStack(alignment: .leading, spacing: 22) {
        HStack(spacing: 12) {
          ForEach(Scope.allCases) { scope in
            let count =
              scope == .all
              ? libraryResults.count + discoverResults.count
              : (scope == .library ? libraryResults.count : discoverResults.count)
            Button {
              selectedScope = scope
            } label: {
              Text("\(scope.rawValue)\(query.isEmpty ? "" : " (\(count))")")
            }
            .buttonStyle(
              TVPillButtonStyle(
                variant: selectedScope == scope ? .selected : .glass,
                horizontalPadding: 22,
                verticalPadding: 10
              )
            )
          }
          Spacer()
          if isSearching {
            ProgressView().tint(.white)
          }
        }

        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          TVEmptyStateView(
            icon: "magnifyingglass",
            title: "输入关键词开始搜索",
            message: "支持 Siri 语音听写，也可点击左侧快捷词快速检索。"
          )
        } else if !isSearching && visibleCards.isEmpty {
          TVEmptyStateView(
            icon: "text.magnifyingglass",
            title: "未找到相关内容",
            message: "尝试缩短关键词，或切换到「全部」范围。"
          )
        } else {
          ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: resultColumns, spacing: 28) {
              ForEach(visibleCards) { card in
                TVPosterCardView(card: card, width: 256) {
                  onOpenDetail(card)
                }
              }
            }
            .padding(.bottom, 80)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 80)
    .padding(.top, 130)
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
