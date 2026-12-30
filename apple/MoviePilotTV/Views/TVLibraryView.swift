import MoviePilotCore
import SwiftUI

/// 媒体库浏览页：动态氛围柔焦背景 + 单行无嵌套边框 Liquid Glass 筛选条 + 6 列无边框海报墙。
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
  @State private var nextOffset: Int?
  @State private var currentOffset = 0
  @State private var requestID = UUID()
  @State private var focusedBackdropURL: String?
  @State private var isLoading: Bool = true
  @State private var isLoadingMore: Bool = false
  @State private var loadMoreFailed: Bool = false
  @State private var errorMessage: String?
  @State private var viewportHeight: CGFloat = 0

  /// 6 列海报墙每次加载 4 行（24 条），滚至底部或首屏未满时自动续载下一页。
  private let pageSize = 24
  private static let scrollCoordinateSpace = "tv-library-scroll-space"

  private let columns = Array(
    repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: 6)

  var body: some View {
    ZStack {
      // 柔和动态氛围背景，聚焦海报时色彩自然随海报律动
      TVCinematicBackdrop(
        imageURL: focusedBackdropURL ?? items.first?.backdropURL ?? items.first?.posterURL,
        blurRadius: 48,
        dimAmount: 0.48,
        bottomFeatherStart: 0.14
      )

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 34) {
          // 顶部一体化 Liquid Glass 筛选条
          HStack(spacing: 16) {
            if servers.count > 1 {
              Menu {
                ForEach(servers) { srv in
                  Button(TVMediaAPI.displayServer(srv.name)) {
                    selectedServer = srv.name
                    selectedLibrary = nil
                    Task { await loadLibrariesAndFirstPage() }
                  }
                }
              } label: {
                Label(
                  selectedServer.isEmpty ? "服务器" : TVMediaAPI.displayServer(selectedServer),
                  systemImage: selectedServer == LocalPlaybackOutbox.server
                    ? "folder.fill" : "server.rack"
                )
              }
              .buttonStyle(
                TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10))
            } else if !selectedServer.isEmpty {
              HStack(spacing: 8) {
                Circle()
                  .fill(Color(hex: 0x75E6A3))
                  .frame(width: 8, height: 8)
                Text(TVMediaAPI.displayServer(selectedServer))
                  .font(.system(size: 18, weight: .semibold))
                  .foregroundStyle(Color.white.opacity(0.86))
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 10)
              .tvLiquidGlass(
                cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.18, shadowOpacity: 0.2)
            }

            if !libraries.isEmpty {
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                  ForEach(libraries) { lib in
                    Button(lib.displayName) {
                      selectedLibrary = lib
                      Task { await loadPage(reset: true) }
                    }
                    .buttonStyle(
                      TVTabItemButtonStyle(
                        isSelected: selectedLibrary?.id == lib.id,
                        horizontalPadding: 20,
                        verticalPadding: 9
                      )
                    )
                  }
                }
                .padding(5)
              }
              .tvLiquidGlass(
                cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26
              )
              .frame(maxWidth: .infinity, alignment: .leading)
            } else {
              Spacer()
            }

            // 右侧状态与排序玻璃条
            HStack(spacing: 4) {
              Button {
                let all = MediaServerPlayedFilter.allCases
                let nextIdx = ((all.firstIndex(of: selectedPlayed) ?? 0) + 1) % all.count
                selectedPlayed = all[nextIdx]
                Task { await loadPage(reset: true) }
              } label: {
                Text("状态 · \(selectedPlayed.title)")
              }
              .buttonStyle(
                TVTabItemButtonStyle(
                  isSelected: selectedPlayed != .all, horizontalPadding: 18, verticalPadding: 9))

              Button {
                let all = MediaServerBrowseSort.allCases
                let nextIdx = ((all.firstIndex(of: selectedSort) ?? 0) + 1) % all.count
                selectedSort = all[nextIdx]
                Task { await loadPage(reset: true) }
              } label: {
                Text("排序 · \(selectedSort.title)")
              }
              .buttonStyle(
                TVTabItemButtonStyle(isSelected: false, horizontalPadding: 18, verticalPadding: 9))
            }
            .padding(5)
            .tvLiquidGlass(
              cornerRadius: 999, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.26)

            Text("\(TVFormatters.count(totalCount)) 项")
              .font(.system(size: 18, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.54))
              .monospacedDigit()
          }

          if isLoading && items.isEmpty {
            VStack(spacing: 16) {
              ProgressView().tint(.white)
              Text("正在加载媒体库…")
                .font(.system(size: 22))
                .foregroundStyle(Color.white.opacity(0.68))
            }
            .frame(maxWidth: .infinity, minHeight: 460)
          } else if let errorMessage, items.isEmpty {
            TVEmptyStateView(
              icon: "externaldrive.badge.xmark",
              title: "媒体库加载失败",
              message: errorMessage,
              actionTitle: "重试"
            ) {
              Task { await loadLibrariesAndFirstPage() }
            }
          } else if items.isEmpty && nextOffset == nil && currentOffset == 0 {
            TVEmptyStateView(
              icon: "film.stack",
              title: "当前筛选下暂无内容",
              message: "尝试切换分库或将观看状态改回「全部」。"
            )
          } else {
            LazyVGrid(columns: columns, spacing: 38) {
              ForEach(Array(items.enumerated()), id: \.element.id) { index, card in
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
                .onAppear {
                  if nextOffset != nil, !isLoading, !isLoadingMore, !loadMoreFailed,
                    index >= max(items.count - 12, 0)
                  {
                    Task { await loadPage(reset: false) }
                  }
                }
              }
            }
            .padding(.top, 8)

            if isLoadingMore {
              HStack {
                Spacer()
                ProgressView().tint(.white)
                Spacer()
              }
              .padding(.vertical, 24)
            } else if loadMoreFailed && nextOffset != nil {
              HStack {
                Spacer()
                Button("加载失败，重试下一页") { Task { await loadPage(reset: false) } }
                  .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 12))
                Spacer()
              }
              .padding(.vertical, 16)
            }
          }
        }
        .padding(.horizontal, 84)
        .padding(.top, 178)
        .padding(.bottom, 100)
        .background(alignment: .bottom) { tvLibraryPaginationTrigger }
      }
      .coordinateSpace(name: Self.scrollCoordinateSpace)
      .onGeometryChange(for: CGFloat.self) { geometry in
        geometry.size.height
      } action: { height in
        viewportHeight = height
      }
      .ignoresSafeArea(edges: .top)
    }
    .task(id: session.activeAccount?.id) {
      await bootstrap()
    }
    .onChange(of: initialLibrary?.id) { _, _ in
      if let initialLibrary {
        if let targetServer = initialLibrary.server, !targetServer.isEmpty,
          targetServer != selectedServer
        {
          selectedServer = targetServer
          selectedLibrary = initialLibrary
          Task { await loadLibrariesAndFirstPage() }
        } else {
          selectedLibrary = initialLibrary
          Task { await loadPage(reset: true) }
        }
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
      if let initialLibrary,
        let matched = libs.first(where: { $0.libraryID == initialLibrary.libraryID })
      {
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

  /// 使用服务端原始偏移续页，切换分库或筛选时忽略旧请求的结果。
  private func loadPage(reset: Bool, offset: Int? = nil) async {
    guard let api = TVMediaAPI.current(), !selectedServer.isEmpty else { return }
    let start: Int
    if reset {
      requestID = UUID()
      start = 0
      currentOffset = 0
      nextOffset = nil
      isLoading = true
      isLoadingMore = false
      loadMoreFailed = false
      errorMessage = nil
    } else {
      guard !isLoading, !isLoadingMore, let target = offset ?? nextOffset else { return }
      start = target
      isLoadingMore = true
      loadMoreFailed = false
    }
    let id = requestID
    let server = selectedServer
    let library = selectedLibrary
    let sort = selectedSort
    let played = selectedPlayed
    defer {
      if requestID == id {
        isLoading = false
        isLoadingMore = false
      }
    }
    do {
      let res = try await api.browseMediaServer(
        server: server,
        libraryID: library?.libraryID,
        itemType: MediaServerItemKind.libraryBrowseItemType(for: library?.type),
        sort: sort,
        played: played,
        startIndex: start,
        limit: pageSize
      )
      guard !Task.isCancelled, requestID == id, selectedServer == server,
        selectedLibrary?.id == library?.id, selectedSort == sort, selectedPlayed == played
      else { return }
      if reset { items = [] }
      var seen = Set(items.map(\.id))
      items.append(contentsOf: res.items.filter { seen.insert($0.id).inserted })
      currentOffset = start
      nextOffset = res.nextOffset
      totalCount = res.total
    } catch {
      if requestID == id, !Task.isCancelled {
        if reset {
          errorMessage = error.localizedDescription
        } else {
          loadMoreFailed = true
        }
      }
    }
  }

  /// 检测海报墙底部是否仍在视口内，确保大屏首屏未满或滚动到底部时自动加载下一页。
  @ViewBuilder
  private var tvLibraryPaginationTrigger: some View {
    if let next = nextOffset, !isLoading, !isLoadingMore, !loadMoreFailed, !items.isEmpty {
      let height = viewportHeight
      Color.clear
        .frame(height: 1)
        .accessibilityHidden(true)
        .onGeometryChange(for: Bool.self) { geometry in
          let bottom = geometry.frame(in: .named(Self.scrollCoordinateSpace)).maxY
          return height > 0 && bottom >= 0 && bottom <= height + 320
        } action: { reachedEnd in
          if reachedEnd {
            Task { await loadPage(reset: false) }
          }
        }
        .id("\(requestID.uuidString)-\(next)")
    }
  }
}
