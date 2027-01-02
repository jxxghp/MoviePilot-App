import MoviePilotCore
import SwiftUI

/// TV 发现页（纯线上影视与音乐探索，与片库彻底解耦）：
/// 全屏沉浸式 Hero 剧照 + 本周趋势 / 热门电影 / 热门剧集 / 豆瓣热映 / 豆瓣 Top250 / 热门音乐。
struct TVHomeView: View {
  let onOpenDetail: (TVMediaCard) -> Void
  let onOpenMusicTab: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var trending: [TVMediaCard] = []
  @State private var movies: [TVMediaCard] = []
  @State private var tvs: [TVMediaCard] = []
  @State private var doubanShowing: [TVMediaCard] = []
  @State private var doubanTop250: [TVMediaCard] = []
  @State private var hotMusic: [TVMusicAlbumCard] = []
  @State private var heroIndex: Int = 0
  @State private var focusedHeroCard: TVMediaCard?
  @State private var focusedBackdropURL: String?
  @State private var isLoading = true
  @State private var errorMessage: String?

  private var heroItems: [TVMediaCard] {
    let pool = !trending.isEmpty ? trending : (!movies.isEmpty ? movies : tvs)
    return Array(pool.prefix(6))
  }

  private var currentHero: TVMediaCard? {
    if let focusedHeroCard { return focusedHeroCard }
    guard !heroItems.isEmpty else { return nil }
    return heroItems[min(heroIndex, heroItems.count - 1)]
  }

