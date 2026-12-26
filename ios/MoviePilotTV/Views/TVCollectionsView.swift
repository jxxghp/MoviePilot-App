import SwiftUI

/// 合集与收藏页：上方 16:9 系列合集横幅，下方按类型筛选的个人收藏海报网格。
struct TVCollectionsView: View {
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager

  @State private var activeServer: String = ""
  @State private var collections: [TVMediaCard] = []
  @State private var favorites: [TVMediaCard] = []
  @State private var selectedFilter: String = "全部"
  @State private var isLoading = true
  @State private var errorMessage: String?

  private let filters = ["全部", "电影", "剧集", "音乐"]
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 6)

  private var filteredFavorites: [TVMediaCard] {
    switch selectedFilter {
    case "电影": favorites.filter { ($0.itemType ?? "").lowercased().contains("movie") || ($0.itemType ?? "").contains("电影") }
    case "剧集": favorites.filter {
      let t = ($0.itemType ?? "").lowercased()
      return t.contains("series") || t.contains("tv") || t.contains("episode") || t.contains("剧")
    }
    case "音乐": favorites.filter { $0.isMusic }
    default: favorites
    }
  }

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 38) {
        Text("合集与收藏")
          .font(.system(size: 40, weight: .bold))
          .foregroundStyle(.white)

        if isLoading && collections.isEmpty && favorites.isEmpty {
          HStack(spacing: 14) {
            ProgressView().tint(.white)
            Text("正在加载合集与收藏…")
              .font(.system(size: 22))
              .foregroundStyle(Color.white.opacity(0.68))
          }
          .frame(maxWidth: .infinity, minHeight: 360)
        } else if let errorMessage, collections.isEmpty && favorites.isEmpty {
          TVEmptyStateView(
            icon: "heart.slash",
            title: "加载失败",
            message: errorMessage,
            actionTitle: "重试"
          ) {
            Task { await loadData() }
          }
        } else {
          if !collections.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
              HStack {
                Text("系列合集")
                  .font(.system(size: 28, weight: .bold))
                  .foregroundStyle(.white)
                Spacer()
                Text("\(TVFormatters.count(collections.count)) 个合集")
                  .font(.system(size: 18))
                  .foregroundStyle(Color.white.opacity(0.55))
              }
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 26) {
                  ForEach(collections) { col in
                    TVWideCardView(
                      title: col.title,
                      subtitle: col.subtitle ?? "系列合集",
                      imageURL: col.backdropURL ?? col.posterURL,
                      width: 400,
                      fallbackIcon: "square.stack.3d.up"
                    ) {
                      onOpenDetail(col)
                    }
                  }
                }
                .padding(.vertical, 12)
              }
            }
          }

          VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
              Text("我的收藏")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
              Spacer()
              ForEach(filters, id: \.self) { f in
                Button(f) { selectedFilter = f }
                  .buttonStyle(
                    TVPillButtonStyle(
                      variant: selectedFilter == f ? .selected : .glass,
                      horizontalPadding: 22,
                      verticalPadding: 10
                    )
                  )
              }
            }

            if filteredFavorites.isEmpty {
              TVEmptyStateView(
                icon: "heart",
                title: "暂无\(selectedFilter == "全部" ? "" : selectedFilter)收藏",
                message: "在电影或剧集详情页点击收藏按钮，即可在此快速重温。"
              )
            } else {
              LazyVGrid(columns: columns, spacing: 30) {
                ForEach(filteredFavorites) { card in
                  TVPosterCardView(card: card, width: 268) {
                    onOpenDetail(card)
                  }
                }
              }
            }
          }
        }
      }
      .padding(.horizontal, 80)
      .padding(.top, 130)
      .padding(.bottom, 96)
    }
    .task(id: session.activeAccount?.id) {
      await loadData()
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotFavoritesDidChange)) { _ in
      Task { await loadData() }
    }
  }

  private func loadData() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    do {
      let clients = try await api.fetchMediaServerClients()
      let srv = clients.first?.name ?? ""
      activeServer = srv
      guard !srv.isEmpty else { return }
      async let boxSetsTask = (try? api.browseMediaServer(server: srv, itemType: "BoxSet", limit: 30))
      async let favsTask = (try? api.fetchFavorites(server: srv)) ?? []
      let (boxRes, favs) = await (boxSetsTask, favsTask)
      collections = boxRes?.items ?? []
      favorites = favs
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
