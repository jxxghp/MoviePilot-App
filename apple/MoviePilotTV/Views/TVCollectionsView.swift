import SwiftUI

/// 片库二级页：系列合集 / 全部收藏（由片库中枢推入，支持遥控器返回键无缝退回片库首页）。
struct TVCollectionsView: View {
  enum Mode: Equatable, Sendable {
    case collections
    case favorites
  }

  var initialMode: Mode = .collections
  var server: String = ""
  var onBack: (() -> Void)? = nil
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager

  @State private var activeServer: String = ""
  @State private var collections: [TVMediaCard] = []
  @State private var favorites: [TVMediaCard] = []
  @State private var selectedFilter: String = "全部"
  @State private var focusedBackdropURL: String?
  @State private var isLoading = true
  @State private var errorMessage: String?

  private let filters = ["全部", "电影", "剧集", "音乐"]
  private let posterColumns = Array(
    repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 6)
  private let wideColumns = Array(
    repeating: GridItem(.flexible(), spacing: 30, alignment: .top), count: 4)

  private var filteredFavorites: [TVMediaCard] {
    switch selectedFilter {
    case "电影":
      favorites.filter {
        ($0.itemType ?? "").lowercased().contains("movie") || ($0.itemType ?? "").contains("电影")
      }
    case "剧集":
      favorites.filter {
        let t = ($0.itemType ?? "").lowercased()
        return t.contains("series") || t.contains("tv") || t.contains("episode") || t.contains("剧")
      }
    case "音乐":
      favorites.filter { $0.isMusic }
    default:
      favorites
    }
  }

  var body: some View {
    ZStack {
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL
          ?? (initialMode == .collections
            ? collections.first?.backdropURL : favorites.first?.backdropURL)
            ?? favorites.first?.posterURL,
        blurRadius: 48,
        dimAmount: 0.48,
        bottomFeatherStart: 0.14
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 36) {
          // 顶部遥控器返回与筛选条
          HStack(spacing: 18) {
            if let onBack {
              Button(action: onBack) {
                Label("片库", systemImage: "chevron.left")
              }
              .buttonStyle(
                TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))
            }

            Text(initialMode == .collections ? "系列合集" : "我的收藏")
              .font(.system(size: 36, weight: .bold))
              .foregroundStyle(.white)

            if !activeServer.isEmpty {
              HStack(spacing: 7) {
                Circle()
                  .fill(Color(hex: 0x75E6A3))
                  .frame(width: 8, height: 8)
                Text(TVMediaAPI.displayServer(activeServer))
                  .font(.system(size: 18, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.84))
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 9)
              .tvLiquidGlass(
                cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.18, shadowOpacity: 0.2)
            }

            Spacer()

            if initialMode == .favorites {
              HStack(spacing: 4) {
                ForEach(filters, id: \.self) { f in
                  Button(f) { selectedFilter = f }
                    .buttonStyle(
                      TVTabItemButtonStyle(
                        isSelected: selectedFilter == f,
                        horizontalPadding: 20,
                        verticalPadding: 9
                      )
                    )
                }
              }
              .padding(5)
              .tvLiquidGlass(
                cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)
            }

            let countValue =
              initialMode == .collections ? collections.count : filteredFavorites.count
            Text("\(TVFormatters.count(countValue)) 项")
              .font(.system(size: 18, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.54))
              .monospacedDigit()
          }
          .padding(.horizontal, 84)

          if isLoading && collections.isEmpty && favorites.isEmpty {
            HStack(spacing: 14) {
              ProgressView().tint(.white)
              Text(initialMode == .collections ? "正在加载系列合集…" : "正在加载我的收藏…")
                .font(.system(size: 22))
                .foregroundStyle(Color.white.opacity(0.68))
            }
            .frame(maxWidth: .infinity, minHeight: 420)
          } else if let errorMessage, collections.isEmpty && favorites.isEmpty {
            TVEmptyStateView(
              icon: "heart.slash",
              title: "加载失败",
              message: errorMessage,
              actionTitle: "重试"
            ) {
              Task { await loadData() }
            }
          } else if initialMode == .collections {
            if collections.isEmpty {
              TVEmptyStateView(
                icon: "square.stack.3d.up",
                title: "当前服务器暂无系列合集",
                message: "在 Emby、Jellyfin 或 Plex 中创建的系列合集会集中展示在这里。"
              )
            } else {
              LazyVGrid(columns: wideColumns, spacing: 36) {
                ForEach(collections) { col in
                  TVWideCardView(
                    title: col.title,
                    subtitle: col.subtitle ?? "系列合集",
                    imageURL: col.backdropURL ?? col.posterURL,
                    width: 410,
                    fallbackIcon: "square.stack.3d.up",
                    onFocusChanged: { focused in
                      if focused {
                        focusedBackdropURL = col.backdropURL ?? col.posterURL
                      }
                    }
                  ) {
                    onOpenDetail(col)
                  }
                }
              }
              .padding(.horizontal, 84)
            }
          } else {
            if filteredFavorites.isEmpty {
              TVEmptyStateView(
                icon: "heart",
                title: "暂无\(selectedFilter == "全部" ? "" : selectedFilter)收藏",
                message: "在电影、剧集或专辑详情页点击收藏按钮，即可在此快速重温。"
              )
            } else {
              LazyVGrid(columns: posterColumns, spacing: 38) {
                ForEach(filteredFavorites) { card in
                  if card.isMusic {
                    TVSquareCardView(
                      title: card.title,
                      subtitle: card.subtitle ?? card.year,
                      imageURL: card.posterURL ?? card.backdropURL,
                      size: 262,
                      onFocusChanged: { focused in
                        if focused {
                          focusedBackdropURL = card.backdropURL ?? card.posterURL
                        }
                      }
                    ) {
                      onOpenDetail(card)
                    }
                  } else {
                    TVPosterCardView(
                      card: card,
                      width: 262,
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
              }
              .padding(.horizontal, 84)
            }
          }
        }
        .padding(.top, onBack != nil ? 64 : 178)
        .padding(.bottom, 100)
      }
      .ignoresSafeArea(edges: .top)
    }
    .onExitCommand {
      onBack?()
    }
    .task(
      id: "\(session.activeAccount?.id.uuidString ?? "")-\(server)-\(initialMode == .collections)"
    ) {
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
      let resolvedServer: String
      if !server.isEmpty {
        resolvedServer = server
      } else {
        let clients = try await api.fetchMediaServerClients()
        resolvedServer = clients.first?.name ?? ""
      }
      activeServer = resolvedServer
      guard !resolvedServer.isEmpty else { return }
      if initialMode == .collections {
        let boxRes = try? await api.browseMediaServer(
          server: resolvedServer, itemType: "BoxSet", limit: 60)
        collections = boxRes?.items ?? []
      } else {
        favorites = (try? await api.fetchFavorites(server: resolvedServer)) ?? []
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
