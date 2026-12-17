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
  @State private var jumpItemID: String?
  @State private var selectedLetter: String?
  @State private var indexStatus: String?
  @State private var containerWidth: CGFloat = 0

  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  private let pageSize = 30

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
          .task(id: jumpItemID) {
            guard let itemID = jumpItemID else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            proxy.scrollTo(itemID, anchor: .top)
            jumpItemID = nil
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
          Button {
            Task { await refreshLibrary() }
          } label: {
            Label("刷新内容", systemImage: "arrow.clockwise")
          }
          if let externalLink, let url = URL(string: externalLink) {
            Button {
              UIApplication.shared.open(url)
            } label: {
              Label("在外部媒体服务器打开", systemImage: "arrow.up.right.square")
            }
          }
        } label: {
          Image(systemName: "ellipsis")
        }
        .tint(.primary)
        .accessibilityLabel("媒体库菜单")
        .accessibilityIdentifier("native-mediaserver-library-menu")
      }
    }
    .task {
      async let metaTask: Void = loadServersAndLibraries()
      async let filtersTask: Void = loadFilters()
      async let itemsTask: Void = reloadItems()
      _ = await (metaTask, filtersTask, itemsTask)
    }
  }

  /// 索引覆盖在滚动区右缘，保持海报网格原有尺寸。
  private var libraryScroll: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if servers.count > 1 || libraries.count > 1 {
          librarySwitcherBar
        }
        filterControlsBar
        summaryHeader
        contentBody
      }
      .padding(.vertical, 12)
      .frame(maxWidth: 1240, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .nativeTrackContainerWidth($containerWidth)
    .scrollIndicators(.hidden)
    .refreshable { await refreshLibrary() }
    .onDisappear {
      refreshTask?.cancel()
      searchDebounceTask?.cancel()
      jumpTask?.cancel()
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
        .frame(width: 18)
        .padding(.trailing, 1)
      }
    }
  }

  /// 多媒体服务器与同服务器多媒体库横向切换大胶囊栏，一级库切换沿用词表管理同款尺寸。
  private var librarySwitcherBar: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        if servers.count > 1 {
          Menu {
            ForEach(servers) { client in
              Button {
                guard client.name != activeServer else { return }
                activeServer = client.name
                activeServerType = client.type
                activeLibraryID = nil
                activeLibraryName = client.name
                activeLibraryType = nil
                resetFiltersForSwitch()
                Task {
                  await loadLibrariesForActiveServer(selectFirstIfMissing: true)
                  await loadFilters()
                  await reloadItems()
                }
              } label: {
                if client.name == activeServer {
                  Label(client.name, systemImage: "checkmark")
                } else {
                  Text(client.name)
                }
              }
            }
          } label: {
            libraryTabLabel(
              title: activeServer,
              symbol: "server.rack",
              isSelected: true
            )
          }
          .accessibilityIdentifier("native-mediaserver-server-switcher")
        }

        ForEach(libraries) { lib in
          let selected = activeLibraryID == lib.libraryID && !lib.libraryID.isEmpty
          Button {
            guard activeLibraryID != lib.libraryID else { return }
            activeLibraryID = lib.libraryID
            activeLibraryName = lib.displayName
            activeLibraryType = lib.type
            resetFiltersForSwitch()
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
                Label("全部风格", systemImage: "checkmark")
              } else {
                Text("全部风格")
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
                Label("全部年份", systemImage: "checkmark")
              } else {
                Text("全部年份")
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
      Text(totalCount > 0 ? "共 \(totalCount) 项 · \(activeServer)" : activeServer)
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
          Text("无法读取媒体库内容")
            .font(.headline)
          Text("请确认媒体服务器在线并检查连接设置。")
            .font(.caption)
            .foregroundStyle(.secondary)
          Button("重试") {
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
          Image(systemName: "film.stack")
            .font(.title2)
            .foregroundStyle(.secondary)
          Text(hasActiveFilter ? "当前筛选条件下没有匹配内容" : "媒体库暂无内容")
            .font(.headline)
          if hasActiveFilter {
            Button("清除筛选") {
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
      if firstStartIndex > 0 {
        Button(L10n.text("加载上一页")) { Task { await loadPreviousPage() } }
          .disabled(isLoadingMore)
          .buttonStyle(.bordered)
          .frame(maxWidth: .infinity)
      }
      LazyVGrid(columns: gridColumns, spacing: 16) {
        ForEach(items) { item in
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
          .id(item.itemId)
          .accessibilityIdentifier("native-mediaserver-item-\(item.itemId)")
          .onAppear {
            if item.id == items.last?.id, hasMore, !isLoadingMore {
              Task { await loadNextPage() }
            }
          }
        }
      }
      .padding(.horizontal, CinematicStyle.margin)

      if isLoadingMore {
        ProgressView()
          .tint(.primary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 16)
      }
    }
  }

  /// 单张媒体库浏览卡片，优先展示当前用户的未看数字或明确已看状态。
  private func browseCard(_ item: MediaServerBrowseItemDTO, zoomSourceID: String) -> some View {
    let aspectRatio: CGFloat =
      isMusicLibrary || item.kind == .musicAlbum || item.kind == .audio ? 1.0 : (2.0 / 3.0)
    return VStack(alignment: .leading, spacing: 6) {
      Color.clear
        .aspectRatio(aspectRatio, contentMode: .fit)
        .overlay {
          ZStack(alignment: .bottom) {
            NativeMediaArtwork(
              session: session,
              reference: item.poster ?? item.thumb ?? item.backdrop,
              role: .poster,
              maximumWidth: 360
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
            Text("合集")
              .font(.caption2.weight(.bold))
              .foregroundStyle(.white)
              .padding(.horizontal, 6)
              .padding(.vertical, 2.5)
              .background(appearance.accentColor.opacity(0.88), in: Capsule())
              .padding(6)
          }
        }
        .overlay(alignment: .topTrailing) {
          if let count = item.watchState.unplayedEpisodeCount, count > 0 {
            Text(String(count))
              .font(.caption2.weight(.bold).monospacedDigit())
              .foregroundStyle(.white)
              .padding(.horizontal, 6)
              .padding(.vertical, 2.5)
              .background(appearance.accentColor, in: Capsule())
              .padding(6)
          } else if item.watchState.showsWatchedBadge {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(.white, NativeTheme.success)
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
    .accessibilityValue(item.watchState.accessibilityLabel ?? "")
  }

  /// 组合卡片的年份与副标题。
  private func cardSubtitle(_ item: MediaServerBrowseItemDTO) -> String? {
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
        endpoint, as: [MediaServerClientSummary].self, requiring: .init(category: .discovery)
      ).value
    {
      servers = list.filter { policyStore.isMusicEnabled || $0.type?.lowercased() != "navidrome" }
      NativePageDataCache.shared.set(list, for: "mediaserver|clients", session: session)
      if !servers.contains(where: { $0.name == activeServer }),
        let matched =
          servers.first(where: { $0.name.caseInsensitiveCompare(activeServer) == .orderedSame })
          ?? servers.first(where: {
            ($0.type ?? "").caseInsensitiveCompare(activeServer) == .orderedSame
          })
          ?? servers.first
      {
        activeServer = matched.name
        activeServerType = matched.type
        resetFiltersForSwitch()
        if let cachedLibs: [MediaServerLibrarySummary] = NativePageDataCache.shared.get(
          "mediaserver|sync-libraries|\(matched.name)", session: session)
        {
          libraries = cachedLibs.filter { policyStore.policy.allowsMediaType($0.type) }
        }
        serverNormalized = true
      }
    }
    await loadLibrariesForActiveServer(selectFirstIfMissing: false)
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
        endpoint, as: [MediaServerLibrarySummary].self, requiring: .init(category: .discovery)
      ).value
    else { return }
    guard activeServer == requestedServer else { return }
    libraries = list.filter { policyStore.policy.allowsMediaType($0.type) }
    NativePageDataCache.shared.set(list, for: cacheKey, session: session)
    if selectFirstIfMissing, activeLibraryID == nil, let first = libraries.first {
      activeLibraryID = first.libraryID
      activeLibraryName = first.displayName
      activeLibraryType = first.type
      preferences = .restore(key: preferenceKey)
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
        endpoint, as: MediaServerFilterOptionsDTO.self, requiring: .init(category: .discovery)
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
    await policyStore.ensureLoaded()
    guard policyStore.isMusicEnabled || !isMusicLibrary else {
      items = []
      isLoading = false
      return
    }
    let gen = UUID()
    queryGeneration = gen
    isLoading = true
    isLoadingMore = false
    loadFailed = false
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
    defer { if queryGeneration == gen { isLoadingMore = false } }
    do {
      let page = try await fetchBrowsePage(startIndex: start)
      guard !Task.isCancelled, queryGeneration == gen else { return }
      applyBrowsePage(page, startIndex: start, append: true)
    } catch {
      guard !Task.isCancelled, queryGeneration == gen else { return }
      hasMore = false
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
    jumpItemID = anchor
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
      endpoint, as: MediaServerBrowsePageDTO.self, requiring: .init(category: .discovery)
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
        endpoint, as: MediaServerBrowseIndex.self, requiring: .init(category: .discovery)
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

  /// 取消旧字母的请求，先查已展示条目，远处条目只读取目标位置的一页。
  private func jumpToLetter(_ letter: String) {
    let request = indexRequest
    guard indexSnapshot == request, indexEntries.contains(where: { $0.letter == letter }) else {
      return
    }
    jumpTask?.cancel()
    selectedLetter = letter
    indexStatus = nil
    jumpTask = Task {
      do {
        for attempt in 0..<2 {
          try Task.checkCancellation()
          guard request == indexRequest,
            let entry = indexEntries.first(where: { $0.letter == letter })
          else { break }
          if items.contains(where: { $0.itemId == entry.itemID }) {
            jumpItemID = entry.itemID
            return
          }
          if attempt == 0 { try await Task.sleep(for: .milliseconds(110)) }
          let start = entry.offset / pageSize * pageSize
          let page = try await fetchBrowsePage(startIndex: start)
          try Task.checkCancellation()
          guard request == indexRequest else { return }
          if page.items.contains(where: { $0.itemId == entry.itemID }) {
            queryGeneration = UUID()
            isLoading = false
            isLoadingMore = false
            loadFailed = false
            applyBrowsePage(page, startIndex: start, append: false)
            jumpItemID = entry.itemID
            return
          }
          if attempt == 0 { await loadIndex(request, refresh: true) }
        }
      } catch {
        guard !Task.isCancelled else { return }
      }
      guard request == indexRequest else { return }
      indexStatus = L10n.text("无法定位到此字母")
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { indexStatus = nil }
    }
  }
}

/// 媒体库名称排序时的右侧字母索引，支持点击、连续划动和辅助功能。
private struct NativeMediaLibraryAlphabet: View {
  let available: Set<String>
  let selected: String?
  let onSelect: (String) -> Void
  @State private var dragLetter: String?
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  private let letters = ["#"] + "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)

  var body: some View {
    GeometryReader { geometry in
      let rowHeight = min(13, max(0, geometry.size.height) / CGFloat(letters.count))
      VStack(spacing: 0) {
        ForEach(letters, id: \.self) { letter in
          Button {
            onSelect(letter)
          } label: {
            Text(letter)
              .font(.system(size: min(10, max(6, rowHeight - 2)), weight: .semibold))
              .foregroundStyle(letter == selected ? Color.white : Color.primary)
              .shadow(color: colorScheme == .dark ? .black : .white, radius: 1)
              .frame(width: 14, height: rowHeight)
              .background(letter == selected ? appearance.accentColor : Color.clear, in: Capsule())
              .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!available.contains(letter))
          .opacity(available.contains(letter) ? 1 : 0.32)
          .accessibilityHidden(!available.contains(letter))
          .accessibilityIdentifier("native-mediaserver-index-\(letter)")
        }
      }
      .contentShape(Rectangle())
      .simultaneousGesture(
        DragGesture(minimumDistance: 4)
          .onChanged { updateDrag($0.location.y, rowHeight: rowHeight) }
          .onEnded { _ in dragLetter = nil }
      )
      .frame(maxHeight: .infinity)
    }
  }

  /// 只有手指进入新的可用字母才提交跳转。
  private func updateDrag(_ y: CGFloat, rowHeight: CGFloat) {
    guard rowHeight > 0, y >= 0, y < rowHeight * CGFloat(letters.count) else { return }
    let letter = letters[Int(y / rowHeight)]
    guard available.contains(letter), dragLetter != letter else { return }
    dragLetter = letter
    onSelect(letter)
  }
}
