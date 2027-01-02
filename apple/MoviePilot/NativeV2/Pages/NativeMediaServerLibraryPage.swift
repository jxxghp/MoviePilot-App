import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 媒体服务器客户端简要信息（对应 `GET /api/v1/mediaserver/clients`）。
private struct MediaServerClientSummary: Decodable, Identifiable, Hashable, Sendable {
  let name: String
  let type: String?

  var id: String { name }
}

/// 媒体服务器媒体库摘要（对应 `GET /api/v1/mediaserver/library`）。
private struct MediaServerLibrarySummary: Decodable, Identifiable, Hashable, Sendable {
  let idScalar: MediaServerFlexibleScalar?
  let itemIDScalar: MediaServerFlexibleScalar?
  let name: String?
  let type: String?
  let itemCount: Int?
  let link: String?
  let serverID: String?
  let serverType: String?

  private enum CodingKeys: String, CodingKey {
    case name, type, link
    case idScalar = "id"
    case itemIDScalar = "item_id"
    case itemCount = "item_count"
    case serverID = "server_id"
    case serverType = "server_type"
  }

  var libraryID: String { itemIDScalar?.value ?? idScalar?.value ?? "" }
  var displayName: String { name?.isEmpty == false ? name! : "媒体库" }
  var id: String { "\(libraryID):\(displayName)" }
}

/// 媒体库排序、风格、年份及观看状态的本机偏好。
private struct NativeMediaLibraryPreferences: Codable {
  var sort: MediaServerBrowseSort = .dateCreated
  var order: String = "desc"
  var genre: String = ""
  var year: Int?
  var played: MediaServerPlayedFilter = .all

  /// 只使用实例和账号的稳定标识，应用重启后仍使用同一个分库记录。
  static func key(scope: NativeSessionScope, server: String, library: String?) -> String {
    let parts = [scope.instanceID.uuidString, String(scope.userID), server, library ?? ""]
    let encoded = parts.map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
    return "moviepilot.media-library.preferences.v1.\(encoded)"
  }

  /// 在同一账号下保存当前服务器的上次分库，供切换服务器时恢复。
  static func lastLibraryKey(scope: NativeSessionScope, server: String) -> String {
    key(scope: scope, server: server, library: nil) + ".last-library"
  }

  /// 使用本地化展示名，保留请求和历史所需的服务器标识。
  static func displayServer(_ server: String, local: String) -> String {
    server == LocalPlaybackOutbox.server ? local : server
  }

  /// 读取分库偏好，坏记录回退到默认排序和筛选。
  static func restore(key: String) -> Self {
    guard
      let data = UserDefaults.standard.data(forKey: key),
      var value = try? JSONDecoder().decode(Self.self, from: data)
    else { return Self() }
    if value.order != "asc" && value.order != "desc" { value.order = value.sort.defaultOrder }
    return value
  }

  /// 保存用户选择，搜索词始终只保留在当前页面。
  func save(key: String) {
    if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: key) }
  }
}