  private var activeBackdropURL: String? {
    focusedBackdropURL ?? currentHero?.backdropURL ?? currentHero?.posterURL
  }

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: activeBackdropURL,
        blurRadius: 0,
        dimAmount: 0.16,
        bottomFeatherStart: 0.36
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 50) {
          if let hero = currentHero {
            heroStage(hero)
          } else if isLoading {
            skeletonHero
          } else if let errorMessage {
            TVEmptyStateView(
              icon: "sparkles.tv",
              title: L10n.text("未能加载发现内容"),
              message: errorMessage,
              actionTitle: L10n.text("重试")
            ) {
              Task { await loadData() }
            }
            .padding(.top, 180)
          }

          if !trending.isEmpty {
            posterRail(
              title: L10n.text("本周趋势"),
              trailing: L10n.text("TMDB 热度榜"),
              cards: trending
            )
          }

          if !movies.isEmpty {
            posterRail(
              title: L10n.text("热门电影"),
              trailing: "\(TVFormatters.count(movies.count)) 部",
              cards: movies
            )
          }

          if !tvs.isEmpty {
            posterRail(
              title: L10n.text("热门剧集"),
              trailing: "\(TVFormatters.count(tvs.count)) 部",
              cards: tvs
            )
          }

          if !doubanShowing.isEmpty {
            posterRail(
              title: L10n.text("豆瓣热映"),
              trailing: L10n.text("正在热映"),
              cards: doubanShowing
            )
          }

          if !doubanTop250.isEmpty {
            posterRail(
              title: L10n.text("豆瓣 Top250"),
              trailing: L10n.text("高分经典"),
              cards: doubanTop250
            )
          }

          if !hotMusic.isEmpty {
            TVFocusLiftSection { lifted in
              TVSectionHeader(
                title: L10n.text("热门音乐"), trailingText: L10n.text("豆瓣新碟"), isLifted: lifted)
            } content: {
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 28) {
                  ForEach(hotMusic.prefix(16)) { album in
                    TVSquareCardView(
                      title: album.title,
                      subtitle: [album.artist, album.year].compactMap { $0 }.filter { !$0.isEmpty }
                        .joined(separator: " · "),
                      imageURL: album.coverURL,
                      size: 240,
                      onFocusChanged: { focused in
                        if focused {
                          focusedBackdropURL = album.coverURL
                        }
                      }
                    ) {
                      onOpenMusicTab()
                    }
                  }
                  TVMoreActionCard(
                    title: L10n.text("音乐厅"),
                    subtitle: L10n.text("查看全部榜单"),
                    icon: "music.note.list",
                    width: 220,
                    height: 240
                  ) {
                    onOpenMusicTab()
                  }
                }
                .padding(.horizontal, 84)
                .padding(.vertical, 24)
              }
            }
          }
        }
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
    .task(id: session.activeAccount?.id) {
      await loadData()
    }
  }

  private func heroStage(_ card: TVMediaCard) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Spacer(minLength: 230)

      HStack(alignment: .bottom, spacing: 40) {
        VStack(alignment: .leading, spacing: 16) {
          let heroScore = TVFormatters.rating(card.rating)
          let heroYear = card.year?.trimmingCharacters(in: .whitespacesAndNewlines)
          let heroType = card.itemType?.trimmingCharacters(in: .whitespacesAndNewlines)
          let hasScore = heroScore != nil
          let hasYear = !(heroYear ?? "").isEmpty

          HStack(spacing: 14) {
            if let score = heroScore {
              HStack(spacing: 5) {
                Image(systemName: "star.fill")
                  .font(.system(size: 16, weight: .bold))
                  .foregroundStyle(Color(hex: 0xFFD98A))
                Text(score)
                  .font(.system(size: 19, weight: .bold))
                  .foregroundStyle(.white)
                  .monospacedDigit()
              }
            }
            if let y = heroYear, !y.isEmpty {
              if hasScore { metaDivider }
              Text(y)
            }
            if let type = heroType, !type.isEmpty {
              if hasScore || hasYear { metaDivider }
              Text(type)
            }
          }
          .font(.system(size: 19, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.78))

          Text(card.title)
            .font(.system(size: 64, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .shadow(color: .black.opacity(0.45), radius: 18, y: 6)

          if let overview = card.overview, !overview.isEmpty {
            Text(overview)
              .font(.system(size: 21, weight: .regular))
              .foregroundStyle(Color.white.opacity(0.78))
              .lineSpacing(5)
              .lineLimit(2)
              .frame(maxWidth: 780, alignment: .leading)
          }

          HStack(spacing: 18) {
            Button {
              onOpenDetail(card)
            } label: {
              Label(L10n.text("查看详情与订阅"), systemImage: "sparkles")
            }
            .buttonStyle(
              TVPillButtonStyle(variant: .primary, horizontalPadding: 34, verticalPadding: 15))

            if heroItems.count > 1 {
              Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                  focusedHeroCard = nil
                  heroIndex = (heroIndex + 1) % heroItems.count
                  focusedBackdropURL = nil
                }
              } label: {
                Label(L10n.text("换一部推荐"), systemImage: "chevron.right")
              }
              .buttonStyle(
                TVPillButtonStyle(variant: .glass, horizontalPadding: 26, verticalPadding: 15))
            }
          }
          .padding(.top, 10)
        }

        Spacer()

        if heroItems.count > 1 && focusedHeroCard == nil {
          HStack(spacing: 8) {
            ForEach(0..<heroItems.count, id: \.self) { idx in
              Capsule()
                .fill(idx == heroIndex ? Color.white : Color.white.opacity(0.28))
                .frame(width: idx == heroIndex ? 28 : 8, height: 6)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: heroIndex)
            }
          }
          .padding(.bottom, 14)
        }
      }
      .padding(.horizontal, 84)
      .padding(.bottom, 24)
    }
    .frame(minHeight: 600, alignment: .bottomLeading)
  }

  private var metaDivider: some View {
    Text("·")
      .foregroundStyle(Color.white.opacity(0.38))
  }

  private var skeletonHero: some View {
    VStack(alignment: .leading, spacing: 18) {
      Spacer(minLength: 360)
      HStack(spacing: 14) {
        ProgressView().tint(.white)
        Text(L10n.text("正在获取影视与音乐推荐…"))
          .font(.system(size: 26, weight: .semibold))
          .foregroundStyle(Color.white.opacity(0.76))
      }
    }
    .padding(.horizontal, 84)
    .frame(minHeight: 540, alignment: .bottomLeading)
  }

  private func posterRail(title: String, trailing: String?, cards: [TVMediaCard]) -> some View {
    TVFocusLiftSection { lifted in
      TVSectionHeader(title: title, trailingText: trailing, isLifted: lifted)
    } content: {
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 30) {
          ForEach(cards) { card in
            TVPosterCardView(
              card: card,
              width: 236,
              onFocusChanged: { focused in
                if focused {
                  focusedHeroCard = card
                  focusedBackdropURL = card.backdropURL ?? card.posterURL
                }
              }
            ) {
              onOpenDetail(card)
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 24)
      }
    }
  }

  /// 并发拉取多源发现榜单，任一榜单失败不影响其余推荐展示。
  private func loadData() async {
    guard let api = TVMediaAPI.current() else { return }
    if trending.isEmpty && movies.isEmpty && tvs.isEmpty {
      isLoading = true
    }
    errorMessage = nil
    defer { isLoading = false }

    async let trendingTask = (try? api.fetchDiscoverTrending(page: 1)) ?? []
    async let moviesTask = (try? api.fetchDiscoverMovies(page: 1)) ?? []
    async let tvsTask = (try? api.fetchDiscoverTVs(page: 1)) ?? []
    async let showingTask = (try? api.fetchDoubanShowing(page: 1)) ?? []
    async let top250Task = (try? api.fetchDoubanTop250(page: 1)) ?? []
    async let musicTask = (try? api.fetchMusicExplore(feed: "douban")) ?? []

    let (tr, mv, tv, sh, top, mu) = await (
      trendingTask, moviesTask, tvsTask, showingTask, top250Task, musicTask
    )
    guard !Task.isCancelled else { return }
    trending = tr
    movies = mv
    tvs = tv
    doubanShowing = sh
    doubanTop250 = top
    hotMusic = mu
    TVSearchSuggestionIndex.shared.ingest(
      cards: tr + mv + tv + sh + top, tier: .discovery)
    if tr.isEmpty && mv.isEmpty && tv.isEmpty && sh.isEmpty && top.isEmpty && mu.isEmpty {
      errorMessage = "当前未能获取到推荐榜单，请检查网络连接或后端状态。"
    }
  }
}
