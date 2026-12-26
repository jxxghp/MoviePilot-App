import MoviePilotCore
import SwiftUI

/// 媒体库浏览页：服务器/分库切换、观看状态筛选、排序循环与 6 列海报网格（支持无限续页）。
struct TVLibraryView: View {
  let initialLibrary: TVMediaLibrary?
  let onOpenDetail: (TVMediaCard) -> Void

  @EnvironmentObject private var session: TVSessionManager

  @State private var servers: [TVMediaServerClient] = []
  @State private var selectedServer: String = ""
  @State private var libraries: [TVMediaLibrary] = []
  @State private var selectedLibrary: TVMediaLibrary?
  @State private var selectedSort: MediaServerBrowseSort = .dateCreated
  @State private var selectedPlayed: MediaServerPlayedFilter = .all

  @State private var items: [TVMediaCard] = []
  @State private var totalCount: Int = 0
  @State private var hasMore: Bool = false
  @State private var isLoading: Bool = true
  @State private var isLoadingMore: Bool = false
  @State private var errorMessage: String?

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 6)

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 28) {
        // 顶部紧凑筛选条
        HStack(spacing: 14) {
          if servers.count > 1 {
            Menu {
              ForEach(servers) { srv in
                Button(srv.name) {
                  selectedServer = srv.name
                  selectedLibrary = nil
                  Task { await loadLibrariesAndFirstPage() }
                }
              }
            } label: {
              Label(selectedServer.isEmpty ? "服务器" : selectedServer, systemImage: "server.rack")
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 22, verticalPadding: 11))
          } else if !selectedServer.isEmpty {
            TVBadge(text: selectedServer, systemImage: "externaldrive.connected.to.line.below", tone: .success)
          }

          ForEach(libraries) { lib in
            Button {
              selectedLibrary = lib
              Task { await loadPage(reset: true) }
            } label: {
              Text(lib.displayName)
            }
            .buttonStyle(
              TVPillButtonStyle(
                variant: selectedLibrary?.id == lib.id ? .selected : .glass,
                horizontalPadding: 22,
                verticalPadding: 11
              )
            )
          }

          Spacer()

          // 观看状态切换
          Button {
            let all = MediaServerPlayedFilter.allCases
            let nextIdx = ((all.firstIndex(of: selectedPlayed) ?? 0) + 1) % all.count
            selectedPlayed = all[nextIdx]
            Task { await loadPage(reset: true) }
          } label: {
            Text("状态：\(selectedPlayed.title)")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 11))

          // 排序循环
          Button {
            let all = MediaServerBrowseSort.allCases
            let nextIdx = ((all.firstIndex(of: selectedSort) ?? 0) + 1) % all.count
            selectedSort = all[nextIdx]
            Task { await loadPage(reset: true) }
          } label: {
            Text("排序：\(selectedSort.title)")
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 11))

          Text("\(TVFormatters.count(totalCount)) 项")
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.60))
            .monospacedDigit()
        }

        if isLoading && items.isEmpty {
          VStack(spacing: 16) {
            ProgressView().tint(.white)
            Text("正在加载媒体库…")
              .font(.system(size: 22))
              .foregroundStyle(Color.white.opacity(0.68))
          }
          .frame(maxWidth: .infinity, minHeight: 420)
        } else if let errorMessage, items.isEmpty {
          TVEmptyStateView(
            icon: "externaldrive.badge.xmark",
            title: "媒体库加载失败",
            message: errorMessage,
            actionTitle: "重试"
          ) {
            Task { await loadLibrariesAndFirstPage() }
          }
        } else if items.isEmpty {
          TVEmptyStateView(
            icon: "film.stack",
            title: "当前筛选下暂无内容",
            message: "尝试切换分库或将观看状态改回「全部」。"
          )
        } else {
          LazyVGrid(columns: columns, spacing: 30) {
            ForEach(items) { card in
              TVPosterCardView(card: card, width: 268) {
                onOpenDetail(card)
              }
              .onAppear {
                if card.id == items.last?.id, hasMore, !isLoadingMore {
                  Task { await loadPage(reset: false) }
                }
              }
            }
          }

          if isLoadingMore {
            HStack {
              Spacer()
              ProgressView().tint(.white)
              Spacer()
            }
            .padding(.vertical, 24)
          }
        }
      }
      .padding(.horizontal, 80)
      .padding(.top, 130)
      .padding(.bottom, 96)
    }
    .task(id: session.activeAccount?.id) {
      await bootstrap()
    }
    .onChange(of: initialLibrary?.id) { _, _ in
      if let initialLibrary {
        selectedLibrary = initialLibrary
        Task { await loadPage(reset: true) }
      }
    }
  }

  private func bootstrap() async {
    guard let api = TVMediaAPI.current() else { return }
    isLoading = true
    errorMessage = nil
    do {
      let clients = try await api.fetchMediaServerClients()
      servers = clients
      if selectedServer.isEmpty {
        selectedServer = initialLibrary?.server ?? clients.first?.name ?? ""
      }
      await loadLibrariesAndFirstPage()
    } catch {
      errorMessage = error.localizedDescription
      isLoading = false
    }
  }

  private func loadLibrariesAndFirstPage() async {
    guard let api = TVMediaAPI.current(), !selectedServer.isEmpty else {
      isLoading = false
      return
    }
    do {
      let libs = try await api.fetchLibraries(server: selectedServer)
      libraries = libs
      if let initialLibrary, let matched = libs.first(where: { $0.libraryID == initialLibrary.libraryID }) {
        selectedLibrary = matched
      } else if selectedLibrary == nil {
        selectedLibrary = libs.first
      }
      await loadPage(reset: true)
    } catch {
      errorMessage = error.localizedDescription
      isLoading = false
    }
  }

  private func loadPage(reset: Bool) async {
    guard let api = TVMediaAPI.current(), !selectedServer.isEmpty else { return }
    if reset {
      isLoading = true
      errorMessage = nil
    } else {
      isLoadingMore = true
    }
    defer {
      isLoading = false
      isLoadingMore = false
    }
    do {
      let start = reset ? 0 : items.count
      let itemType = MediaServerItemKind.libraryBrowseItemType(for: selectedLibrary?.type)
      let res = try await api.browseMediaServer(
        server: selectedServer,
        libraryID: selectedLibrary?.libraryID,
        itemType: itemType,
        sort: selectedSort,
        played: selectedPlayed,
        startIndex: start,
        limit: 42
      )
      if reset {
        items = res.items
      } else {
        let seen = Set(items.map(\.id))
        items.append(contentsOf: res.items.filter { !seen.contains($0.id) })
      }
      totalCount = res.total
      hasMore = res.hasMore
    } catch {
      if reset { errorMessage = error.localizedDescription }
    }
  }
}