/// 原生媒体服务器浏览页：与探索页视觉语言一致，支持多服务器/媒体库切换、关键词搜索、排序、风格/年份/观看状态筛选及分页网格。
@MainActor
struct NativeMediaServerLibraryPage: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession
  let initialServer: String
  let initialServerType: String?
  let initialLibraryID: String?
  let initialLibraryName: String
  let initialLibraryType: String?
  let externalLink: String?
  let serverID: String?

  @State private var activeServer: String
  @State private var activeServerType: String?
  @State private var activeLibraryID: String?
  @State private var activeLibraryName: String
  @State private var activeLibraryType: String?

  @State private var servers: [MediaServerClientSummary] = []
  @State private var libraryListRequestID = UUID()
  @State private var serverSwitchID = UUID()
  @State private var libraries: [MediaServerLibrarySummary] = []
  @State private var filterOptions = MediaServerFilterOptionsDTO()

  @State private var preferences: NativeMediaLibraryPreferences
  @Namespace private var detailZoomNamespace
  @State private var searchText: String = ""
  @State private var committedSearch: String = ""

  @State private var items: [MediaServerBrowseItemDTO] = []
  @State private var totalCount: Int = 0
  @State private var nextStartIndex = 0
  @State private var firstStartIndex = 0
  @State private var hasMore: Bool = false
  @State private var isLoading: Bool = true
  @State private var isLoadingMore: Bool = false
  @State private var loadFailed: Bool = false
  @State private var queryGeneration = UUID()
  @State private var refreshTask: Task<Void, Never>?
  @State private var searchDebounceTask: Task<Void, Never>?
  @State private var indexEntries: [MediaServerBrowseIndexEntry] = []
  @State private var indexSnapshot: IndexRequest?
  @State private var jumpTask: Task<Void, Never>?
  @State private var scrollTarget: ScrollTarget?
  @State private var selectedLetter: String?
  @State private var indexStatus: String?
  @State private var containerWidth: CGFloat = 0
  @State private var favoriteKeys: Set<String> = []
  @State private var pendingDeleteItem: MediaServerBrowseItemDTO?
  @State private var busyActionItemID: String?
  @State private var feedbackMessage: (text: String, isError: Bool)?
  @State private var feedbackDismissTask: Task<Void, Never>?
  @State private var viewportHeight: CGFloat = 0
  @State private var loadMoreFailed = false

  private static let scrollCoordinateSpace = "native-mediaserver-library-scroll-space"

  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.locale) private var locale
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  /// 合理控制单页条数以加快首屏响应，视口未满或滚至底部时自动续载下一页。
  private let pageSize = 20

  /// 本地索引直接对齐网格首行，向前补页和其他服务器仍按卡片定位。
  private enum ScrollTarget: Hashable {
    case grid
    case item(String)
  }

  /// 按浏览条件隔离索引任务，搜索、风格及排序变化自动取消旧请求。
  private struct IndexRequest: Equatable {
    var params: [URLQueryItem]
    var enabled: Bool
    var includesMusic: Bool
  }

  private var preferenceKey: String {
    NativeMediaLibraryPreferences.key(
      scope: session.scope, server: activeServer, library: activeLibraryID)
  }

  private var indexRequest: IndexRequest {
    IndexRequest(
      params: browseQuery,
      enabled: preferences.sort == .name && (policyStore.isMusicEnabled || !isMusicLibrary),
      includesMusic: policyStore.isMusicEnabled
    )
  }

  /// 根据入口的服务器与媒体库初始化选择，并恢复同一会话中的缓存。
  init(
    session: NativeSession,
    server: String,
    serverType: String? = nil,
    libraryID: String? = nil,
    libraryName: String,
    libraryType: String? = nil,
    externalLink: String? = nil,
    serverID: String? = nil
  ) {
    self.session = session
    self.initialServer = server
    self.initialServerType = serverType
    self.initialLibraryID = libraryID
    self.initialLibraryName = libraryName
    self.initialLibraryType = libraryType
    self.externalLink = externalLink
    self.serverID = serverID
    _activeServer = State(initialValue: server)
    _activeServerType = State(initialValue: serverType)
    _activeLibraryID = State(initialValue: libraryID)
    _activeLibraryName = State(initialValue: libraryName)
    _activeLibraryType = State(initialValue: libraryType)
    _preferences = State(
      initialValue: .restore(
        key: NativeMediaLibraryPreferences.key(
          scope: session.scope, server: server, library: libraryID)
      ))
    if let cachedClients: [MediaServerClientSummary] = NativePageDataCache.shared.get(
      "mediaserver|clients", session: session)
    {
      _servers = State(initialValue: cachedClients)
    }
    if let cachedLibs: [MediaServerLibrarySummary] = NativePageDataCache.shared.get(
      "mediaserver|sync-libraries|\(server)", session: session)
    {
      _libraries = State(initialValue: cachedLibs)
    }
  }

  private var isMusicLibrary: Bool {
    let lower = (activeLibraryType ?? "").lowercased()
    return lower == "音乐" || lower == "music" || activeServerType?.lowercased() == "navidrome"
  }

  private var hasActiveFilter: Bool {
    !preferences.genre.isEmpty || preferences.year != nil || preferences.played != .all
      || !committedSearch.isEmpty
  }

  private var gridColumns: [GridItem] {
    let resolved = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let count = NativeDeviceLayout.posterGridCount(
      for: min(resolved, 1240), isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
  }

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollViewReader { proxy in
        libraryScroll
          .task(id: scrollTarget) {
            guard let target = scrollTarget else { return }
            await Task.yield()
            guard !Task.isCancelled, scrollTarget == target else { return }
            switch target {
            case .grid: proxy.scrollTo(ScrollTarget.grid, anchor: .top)
            case .item(let itemID): proxy.scrollTo(itemID, anchor: .top)
            }
            scrollTarget = nil
          }
      }
    }
    .task(id: indexRequest) {
      await loadIndex(indexRequest)
    }
    .overlay(alignment: .bottom) {
      if let indexStatus {
        Text(indexStatus)
          .font(.footnote)
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .background(.regularMaterial, in: Capsule())
          .padding(.bottom, 12)
          .allowsHitTesting(false)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotWatchStateDidChange)) { _ in
      Task { await reloadItems() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotPlaybackDidStop)) { _ in
      Task { await reloadItems() }
    }
    .navigationTitle(activeLibraryName)
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .searchable(
      text: $searchText,
      placement: .navigationBarDrawer(displayMode: .automatic),
      prompt: "搜索「\(activeLibraryName)」"
    )
    .onSubmit(of: .search) {
      searchDebounceTask?.cancel()
      committedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
      Task { await reloadItems() }
    }
    .onChange(of: policyStore.isMusicEnabled) { enabled in
      if !enabled {
        queryGeneration = UUID()
        items = []
        servers = servers.filter { $0.type?.lowercased() != "navidrome" }
        libraries = libraries.filter { policyStore.policy.allowsMediaType($0.type) }
        if isMusicLibrary { dismiss() } else { Task { await reloadItems() } }
      }
    }
    .onChange(of: searchText) { newValue in
      searchDebounceTask?.cancel()
      let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed == committedSearch { return }
      searchDebounceTask = Task {
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        committedSearch = trimmed
        await reloadItems()
      }
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          if servers.isEmpty {
            Label(displayServer(activeServer), systemImage: "checkmark")
          } else {
            ForEach(servers) { client in
              Button {
                guard client.name != activeServer else { return }
                Task { await switchServer(client) }
              } label: {
                if client.name == activeServer {
                  Label(displayServer(client.name), systemImage: "checkmark")
                } else {
                  Text(displayServer(client.name))
                }
              }
            }
          }
        } label: {
          NativeBrandIcon(
            kind: .mediaServer,
            type: resolvedActiveServerType,
            size: 22,
            cornerRadius: 5.5
          )
        }
        .accessibilityLabel(L10n.text("切换媒体服务器"))
        .accessibilityIdentifier("native-mediaserver-server-switcher")
      }
    }
    .task {
      if activeServer.isEmpty {
        await loadServersAndLibraries()
        await loadFavoriteKeys()
        return
      }
      async let metaTask: Void = loadServersAndLibraries()
      async let filtersTask: Void = loadFilters()
      async let itemsTask: Void = reloadItems()
      async let favTask: Void = loadFavoriteKeys()
      _ = await (metaTask, filtersTask, itemsTask, favTask)
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotFavoritesDidChange)) { _ in
      Task { await loadFavoriteKeys() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .moviePilotMediaServerItemDidDelete)) {
      note in
      guard let deletedID = note.userInfo?["item_id"] as? String else { return }
      let deletedServer = (note.userInfo?["server"] as? String) ?? activeServer
      removeItemLocally(server: deletedServer, itemID: deletedID)
    }
    .alert(
      L10n.text("删除媒体"),
      isPresented: Binding(
        get: { pendingDeleteItem != nil },
        set: { if !$0 { pendingDeleteItem = nil } }
      ),
      presenting: pendingDeleteItem
    ) { target in
      Button(L10n.text("取消"), role: .cancel) {
        pendingDeleteItem = nil
      }
      Button(L10n.text("确认删除"), role: .destructive) {
        pendingDeleteItem = nil
        Task { await performDelete(target) }
      }
    } message: { target in
      Text(
        String(
          format: L10n.text(
            "确定要从媒体服务器删除「%@」吗？此操作会同步删除媒体服务器中的对应条目及媒体文件，且无法恢复。"
          ), target.title)
      )
    }
    .overlay(alignment: .bottom) {
      if let feedback = feedbackMessage {
        HStack(spacing: 8) {
          Image(
            systemName: feedback.isError
              ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
          )
          .foregroundStyle(feedback.isError ? .red : .green)
          Text(feedback.text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(.primary.opacity(0.14), lineWidth: 0.6) }
        .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
        .padding(.horizontal, 16)
        .padding(.bottom, 18)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.spring(response: 0.28, dampingFraction: 0.82), value: feedbackMessage?.text)
  }

  /// 索引覆盖在滚动区右缘，保持海报网格原有尺寸。
  private var libraryScroll: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if libraries.count > 1 {
          librarySwitcherBar
        }
        filterControlsBar
        summaryHeader
        contentBody
      }
      .padding(.vertical, 12)
      .frame(maxWidth: 1240, alignment: .leading)
      .frame(maxWidth: .infinity)
      .background(alignment: .bottom) { libraryPaginationTrigger }
    }
    .coordinateSpace(name: Self.scrollCoordinateSpace)
    .onGeometryChange(for: CGFloat.self) { geometry in
      geometry.size.height
    } action: { height in
      viewportHeight = height
    }
    .nativeTrackContainerWidth($containerWidth)
    .scrollIndicators(.hidden)
    .refreshable { await refreshLibrary() }
    .onDisappear {
      refreshTask?.cancel()
      searchDebounceTask?.cancel()
      jumpTask?.cancel()
      feedbackDismissTask?.cancel()
      queryGeneration = UUID()
    }
    .modifier(NativeSoftTopScrollEdge())
    .accessibilityIdentifier("native-mediaserver-library-scroll")
    .overlay(alignment: .trailing) {
      if indexSnapshot == indexRequest, !indexEntries.isEmpty {
        NativeMediaLibraryAlphabet(
          available: Set(indexEntries.map(\.letter)), selected: selectedLetter,
          onSelect: jumpToLetter
        )
        .frame(width: 40)
        .padding(.trailing, 1)
        .onAppear {
          NativeAgentPetWindowCoordinator.shared.windowState.isLibraryIndexVisible = true
        }
        .onDisappear {
          NativeAgentPetWindowCoordinator.shared.windowState.isLibraryIndexVisible = false
        }
      }
    }
  }

  /// 同服务器多媒体库横向切换大胶囊栏，服务器切换已收拢至顶栏右上角菜单。
  private var librarySwitcherBar: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        ForEach(libraries) { lib in
          let selected = activeLibraryID == lib.libraryID && !lib.libraryID.isEmpty
          Button {
            guard activeLibraryID != lib.libraryID else { return }
            selectLibrary(lib)
            Task {
              await loadFilters()
              await reloadItems()
            }
          } label: {
            libraryTabLabel(
              title: lib.displayName,
              symbol: nil,
              isSelected: selected
            )
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-mediaserver-lib-chip-\(lib.libraryID)")
        }
      }
      .padding(.horizontal, CinematicStyle.margin)
    }
    .scrollIndicators(.hidden)
  }

  /// 探索风筛选与排序横向控制栏（排序、升降序、观看状态、风格、年份、清除）。
  private var filterControlsBar: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        Menu {
          ForEach(availableSorts) { sort in
            Button {
              if preferences.sort == sort {
                preferences.order = preferences.order == "desc" ? "asc" : "desc"
              } else {
                preferences.sort = sort
                preferences.order = sort.defaultOrder
              }
              applyPreferences()
            } label: {
              if preferences.sort == sort {
                Label(
                  "\(sort.title)（\(preferences.order == "asc" ? "升序" : "降序")）",
                  systemImage: "checkmark"
                )
              } else {
                Text(sort.title)
              }
            }
          }
        } label: {
          filterChipLabel(
            title: preferences.sort.title,
            symbol: preferences.order == "asc" ? "arrow.up" : "arrow.down",
            isActive: preferences.sort != .dateCreated || preferences.order != "desc"
          )
        }
        .accessibilityIdentifier("native-mediaserver-filter-sort")

        Menu {
          ForEach(MediaServerPlayedFilter.allCases) { state in
            Button {
              preferences.played = state
              applyPreferences()
            } label: {
              if preferences.played == state {
                Label(state.title, systemImage: "checkmark")
              } else {
                Text(state.title)
              }
            }
          }
        } label: {
          filterChipLabel(
            title: preferences.played == .all ? "状态" : preferences.played.title,
            symbol: "eye",
            isActive: preferences.played != .all
          )
        }
        .accessibilityIdentifier("native-mediaserver-filter-played")

        if !filterOptions.genres.isEmpty {
          Menu {
            Button {
              preferences.genre = ""
              applyPreferences()
            } label: {
              if preferences.genre.isEmpty {
                Label(L10n.text("全部风格"), systemImage: "checkmark")
              } else {
                Text(L10n.text("全部风格"))
              }
            }
            ForEach(filterOptions.genres, id: \.self) { genre in
              Button {
                preferences.genre = genre
                applyPreferences()
              } label: {
                if preferences.genre == genre {
                  Label(genre, systemImage: "checkmark")
                } else {
                  Text(genre)
                }
              }
            }
          } label: {
            filterChipLabel(
              title: preferences.genre.isEmpty ? "风格" : preferences.genre,
              symbol: "tag",
              isActive: !preferences.genre.isEmpty
            )
          }
          .accessibilityIdentifier("native-mediaserver-filter-genre")
        }

        if !filterOptions.years.isEmpty {
          Menu {
            Button {
              preferences.year = nil
              applyPreferences()
            } label: {
              if preferences.year == nil {
                Label(L10n.text("全部年份"), systemImage: "checkmark")
              } else {
                Text(L10n.text("全部年份"))
              }
            }
            ForEach(filterOptions.years.prefix(40), id: \.self) { year in
              Button {
                preferences.year = year
                applyPreferences()
              } label: {
                if preferences.year == year {
                  Label(String(year), systemImage: "checkmark")
                } else {
                  Text(String(year))
                }
              }
            }
          } label: {
            filterChipLabel(
              title: preferences.year.map(String.init) ?? "年份",
              symbol: "calendar",
              isActive: preferences.year != nil
            )
          }
          .accessibilityIdentifier("native-mediaserver-filter-year")
        }

        if hasActiveFilter {
          Button {
            preferences.genre = ""
            preferences.year = nil
            preferences.played = .all
            searchText = ""
            committedSearch = ""
            applyPreferences()
          } label: {
            filterChipLabel(title: "重置", symbol: "xmark.circle", isActive: false)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-mediaserver-filter-reset")
        }
      }
      .padding(.horizontal, CinematicStyle.margin)
    }
    .scrollIndicators(.hidden)
  }

  /// 当前筛选结果数量与来源服务器提示行。
  private var summaryHeader: some View {
    HStack {
      let serverDisplay = displayServer(activeServer)
      Text(totalCount > 0 ? "共 \(totalCount) 项 · \(serverDisplay)" : serverDisplay)
        .font(.caption.weight(.medium))
        .foregroundStyle(.primary.opacity(0.62))
      Spacer(minLength: 0)
      if !committedSearch.isEmpty {
        Text("搜索：\(committedSearch)")
          .font(.caption.weight(.medium))
          .foregroundStyle(appearance.accentColor)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, CinematicStyle.margin)
  }

  /// 网格主内容区域（骨架 / 失败 / 空态 / 分页网格）。
  @ViewBuilder
  private var contentBody: some View {
    if activeServer != LocalPlaybackOutbox.server && firstStartIndex > 0 && !isLoading {
      Button(L10n.text("加载上一页")) { Task { await loadPreviousPage() } }
        .disabled(isLoadingMore)
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
    }
    if isLoading && items.isEmpty {
      NativePosterGridSkeletonView(
        columns: gridColumns.count,
        count: gridColumns.count * 3,
        aspectRatio: isMusicLibrary ? 1.0 : 2.0 / 3.0,
        cornerRadius: 12
      )
      .padding(.horizontal, CinematicStyle.margin)
    } else if loadFailed && items.isEmpty {
      CinematicPanel {
        VStack(spacing: 12) {
          Image(systemName: "wifi.exclamationmark")
            .font(.title2)
            .foregroundStyle(.secondary)
          Text(L10n.text("无法读取媒体库内容"))
            .font(.headline)
          Text(L10n.text("请确认媒体服务器在线并检查连接设置。"))
            .font(.caption)
            .foregroundStyle(.secondary)
          Button(L10n.text("重试")) {
            applyPreferences()
          }
          .buttonStyle(.borderedProminent)
          .tint(appearance.accentColor)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
      }
      .padding(.horizontal, CinematicStyle.margin)
    } else if items.isEmpty {
      CinematicPanel {
        VStack(spacing: 10) {
          Image(systemName: isMusicLibrary ? "music.note.list" : "film.stack")
            .font(.title2)
            .foregroundStyle(.secondary)
          Text(hasActiveFilter ? L10n.text("当前筛选条件下没有匹配内容") : L10n.text("媒体库暂无内容"))
            .font(.headline)
          if hasActiveFilter {
            Button(L10n.text("清除筛选")) {
              preferences.genre = ""
              preferences.year = nil
              preferences.played = .all
              searchText = ""
              committedSearch = ""
              applyPreferences()
            }
            .buttonStyle(.bordered)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
      }
      .padding(.horizontal, CinematicStyle.margin)
    } else {
      LazyVGrid(columns: gridColumns, spacing: 16) {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
          let zoomSourceID = "ms-library|\(item.id)"
          NavigationLink {
            NativeMediaServerDetailPage(
              session: session,
              server: item.server ?? activeServer,
              itemID: item.itemId,
              fallbackTitle: item.title,
              fallbackItemType: item.itemType,
              fallbackPoster: item.poster ?? item.thumb
            )
            .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
          } label: {
            browseCard(item, zoomSourceID: zoomSourceID)
          }
          .buttonStyle(.plain)
          .contextMenu {
            cardContextMenu(for: item)
          }
          .id(item.itemId)
          .accessibilityIdentifier("native-mediaserver-item-\(item.itemId)")
          .onAppear {
            if hasMore, !isLoading, !isLoadingMore, !loadMoreFailed,
              index >= max(items.count - 4, 0)
            {
              Task { await loadNextPage() }
            }
          }
        }
      }
      .padding(.horizontal, CinematicStyle.margin)
      .id(ScrollTarget.grid)

      if isLoadingMore {
        ProgressView()
          .tint(.primary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 16)
      } else if loadMoreFailed && hasMore {
        Button(L10n.text("加载失败，点击重试")) {
          Task { await loadNextPage() }
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
      }
    }
  }

  /// 检测列表底部是否仍在视口内或接近视口底边，确保数据足够时自动续载至满屏。
  @ViewBuilder
  private var libraryPaginationTrigger: some View {
    if hasMore, !isLoading, !isLoadingMore, !loadFailed, !loadMoreFailed, !items.isEmpty {
      let height = viewportHeight
      Color.clear
        .frame(height: 1)
        .accessibilityHidden(true)
        .onGeometryChange(for: Bool.self) { geometry in
          let bottom = geometry.frame(in: .named(Self.scrollCoordinateSpace)).maxY
          return height > 0 && bottom >= 0 && bottom <= height + 240
        } action: { reachedEnd in
          if reachedEnd {
            Task { await loadNextPage() }
          }
        }
        .id("\(queryGeneration.uuidString)-\(nextStartIndex)")
    }
  }

  /// 单张媒体库浏览卡片，优先展示当前用户的未看数字或明确已看状态；音乐专辑与曲目采用 1:1 封面与语义音乐占位图标。
  private func browseCard(_ item: MediaServerBrowseItemDTO, zoomSourceID: String) -> some View {
    let isMusicCard = isMusicLibrary || item.kind.isMusic
    let aspectRatio: CGFloat = isMusicCard ? 1.0 : (2.0 / 3.0)
    let fallbackSymbol: String =
      if item.kind.isMusic {
        item.kind.artworkFallbackSymbol
      } else if case .other = item.kind, isMusicLibrary {
        "opticaldisc"
      } else {
        item.kind.artworkFallbackSymbol
      }
    return VStack(alignment: .leading, spacing: 6) {
      Color.clear
        .aspectRatio(aspectRatio, contentMode: .fit)
        .overlay {
          ZStack(alignment: .bottom) {
            NativeMediaArtwork(
              session: session,
              reference: item.poster ?? item.thumb ?? item.backdrop,
              role: .poster,
              maximumWidth: 360,
              useCookies: item.useCookies == true,
              fallbackSymbol: fallbackSymbol
            )

            if let progress = item.progressFraction, progress > 0.01, item.played != true {
              GeometryReader { bar in
                ZStack(alignment: .leading) {
                  Capsule().fill(.black.opacity(0.45))
                  Capsule()
                    .fill(appearance.accentColor)
                    .frame(width: max(6, bar.size.width * progress))
                }
              }
              .frame(height: 3.5)
              .padding(.horizontal, 6)
              .padding(.bottom, 6)
            }
          }
        }
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topLeading) {
          if item.kind == .boxSet {
            Text(L10n.text("合集"))
              .font(.caption2.weight(.bold))
              .foregroundStyle(
                NativeTheme.onAccentForeground(
                  for: appearance.accentColor, colorScheme: colorScheme)
              )
              .padding(.horizontal, 6)
              .padding(.vertical, 2.5)
              .background(appearance.accentColor.opacity(0.88), in: Capsule())
              .padding(6)
          }
        }
        .overlay(alignment: .topTrailing) {
          if !item.kind.isMusic, item.watchState.accessibilityLabel != nil {
            NativeMediaWatchStateBadge(state: item.watchState)
              .padding(6)
          } else if let rating = item.rating, rating > 0 {
            Text(String(format: "%.1f", rating))
              .font(.caption2.weight(.bold).monospacedDigit())
              .foregroundStyle(.white)
              .padding(.horizontal, 6)
              .padding(.vertical, 2.5)
              .background(.black.opacity(0.62), in: Capsule())
              .padding(6)
          }
        }
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.white.opacity(colorScheme == .light ? 0.20 : 0.12), lineWidth: 0.6)
        }
        .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 12)

      Text(item.title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.primary)
        .lineLimit(2)
        .multilineTextAlignment(.leading)

      if let sub = cardSubtitle(item) {
        Text(sub)
          .font(.caption2)
          .foregroundStyle(.primary.opacity(0.60))
          .lineLimit(1)
      }

      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(item.kind.isMusic ? "" : (item.watchState.accessibilityLabel ?? ""))
  }

  /// 组合卡片的年份、艺人与曲目/合集副标题（音乐卡片对齐 Web `LocalLibraryCard`）。
  private func cardSubtitle(_ item: MediaServerBrowseItemDTO) -> String? {
    if item.kind == .musicAlbum {
      var parts: [String] = []
      if let artist = item.resolvedArtist { parts.append(artist) }
      if let count = item.childCount, count > 0 {
        parts.append("共 \(count) 首")
      } else if let year = item.yearText, !year.isEmpty {
        parts.append(year)
      }
      return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    if item.kind == .audio {
      var parts: [String] = []
      if let artist = item.resolvedArtist { parts.append(artist) }
      if let dur = item.formattedTrackDuration {
        parts.append(dur)
      } else if let year = item.yearText, !year.isEmpty {
        parts.append(year)
      }
      return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    var parts: [String] = []
    if let year = item.yearText, !year.isEmpty { parts.append(year) }
    if let subtitle = item.subtitle, !subtitle.isEmpty, subtitle != item.yearText {
      parts.append(subtitle)
    } else if item.kind == .boxSet, let count = item.childCount, count > 0 {
      parts.append("共 \(count) 部")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// 绘制一级媒体库切换的 38 点大胶囊，与词表管理同款宽度和高度，和下方筛选胶囊区分层级。
  private func libraryTabLabel(title: String, symbol: String?, isSelected: Bool) -> some View {
    NativeSectionTabPill(title, symbol: symbol, isSelected: isSelected, minimumWidth: 104)
  }

  /// 绘制筛选项的图标、文案与选中状态。
  private func filterChipLabel(title: String, symbol: String?, isActive: Bool) -> some View {
    HStack(spacing: 5) {
      if let symbol {
        Image(systemName: symbol)
          .font(.caption2.weight(.semibold))
      }
      Text(title)
        .font(.caption.weight(.semibold))
        .lineLimit(1)
    }
    .foregroundStyle(isActive ? .white : .primary.opacity(0.86))
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .background {
      Capsule()
        .fill(
          isActive
            ? appearance.accentColor
            : .primary.opacity(colorScheme == .light ? 0.08 : 0.12)
        )
        .overlay {
          Capsule().strokeBorder(
            isActive ? .clear : .primary.opacity(0.16),
            lineWidth: 0.6
          )
        }
    }
  }

  private var availableSorts: [MediaServerBrowseSort] {
    let supported = filterOptions.sortOptions.compactMap(MediaServerBrowseSort.init(rawValue:))
    return supported.isEmpty ? MediaServerBrowseSort.allCases : supported
  }

  /// 本地名称遵循应用当前语言设置，而非硬编码系统区域。
  private func displayServer(_ server: String) -> String {
    NativeMediaLibraryPreferences.displayServer(server, local: L10n.text("本地"))
  }

  /// 解析当前媒体服务器对应的品牌图标类型，用于右上角菜单入口展示。
  private var resolvedActiveServerType: String {
    if let activeServerType, !activeServerType.isEmpty {
      return activeServerType
    }
    if let matchedType = servers.first(where: { $0.name == activeServer })?.type,
      !matchedType.isEmpty
    {
      return matchedType
    }
    return activeServer == LocalPlaybackOutbox.server ? "local" : activeServer
  }

  /// 更新同一服务器内的分库，搜索词不跨库复用。
  private func selectLibrary(_ library: MediaServerLibrarySummary) {
    activeLibraryID = library.libraryID
    activeLibraryName = library.displayName
    activeLibraryType = library.type
    UserDefaults.standard.set(
      library.libraryID,
      forKey: NativeMediaLibraryPreferences.lastLibraryKey(
        scope: session.scope, server: activeServer))
    resetFiltersForSwitch()
  }

  /// 清除旧服务器的标签和内容，只有当前服务器的响应可以恢复选择。
  private func switchServer(_ client: MediaServerClientSummary) async {
    guard client.name != activeServer else { return }
    let server = client.name
    activeServer = server
    activeServerType = client.type
    activeLibraryID = nil
    activeLibraryName = displayServer(server)
    activeLibraryType = nil
    libraries = []
    items = []
    totalCount = 0
    hasMore = false
    loadFailed = false
    firstStartIndex = 0
    indexEntries = []
    indexSnapshot = nil
    selectedLetter = nil
    isLoading = true
    resetFiltersForSwitch()
    let switchID = UUID()
    serverSwitchID = switchID
    await loadLibrariesForActiveServer(selectFirstIfMissing: true)
    guard activeServer == server, serverSwitchID == switchID else { return }
    async let filters: Void = loadFilters()
    async let items: Void = reloadItems()
    _ = await (filters, items)
  }

  /// 切换媒体库前清理页面搜索，并恢复目标分库的本机设置。
  private func resetFiltersForSwitch() {
    refreshTask?.cancel()
    searchDebounceTask?.cancel()
    jumpTask?.cancel()
    queryGeneration = UUID()
    filterOptions = MediaServerFilterOptionsDTO()
    preferences = .restore(key: preferenceKey)
    searchText = ""
    committedSearch = ""
  }

  /// 保存当前库的排序筛选，并用新条件替换列表。
  private func applyPreferences() {
    preferences.save(key: preferenceKey)
    Task { await reloadItems() }
  }

  // MARK: - Networking

  /// 根据可用的媒体服务器目录校正入口名称，再同步媒体库列表。
  private func loadServersAndLibraries() async {
    var serverNormalized = false
    if let endpoint = try? APIEndpoint(
      path: ["mediaserver", "clients"]),
      let list = try? await session.request(
        endpoint, as: [MediaServerClientSummary].self, requiring: .init(category: .library)
      ).value
    {
      servers = list.filter { policyStore.isMusicEnabled || $0.type?.lowercased() != "navidrome" }
      NativePageDataCache.shared.set(list, for: "mediaserver|clients", session: session)
      if let existing = servers.first(where: { $0.name == activeServer }) {
        if activeServerType?.isEmpty != false {
          activeServerType = existing.type
        }
      } else if let matched =
        servers.first(where: { $0.name.caseInsensitiveCompare(activeServer) == .orderedSame })
        ?? servers.first(where: {
          ($0.type ?? "").caseInsensitiveCompare(activeServer) == .orderedSame
        })
        ?? servers.first
      {
        activeServer = matched.name
        activeServerType = matched.type
        activeLibraryID = nil
        activeLibraryName = displayServer(matched.name)
        activeLibraryType = nil
        libraries = []
        resetFiltersForSwitch()
        if let cachedLibs: [MediaServerLibrarySummary] = NativePageDataCache.shared.get(
          "mediaserver|sync-libraries|\(matched.name)", session: session)
        {
          libraries = cachedLibs.filter { policyStore.policy.allowsMediaType($0.type) }
        }
        serverNormalized = true
      }
    }
    guard !activeServer.isEmpty else {
      // 没有可见服务器时结束首屏加载，让页面展示空状态。
      isLoading = false
      return
    }
    await loadLibrariesForActiveServer(selectFirstIfMissing: serverNormalized)
    if serverNormalized {
      async let filtersRefresh: Void = loadFilters()
      async let itemsRefresh: Void = reloadItems()
      _ = await (filtersRefresh, itemsRefresh)
    }
  }

  /// 加载当前服务器同步范围内的媒体库，关闭音乐时避免访问 Navidrome。
  private func loadLibrariesForActiveServer(selectFirstIfMissing: Bool) async {
    await policyStore.ensureLoaded()
    guard policyStore.isMusicEnabled || activeServerType?.lowercased() != "navidrome" else {
      libraries = []
      return
    }
    let requestedServer = activeServer
    let requestID = UUID()
    libraryListRequestID = requestID
    let cacheKey = "mediaserver|sync-libraries|\(requestedServer)"
    if libraries.isEmpty,
      let cached: [MediaServerLibrarySummary] = NativePageDataCache.shared.get(
        cacheKey, session: session)
    {
      libraries = cached.filter { policyStore.policy.allowsMediaType($0.type) }
    }
    guard
      let endpoint = try? APIEndpoint(
        path: ["mediaserver", "library"],
        query: [
          URLQueryItem(name: "server", value: activeServer),
          URLQueryItem(name: "hidden", value: "true"),
        ]
      ),
      let list = try? await session.request(
        endpoint, as: [MediaServerLibrarySummary].self, requiring: .init(category: .library)
      ).value
    else {
      if selectFirstIfMissing, activeLibraryID == nil, !libraries.isEmpty {
        let saved = UserDefaults.standard.string(
          forKey: NativeMediaLibraryPreferences.lastLibraryKey(
            scope: session.scope, server: requestedServer))
        if let library = libraries.first(where: { $0.libraryID == saved }) ?? libraries.first {
          selectLibrary(library)
        }
      }
      return
    }
    guard activeServer == requestedServer, libraryListRequestID == requestID else { return }
    libraries = list.filter { policyStore.policy.allowsMediaType($0.type) }
    NativePageDataCache.shared.set(list, for: cacheKey, session: session)
    if selectFirstIfMissing, activeLibraryID == nil {
      let saved = UserDefaults.standard.string(
        forKey: NativeMediaLibraryPreferences.lastLibraryKey(
          scope: session.scope, server: requestedServer))
      if let library = libraries.first(where: { $0.libraryID == saved }) ?? libraries.first {
        selectLibrary(library)
      }
    }
  }

  /// 音乐关闭后不再拉取已退出媒体库的筛选项。
  private func loadFilters() async {
    guard policyStore.isMusicEnabled || !isMusicLibrary else { return }
    let requestedKey = preferenceKey
    var query = [URLQueryItem(name: "server", value: activeServer)]
    if let activeLibraryID, !activeLibraryID.isEmpty {
      query.append(URLQueryItem(name: "library_id", value: activeLibraryID))
    }
    guard
      let endpoint = try? APIEndpoint(path: ["mediaserver", "filters"], query: query),
      let options = try? await session.request(
        endpoint, as: MediaServerFilterOptionsDTO.self, requiring: .init(category: .library)
      ).value
    else { return }
    guard preferenceKey == requestedKey else { return }
    filterOptions = options
    if !availableSorts.contains(preferences.sort), let fallback = availableSorts.first {
      preferences.sort = fallback
      preferences.order = fallback.defaultOrder
      preferences.save(key: preferenceKey)
      await reloadItems()
    }
  }

  /// 下拉和菜单刷新共用页面任务。搜索栏收放不应中断请求，切库和离页主动取消。
  private func refreshLibrary() async {
    refreshTask?.cancel()
    let task = Task { @MainActor in
      guard !Task.isCancelled else { return }
      async let options: Void = loadFilters()
      async let content: Void = reloadItems()
      async let index: Void = loadIndex(indexRequest, refresh: true)
      _ = await (options, content, index)
    }
    refreshTask = task
    await task.value
  }

  /// 使用同一个查询值发出普通分页和名称索引请求。
  private var browseQuery: [URLQueryItem] {
    var query = [
      URLQueryItem(name: "server", value: activeServer),
      URLQueryItem(name: "sort_order", value: preferences.order),
      URLQueryItem(
        name: "item_type",
        value: MediaServerItemKind.libraryBrowseItemType(for: activeLibraryType)),
    ]
    if let activeLibraryID, !activeLibraryID.isEmpty {
      query.append(URLQueryItem(name: "library_id", value: activeLibraryID))
    }
    if !preferences.genre.isEmpty {
      query.append(URLQueryItem(name: "genre", value: preferences.genre))
    }
    if let year = preferences.year {
      query.append(URLQueryItem(name: "year", value: String(year)))
    }
    if preferences.played != .all {
      query.append(URLQueryItem(name: "played_filter", value: preferences.played.rawValue))
    }
    if !committedSearch.isEmpty {
      query.append(URLQueryItem(name: "keyword", value: committedSearch))
    }
    return query
  }

  /// 音乐库策略不允许时清理结果，刷新时废弃旧分页。
  private func reloadItems() async {
    jumpTask?.cancel()
    scrollTarget = nil
    selectedLetter = nil
    indexStatus = nil
    let gen = UUID()
    queryGeneration = gen
    await policyStore.ensureLoaded()
    guard queryGeneration == gen, !Task.isCancelled else { return }
    guard policyStore.isMusicEnabled || !isMusicLibrary else {
      items = []
      isLoading = false
      return
    }
    isLoading = true
    isLoadingMore = false
    loadFailed = false
    loadMoreFailed = false
    nextStartIndex = 0
    firstStartIndex = 0
    hasMore = false
    defer { if queryGeneration == gen { isLoading = false } }
    do {
      let page = try await fetchBrowsePage(startIndex: 0)
      guard !Task.isCancelled, queryGeneration == gen else { return }
      applyBrowsePage(page, startIndex: 0, append: false)
    } catch {
      guard !Task.isCancelled, queryGeneration == gen else { return }
      loadFailed = true
    }
  }

  /// 从原始服务端偏移继续分页，无效或重复条目不改变游标。
  private func loadNextPage() async {
    guard !isLoading, !isLoadingMore, hasMore, policyStore.isMusicEnabled || !isMusicLibrary else {
      return
    }
    let gen = queryGeneration
    let start = nextStartIndex
    isLoadingMore = true
    loadMoreFailed = false
    defer { if queryGeneration == gen { isLoadingMore = false } }
    do {
      let page = try await fetchBrowsePage(startIndex: start)
      guard !Task.isCancelled, queryGeneration == gen else { return }
      applyBrowsePage(page, startIndex: start, append: true)
    } catch {
      guard !Task.isCancelled, queryGeneration == gen else { return }
      loadMoreFailed = true
    }
  }

  /// 按当前账号的媒体策略过滤条目，加载标记和下一页依据上游原始响应。
  private func applyBrowsePage(_ page: MediaServerBrowsePageDTO, startIndex: Int, append: Bool) {
    var merged = append ? items : []
    var ids = Set(merged.map(\.itemId))
    for item in page.items where policyStore.policy.allowsMediaType(item.itemType) {
      if ids.insert(item.itemId).inserted { merged.append(item) }
    }
    items = merged
    for item in page.items {
      let key = favoriteKey(server: item.server ?? activeServer, itemID: item.itemId)
      if item.favorite == true {
        favoriteKeys.insert(key)
      } else if item.favorite == false {
        favoriteKeys.remove(key)
      }
    }
    if !append { firstStartIndex = startIndex }
    totalCount = page.totalCount
    nextStartIndex = page.nextStartIndex
    hasMore = page.hasMore && nextStartIndex > startIndex
  }

  /// 从跳转窗口向上加载一页，保留当前可见条目的滚动位置。
  private func loadPreviousPage() async {
    guard firstStartIndex > 0, !isLoading, !isLoadingMore else { return }
    let gen = queryGeneration
    let start = max(0, firstStartIndex - pageSize)
    let anchor = items.first?.itemId
    isLoadingMore = true
    defer { if queryGeneration == gen { isLoadingMore = false } }
    guard let page = try? await fetchBrowsePage(startIndex: start),
      !Task.isCancelled, queryGeneration == gen
    else { return }
    var ids = Set<String>()
    items = (page.items + items).filter {
      policyStore.policy.allowsMediaType($0.itemType) && ids.insert($0.itemId).inserted
    }
    firstStartIndex = start
    scrollTarget = anchor.map(ScrollTarget.item)
  }

  /// 请求指定位置附近的一页海报。
  private func fetchBrowsePage(startIndex: Int) async throws -> MediaServerBrowsePageDTO {
    let query =
      browseQuery + [
        URLQueryItem(name: "sort_by", value: preferences.sort.rawValue),
        URLQueryItem(name: "start_index", value: String(startIndex)),
        URLQueryItem(name: "limit", value: String(pageSize)),
      ]
    let endpoint = try APIEndpoint(path: ["mediaserver", "browse"], query: query)
    return try await session.request(
      endpoint, as: MediaServerBrowsePageDTO.self, requiring: .init(category: .library)
    ).value
  }

  /// 独立获取全库索引。旧后端或无匹配项时保留原有浏览方式。
  private func loadIndex(_ request: IndexRequest, refresh: Bool = false) async {
    guard request == indexRequest else { return }
    if !refresh {
      indexEntries = []
      indexSnapshot = nil
      selectedLetter = nil
      indexStatus = nil
      jumpTask?.cancel()
    }
    guard request.enabled else { return }
    var params = request.params
    if refresh { params.append(URLQueryItem(name: "refresh", value: "true")) }
    do {
      let endpoint = try APIEndpoint(
        path: ["mediaserver", "browse", "index"], query: params, maximumResponseBytes: 64 * 1024,
        timeout: 60
      )
      let result = try await session.request(
        endpoint, as: MediaServerBrowseIndex.self, requiring: .init(category: .library)
      ).value
      guard !Task.isCancelled, request == indexRequest else { return }
      indexSnapshot = request
      indexEntries = result.entries.filter {
        $0.offset >= 0 && $0.letter.range(of: #"^[#A-Z]$"#, options: .regularExpression) != nil
          && !$0.itemID.isEmpty
      }
    } catch {
      // 已加载的列表仍可继续滚动。下一次刷新可以重试索引。
    }
  }

  /// 本地库从目标开始显示，避免目标落在页尾而无法滚至首行。其他服务器保留原有整页定位。
  private func positionIndex(
    _ entry: MediaServerBrowseIndexEntry, request: IndexRequest, debounce: Bool
  ) async throws -> Bool {
    let local = activeServer == LocalPlaybackOutbox.server
    let index = entry.offset - firstStartIndex
    if local, !isLoading, items.indices.contains(index), items[index].itemId == entry.itemID {
      // 保留已加载的后续海报和服务端续页游标，窗口变短时由原有视口检测自动补齐。
      items.removeFirst(index)
      firstStartIndex = entry.offset
    } else if !local, items.contains(where: { $0.itemId == entry.itemID }) {
      scrollTarget = .item(entry.itemID)
      return true
    } else {
      if debounce { try await Task.sleep(for: .milliseconds(110)) }
      let start = local ? entry.offset : entry.offset / pageSize * pageSize
      let page = try await fetchBrowsePage(startIndex: start)
      try Task.checkCancellation()
      guard request == indexRequest else { return false }
      if local {
        guard let first = page.items.first, first.itemId == entry.itemID,
          policyStore.policy.allowsMediaType(first.itemType)
        else { return false }
      } else if !page.items.contains(where: { $0.itemId == entry.itemID }) {
        return false
      }
      applyBrowsePage(page, startIndex: start, append: false)
    }
    // 旧窗口可能仍在补页，不能让迟到的结果拼入新窗口或覆盖其加载状态。
    queryGeneration = UUID()
    isLoading = false
    isLoadingMore = false
    loadFailed = false
    loadMoreFailed = false
    scrollTarget = local ? .grid : .item(entry.itemID)
    return true
  }

  /// 点按本地字母立即定位，划动时合并请求。旧索引只刷新并重试一次。
  private func jumpToLetter(_ letter: String, dragging: Bool) {
    let request = indexRequest
    guard indexSnapshot == request, indexEntries.contains(where: { $0.letter == letter }) else {
      return
    }
    jumpTask?.cancel()
    scrollTarget = nil
    selectedLetter = letter
    indexStatus = nil
    let debounce = dragging || activeServer != LocalPlaybackOutbox.server
    jumpTask = Task {
      do {
        for attempt in 0..<2 {
          try Task.checkCancellation()
          guard request == indexRequest,
            let entry = indexEntries.first(where: { $0.letter == letter })
          else { break }
          if try await positionIndex(entry, request: request, debounce: attempt == 0 && debounce) {
            return
          }
          if attempt == 0 { await loadIndex(request, refresh: true) }
        }
      } catch {
        guard !Task.isCancelled else { return }
      }
      guard !Task.isCancelled, request == indexRequest else { return }
      indexStatus = L10n.text("无法定位到此字母")
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { indexStatus = nil }
    }
  }

  /// 生成稳定的媒体服务器条目收藏键。
  private func favoriteKey(server: String, itemID: String) -> String {
    "\(server)::\(itemID)"
  }

  /// 判断媒体库卡片当前是否处于收藏状态。
  private func isItemFavorited(_ item: MediaServerBrowseItemDTO) -> Bool {
    let key = favoriteKey(server: item.server ?? activeServer, itemID: item.itemId)
    if favoriteKeys.contains(key) { return true }
    return item.favorite == true
  }

  /// 构造媒体库资源卡片长按上下文菜单：收藏、观看状态与媒体服务器同步删除。
  @ViewBuilder
  private func cardContextMenu(for item: MediaServerBrowseItemDTO) -> some View {
    let favorited = isItemFavorited(item)
    let isWatched = item.watchState.showsWatchedBadge || item.played == true
    let isBusy = busyActionItemID == item.itemId

    Button {
      Task { await toggleFavorite(item) }
    } label: {
      Label(
        L10n.text(favorited ? "取消收藏" : "添加收藏"),
        systemImage: favorited ? "heart.slash" : "heart"
      )
    }
    .disabled(isBusy)

    if !item.kind.isMusic {
      Button {
        Task { await togglePlayed(item, targetPlayed: !isWatched) }
      } label: {
        Label(
          L10n.text(isWatched ? "标记为未观看" : "标记为已观看"),
          systemImage: isWatched ? "circle" : "checkmark.circle"
        )
      }
      .disabled(isBusy)
    }

    if activeServerType?.lowercased() != "local" && activeServer != LocalPlaybackOutbox.server {
      Divider()
      Button(role: .destructive) {
        pendingDeleteItem = item
      } label: {
        Label(L10n.text("删除"), systemImage: "trash")
      }
      .disabled(isBusy)
    }
  }

  /// 从后端读取当前用户的收藏条目集合，用于旧后端或切库时的收藏状态兜底。
  private func loadFavoriteKeys() async {
    struct FavoriteStub: Decodable {
      let itemId: MediaServerFlexibleScalar?
      let id: MediaServerFlexibleScalar?
      let server: String?
      private enum CodingKeys: String, CodingKey {
        case id, server
        case itemId = "item_id"
      }
    }
    guard
      let endpoint = try? APIEndpoint(
        path: ["mediaserver", "favorites"],
        query: [URLQueryItem(name: "count", value: "100")]
      ),
      let rows = try? await session.request(
        endpoint, as: [FavoriteStub].self, requiring: .init(category: .library)
      ).value
    else { return }
    var nextKeys: Set<String> = []
    for row in rows {
      let srv = row.server ?? activeServer
      if let itemID = row.itemId?.value ?? row.id?.value, !srv.isEmpty, !itemID.isEmpty {
        nextKeys.insert(favoriteKey(server: srv, itemID: itemID))
      }
    }
    favoriteKeys = nextKeys
  }

  /// 切换卡片收藏状态，先局部反馈并在失败时回滚。
  private func toggleFavorite(_ item: MediaServerBrowseItemDTO) async {
    let srv = item.server ?? activeServer
    guard !srv.isEmpty, busyActionItemID == nil else { return }
    let key = favoriteKey(server: srv, itemID: item.itemId)
    let previous = isItemFavorited(item)
    let target = !previous
    busyActionItemID = item.itemId
    defer { busyActionItemID = nil }
    if target {
      favoriteKeys.insert(key)
    } else {
      favoriteKeys.remove(key)
    }
    do {
      let confirmed = try await NativeMediaServerCardActions.setFavorite(
        session: session,
        server: srv,
        itemID: item.itemId,
        favorite: target,
        title: item.title,
        serverType: item.serverType ?? activeServerType,
        itemType: item.itemType,
        mediaType: item.mediaType,
        year: item.yearText,
        useCookies: item.useCookies
      )
      if confirmed {
        favoriteKeys.insert(key)
      } else {
        favoriteKeys.remove(key)
      }
      updateLocalItem(itemID: item.itemId) {
        $0.updatingCardState(favorite: confirmed, updateFavorite: true)
      }
      showFeedback(L10n.text(confirmed ? "已收藏" : "已取消收藏"), isError: false)
    } catch {
      if previous {
        favoriteKeys.insert(key)
      } else {
        favoriteKeys.remove(key)
      }
      showFeedback(
        NativeMediaServerCardActions.errorMessage(from: error, fallback: L10n.text("收藏操作失败")),
        isError: true
      )
    }
  }

  /// 同步更新媒体服务器的已观看/未观看状态，确认后刷新卡片与列表状态。
  private func togglePlayed(_ item: MediaServerBrowseItemDTO, targetPlayed: Bool) async {
    let srv = item.server ?? activeServer
    guard !srv.isEmpty, busyActionItemID == nil else { return }
    busyActionItemID = item.itemId
    defer { busyActionItemID = nil }
    do {
      let confirmed = try await NativeMediaServerCardActions.setPlayed(
        session: session,
        server: srv,
        itemID: item.itemId,
        played: targetPlayed
      )
      updateLocalItem(itemID: item.itemId) {
        $0.updatingCardState(
          played: confirmed,
          updatePlayed: true,
          unplayedCount: confirmed ? 0 : nil,
          updateUnplayedCount: confirmed
        )
      }
      showFeedback(L10n.text(confirmed ? "已标记为已观看" : "已标记为未观看"), isError: false)
    } catch {
      showFeedback(
        NativeMediaServerCardActions.errorMessage(from: error, fallback: L10n.text("修改观看状态失败")),
        isError: true
      )
    }
  }

  /// 同步删除媒体服务器条目并在服务端确认后立即移除本地卡片。
  private func performDelete(_ item: MediaServerBrowseItemDTO) async {
    let srv = item.server ?? activeServer
    guard !srv.isEmpty, busyActionItemID == nil else { return }
    busyActionItemID = item.itemId
    defer { busyActionItemID = nil }
    do {
      try await NativeMediaServerCardActions.deleteItem(
        session: session,
        server: srv,
        itemID: item.itemId
      )
      removeItemLocally(server: srv, itemID: item.itemId)
      showFeedback(L10n.text("已从媒体服务器删除"), isError: false)
    } catch {
      showFeedback(
        NativeMediaServerCardActions.errorMessage(from: error, fallback: L10n.text("删除失败")),
        isError: true
      )
    }
  }

  /// 在当前列表中原地更新单个卡片的本地投影。
  private func updateLocalItem(
    itemID: String, transform: (MediaServerBrowseItemDTO) -> MediaServerBrowseItemDTO
  ) {
    guard let idx = items.firstIndex(where: { $0.itemId == itemID }) else { return }
    items[idx] = transform(items[idx])
  }

  /// 从当前媒体库网格与本地收藏集合中移除已删除的条目。
  private func removeItemLocally(server: String, itemID: String) {
    favoriteKeys.remove(favoriteKey(server: server, itemID: itemID))
    let before = items.count
    items.removeAll { ($0.server ?? activeServer) == server && $0.itemId == itemID }
    if items.count < before, totalCount > 0 {
      totalCount = max(0, totalCount - (before - items.count))
    }
  }

  /// 展示底部轻提示并在短暂停留后自动收起。
  private func showFeedback(_ text: String, isError: Bool) {
    feedbackDismissTask?.cancel()
    feedbackMessage = (text, isError)
    feedbackDismissTask = Task {
      try? await Task.sleep(for: .seconds(2.6))
      guard !Task.isCancelled else { return }
      feedbackMessage = nil
    }
  }
}

/// 媒体库名称排序时的右侧字母索引，保持 18pt 视觉纤细胶囊并向内扩展至 40pt 触摸热区，合并为单个无障碍可调控件。
private struct NativeMediaLibraryAlphabet: View {
  let available: Set<String>
  let selected: String?
  let onSelect: (String, Bool) -> Void
  @State private var dragLetter: String?
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  private let letters = ["#"] + "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)

  /// 按索引顺序排列的可用字母列表，供无障碍上下步进快速跳转。
  private var availableOrderedLetters: [String] {
    letters.filter { available.contains($0) }
  }

  var body: some View {
    let selectedForeground = NativeTheme.onAccentForeground(
      for: appearance.accentColor, colorScheme: colorScheme)
    GeometryReader { geometry in
      let rowHeight = min(13, max(0, geometry.size.height) / CGFloat(letters.count))
      HStack(spacing: 0) {
        Spacer(minLength: 0)
        VStack(spacing: 0) {
          ForEach(letters, id: \.self) { letter in
            Button {
              onSelect(letter, false)
            } label: {
              Text(letter)
                .font(.system(size: min(10, max(6, rowHeight - 2)), weight: .semibold))
                .foregroundStyle(letter == selected ? selectedForeground : Color.primary)
                .shadow(color: colorScheme == .dark ? .black : .white, radius: 1)
                .frame(width: 14, height: rowHeight)
                .background(
                  letter == selected ? appearance.accentColor : Color.clear, in: Capsule()
                )
                .frame(width: 18, height: rowHeight)
            }
            .buttonStyle(.plain)
            .disabled(!available.contains(letter))
            .opacity(available.contains(letter) ? 1 : 0.32)
            .accessibilityIdentifier("native-mediaserver-index-\(letter)")
          }
        }
        .frame(width: 18)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
      .contentShape(Rectangle())
      .simultaneousGesture(
        DragGesture(minimumDistance: 0)
          .onChanged { updateDrag($0.location.y, rowHeight: rowHeight) }
          .onEnded { _ in dragLetter = nil }
      )
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L10n.text("字母索引"))
    .accessibilityValue(selected ?? availableOrderedLetters.first ?? "")
    .accessibilityAdjustableAction { direction in
      let ordered = availableOrderedLetters
      guard !ordered.isEmpty else { return }
      let currentIdx = selected.flatMap { ordered.firstIndex(of: $0) }
      switch direction {
      case .increment:
        let nextIdx = currentIdx.map { min($0 + 1, ordered.count - 1) } ?? 0
        onSelect(ordered[nextIdx], false)
      case .decrement:
        let prevIdx = currentIdx.map { max($0 - 1, 0) } ?? 0
        onSelect(ordered[prevIdx], false)
      @unknown default:
        break
      }
    }
    .accessibilityIdentifier("native-mediaserver-alphabet-index")
  }

  /// 只有手指进入新的可用字母才提交跳转。
  private func updateDrag(_ y: CGFloat, rowHeight: CGFloat) {
    guard rowHeight > 0, y >= 0, y < rowHeight * CGFloat(letters.count) else { return }
    let letter = letters[Int(y / rowHeight)]
    guard available.contains(letter), dragLetter != letter else { return }
    dragLetter = letter
    onSelect(letter, true)
  }
}
