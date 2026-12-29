import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生下载管理页：参照深色渐变玻璃任务横卡，直连 MoviePilot 下载器查询与启停删控制。
@MainActor
struct NativeDownloadsPage: View {
  /// 下载列表状态筛选。
  private enum StatusFilter: String, CaseIterable, Identifiable {
    case all = "全部任务"
    case active = "进行中"
    case paused = "已暂停"
    var id: String { rawValue }
  }

  /// 任务排序方式。
  private enum SortMode: String, CaseIterable, Identifiable {
    case defaultOrder = "默认顺序"
    case progressDesc = "进度从高到低"
    case sizeDesc = "体积从大到小"
    case titleAsc = "名称排序"
    var id: String { rawValue }
  }

  let session: NativeSession
  let currentLanguage: AppLanguage

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme
  @State private var clients: [NativeDownloaderClient] = []
  @State private var selectedClient: String?
  @State private var tasks: [NativeDownloadTask] = []
  @State private var statusFilter: StatusFilter = .all
  @State private var sortMode: SortMode = .defaultOrder
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var attempt = 0
  @State private var mutatingID: String?
  @State private var editing: NativeDownloadTask?
  @State private var loadGeneration = 0
  @State private var pendingDelete: NativeDownloadTask?
  @State private var feedback: NativeDownloadFeedback?
  @State private var containerWidth: CGFloat = 0
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Namespace private var detailZoomNamespace

  /// 按当前实例选择的界面语言读取固定文案。
  private func t(_ key: String) -> String { L10n.text(key, language: currentLanguage) }

  /// 连续紫玫瑰渐变背景、下载器筛选胶囊、16:9 缩略图进度玻璃卡与原生刷新工具栏。
  var body: some View {
    let resolvedWidth = NativeDeviceLayout.resolvedContainerWidth(containerWidth)
    let columnCount = NativeDeviceLayout.cardGridCount(
      for: resolvedWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if clients.count > 1 {
            clientFilterBar
          }
          if let feedback {
            feedbackBanner(feedback)
          }
          if isLoading && tasks.isEmpty {
            NativeCardListSkeletonView(
              count: columnCount * 3,
              style: .downloadCard,
              columns: columnCount,
              spacing: 14
            )
            .transition(.opacity)
          } else if loadFailed && tasks.isEmpty {
            failureCard
          } else if displayedTasks.isEmpty {
            emptyCard
          } else {
            let gridColumns = Array(
              repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columnCount)
            LazyVGrid(columns: gridColumns, spacing: 14) {
              ForEach(displayedTasks) { task in
                downloadRow(task)
              }
            }
          }
        }
        .frame(maxWidth: resolvedWidth >= 740 ? 1180 : 820)
        .padding(.horizontal, NativeDeviceLayout.horizontalMargin(for: resolvedWidth))
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .nativeTrackContainerWidth($containerWidth)
      .scrollIndicators(.hidden)
      .refreshable { await load(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-downloads-scroll")
    }
    .navigationTitle(t("正在下载"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Section(t("任务状态")) {
            ForEach(StatusFilter.allCases) { option in
              Button {
                statusFilter = option
              } label: {
                if statusFilter == option {
                  Label(t(option.rawValue), systemImage: "checkmark")
                } else {
                  Text(t(option.rawValue))
                }
              }
            }
          }
          Section(t("排序方式")) {
            ForEach(SortMode.allCases) { option in
              Button {
                sortMode = option
              } label: {
                if sortMode == option {
                  Label(t(option.rawValue), systemImage: "checkmark")
                } else {
                  Text(t(option.rawValue))
                }
              }
            }
          }
        } label: {
          Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .tint(.primary)
        .accessibilityLabel(t("筛选与排序"))
        .accessibilityIdentifier("native-downloads-filter-menu")
      }
    }
    .task(id: "\(attempt)|\(selectedClient ?? "")") {
      await load(forceRefresh: true)
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(4))
        guard !Task.isCancelled else { break }
        await load(forceRefresh: true, silent: true)
      }
    }
    .sheet(item: $editing, onDismiss: { attempt += 1 }) { task in
      if let target = task.settingsTarget {
        NativeTaskSettingsSheet(
          session: session, target: target, title: task.displayTitle(language: currentLanguage),
          currentLanguage: currentLanguage
        ) {
          feedback = NativeDownloadFeedback(isError: false, message: "已更新下载任务。")
        }
      }
    }
    .alert(
      t("删除下载任务"),
      isPresented: Binding(
        get: { pendingDelete != nil },
        set: { if !$0 { pendingDelete = nil } }
      ),
      presenting: pendingDelete
    ) { task in
      Button(t("删除任务与文件"), role: .destructive) {
        Task { await deleteTask(task) }
      }
      Button(t("取消"), role: .cancel) {}
    } message: { task in
      Text(
        String(
          format: t("确认删除「%@」及其下载文件吗？此操作无法撤销。"),
          task.displayTitle(language: currentLanguage)))
    }
  }

  /// 按所选状态筛选与排序后的下载任务列表。
  private var displayedTasks: [NativeDownloadTask] {
    let filtered = tasks.filter { task in
      switch statusFilter {
      case .all: true
      case .active: !task.isPaused
      case .paused: task.isPaused
      }
    }
    switch sortMode {
    case .defaultOrder:
      return filtered
    case .progressDesc:
      return filtered.sorted { ($0.progress ?? 0) > ($1.progress ?? 0) }
    case .sizeDesc:
      return filtered.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
    case .titleAsc:
      return filtered.sorted {
        $0.displayTitle(language: currentLanguage).localizedStandardCompare(
          $1.displayTitle(language: currentLanguage)) == .orderedAscending
      }
    }
  }

  /// 同时核对管理权限和正在下载功能权限。
  private var canManage: Bool {
    session.user.allows(downloadManagement)
  }

  /// 多下载器横向筛选胶囊。
  private var clientFilterBar: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        filterChip(title: t("全部下载器"), selected: selectedClient == nil) {
          selectedClient = nil
        }
        ForEach(clients) { client in
          filterChip(title: client.name, selected: selectedClient == client.name) {
            selectedClient = client.name
          }
        }
      }
    }
    .scrollIndicators(.hidden)
  }

  /// 单枚半透明筛选胶囊。
  private func filterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View
  {
    Button(action: action) {
      Text(title)
        .font(.subheadline.weight(selected ? .semibold : .regular))
        .foregroundStyle(.primary.opacity(selected ? 0.98 : 0.78))
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background {
          Capsule()
            .fill(selected ? NativeTheme.brand.opacity(0.18) : NativeTheme.chipFill)
            .overlay {
              Capsule().strokeBorder(.primary.opacity(selected ? 0.28 : 0.14), lineWidth: 0.6)
            }
        }
        .frame(minHeight: 38)
    }
    .buttonStyle(.plain)
  }

  /// 下载任务玻璃横卡：上方缩略图与完整标题/下载器信息，中部全宽速率与流光进度条，底部体积/剩余时间与快捷控制。
  private func downloadRow(_ task: NativeDownloadTask) -> some View {
    let artworkURL = NativeMediaDetailPage.resolveArtwork(
      task.media?.backdrop ?? task.media?.image ?? task.media?.poster,
      source: task.media?.mediaSource ?? "themoviedb")
    let isMutating = mutatingID == task.id
    let progressTint: Color = task.isPaused ? NativeTheme.badgeMutedText : appearance.accentColor
    let zoomSourceID = "download|\(task.id)"
    return CinematicPanel(padding: 13) {
      VStack(alignment: .leading, spacing: 11) {
        HStack(alignment: .top, spacing: 12) {
          Group {
            if let identity = task.detailIdentity {
              NavigationLink {
                NativeMediaDetailPage(session: session, identity: identity)
                  .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
              } label: {
                thumbnail(url: artworkURL, isPaused: task.isPaused)
                  .nativeMediaZoomSource(
                    id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 11)
              }
              .buttonStyle(.plain)
            } else {
              thumbnail(url: artworkURL, isPaused: task.isPaused)
            }
          }
          VStack(alignment: .leading, spacing: 6) {
            if let identity = task.detailIdentity {
              NavigationLink {
                NativeMediaDetailPage(session: session, identity: identity)
                  .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
              } label: {
                Text(task.displayTitle(language: currentLanguage))
                  .font(.headline)
                  .foregroundStyle(.primary)
                  .lineLimit(2)
                  .multilineTextAlignment(.leading)
              }
              .buttonStyle(.plain)
            } else {
              Text(task.displayTitle(language: currentLanguage))
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            }
            HStack(spacing: 6) {
              if let downloader = task.downloader, !downloader.isEmpty {
                HStack(spacing: 4) {
                  NativeBrandIcon(
                    kind: .downloader, type: downloader, size: 14, cornerRadius: 3.5)
                  Text(downloader)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary.opacity(0.86))
                    .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background {
                  Capsule()
                    .fill(.primary.opacity(colorScheme == .dark ? 0.11 : 0.08))
                    .overlay {
                      Capsule().strokeBorder(.primary.opacity(0.14), lineWidth: 0.5)
                    }
                }
              }
              if let sourceLabel = task.sourceSummary(language: currentLanguage) {
                Text(sourceLabel)
                  .font(.caption)
                  .foregroundStyle(.primary.opacity(0.64))
                  .lineLimit(1)
                  .truncationMode(.tail)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }

        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            if task.isPaused {
              HStack(spacing: 4) {
                Image(systemName: "pause.circle.fill")
                  .font(.caption)
                Text(t("已暂停"))
                  .font(.caption.weight(.medium))
              }
              .foregroundStyle(NativeTheme.badgeMutedText)
            } else {
              HStack(spacing: 10) {
                HStack(spacing: 3) {
                  Image(systemName: "arrow.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(appearance.accentColor)
                  Text(task.formattedDownSpeed)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.90))
                }
                HStack(spacing: 3) {
                  Image(systemName: "arrow.up")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.46))
                  Text(task.formattedUpSpeed)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.58))
                }
              }
              .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(task.percentText)
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(.primary.opacity(task.isPaused ? 0.58 : 0.94))
          }

          GeometryReader { bar in
            let fillWidth =
              task.clampedProgress > 0
              ? max(bar.size.width * task.clampedProgress, 6)
              : 0
            ZStack(alignment: .leading) {
              Capsule()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
              if fillWidth > 0 {
                Capsule()
                  .fill(
                    LinearGradient(
                      colors: [progressTint.opacity(0.74), progressTint],
                      startPoint: .leading,
                      endPoint: .trailing
                    )
                  )
                  .frame(width: min(fillWidth, bar.size.width))
              }
            }
          }
          .frame(height: 5.5)
        }

        HStack(alignment: .center, spacing: 8) {
          Text(task.footerMetaLine(language: currentLanguage))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.primary.opacity(0.62))
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 6)
          if canManage && task.actionable {
            HStack(spacing: 4) {
              Button {
                Task { await toggleTaskState(task) }
              } label: {
                HStack(spacing: 4) {
                  if isMutating {
                    ProgressView().controlSize(.mini).tint(.primary)
                  } else {
                    Image(systemName: task.isPaused ? "play.fill" : "pause.fill")
                      .font(.caption2.weight(.semibold))
                  }
                  Text(t(task.isPaused ? "继续" : "暂停"))
                    .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background {
                  Capsule()
                    .fill(.primary.opacity(colorScheme == .dark ? 0.14 : 0.09))
                    .overlay {
                      Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.6)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .disabled(mutatingID != nil)
              .accessibilityIdentifier("native-download-toggle-\(task.hash)")

              Menu {
                if task.settingsTarget != nil {
                  Button {
                    editing = task
                  } label: {
                    Label(t("任务设置"), systemImage: "slider.horizontal.3")
                  }
                }
                Button(role: .destructive) {
                  pendingDelete = task
                } label: {
                  Label(t("删除任务"), systemImage: "trash")
                }
              } label: {
                Image(systemName: "ellipsis")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary.opacity(0.78))
                  .frame(minWidth: 44, minHeight: 44)
                  .background {
                    Circle()
                      .fill(.primary.opacity(colorScheme == .dark ? 0.11 : 0.07))
                      .frame(width: 32, height: 32)
                  }
                  .contentShape(Rectangle())
              }
              .disabled(mutatingID != nil)
              .accessibilityLabel(t("更多任务操作"))
              .accessibilityIdentifier("native-download-more-\(task.hash)")
            }
            .padding(.vertical, -6)
          }
        }
      }
    }
    .contextMenu {
      if canManage && task.actionable && mutatingID == nil {
        if task.settingsTarget != nil {
          Button {
            editing = task
          } label: {
            Label(t("任务设置"), systemImage: "slider.horizontal.3")
          }
        }
        Button(role: .destructive) {
          pendingDelete = task
        } label: {
          Label(t("删除任务"), systemImage: "trash")
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-download-card-\(task.hash)")
  }

  /// 16:9 紧凑剧照缩略图，避免挤压标题区域，仅在暂停态展示柔和居中状态徽章。
  private func thumbnail(url: String?, isPaused: Bool) -> some View {
    ZStack {
      NativeMediaArtwork(
        session: session, reference: url, role: .continueWatching, maximumWidth: 320
      )
      .frame(width: 92, height: 56)
      .clipped()
      if isPaused {
        Color.black.opacity(0.38)
        Image(systemName: "pause.fill")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(.white.opacity(0.92))
          .padding(7)
          .background(.black.opacity(0.45), in: Circle())
      }
    }
    .frame(width: 92, height: 56)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(.primary.opacity(0.14), lineWidth: 0.6)
    }
  }

  /// 操作结果轻量提示条。
  private func feedbackBanner(_ feedback: NativeDownloadFeedback) -> some View {
    CinematicPanel(padding: 11) {
      HStack(spacing: 10) {
        Image(
          systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(feedback.isError ? .orange : NativeTheme.success)
        Text(t(feedback.message)).font(.subheadline).foregroundStyle(.primary.opacity(0.92))
        Spacer(minLength: 0)
        Button {
          self.feedback = nil
        } label: {
          Image(systemName: "xmark").font(.caption.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.65))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("关闭提示"))
      }
    }
    .accessibilityIdentifier("native-downloads-feedback")
  }

  /// 当前无活跃下载时的空态卡片，提供重置筛选或立即刷新引导。
  private var emptyCard: some View {
    let hasActiveFilter = statusFilter != .all || selectedClient != nil
    return CinematicPanel {
      VStack(spacing: 12) {
        Image(systemName: "arrow.down.circle")
          .font(.largeTitle)
          .foregroundStyle(.primary.opacity(0.55))
        Text(t(hasActiveFilter ? "当前筛选下没有匹配的下载任务" : "当前没有正在下载的任务"))
          .font(.headline)
        Text(t(hasActiveFilter ? "可以清除筛选条件查看全部下载器队列。" : "新添加的种子或订阅下载会实时显示在这里。"))
          .font(.footnote)
          .foregroundStyle(.primary.opacity(0.65))
          .multilineTextAlignment(.center)
        HStack(spacing: 10) {
          if hasActiveFilter {
            Button {
              statusFilter = .all
              selectedClient = nil
            } label: {
              Label(t("清除筛选"), systemImage: "line.3.horizontal.decrease.circle")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(NativeTheme.chipFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-downloads-reset-filter")
          }
          Button {
            attempt += 1
          } label: {
            Label(t("刷新队列"), systemImage: "arrow.clockwise")
              .font(.subheadline.weight(.semibold))
              .padding(.horizontal, 14)
              .frame(minHeight: 44)
              .background(appearance.accentColor.opacity(0.16), in: Capsule())
              .foregroundStyle(appearance.accentColor)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-downloads-empty-refresh")
        }
        .padding(.top, 2)
      }
      .frame(maxWidth: .infinity, minHeight: 164)
    }
    .accessibilityIdentifier("native-downloads-empty")
  }

  /// 读取失败回退卡片。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label(t("暂时无法读取下载任务"), systemImage: "exclamationmark.triangle").font(.headline)
        Button(t("重试")) { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-downloads-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 并行拉取已启用下载器清单与活跃任务列表；先展示缓存快照消除闪烁，同时始终拉取最新实时下载队列。
  private func load(forceRefresh: Bool = false, silent: Bool = false) async {
    guard mutatingID == nil, editing == nil else { return }
    loadGeneration += 1
    let generation = loadGeneration
    let cacheKey = "downloads|\(selectedClient ?? "all")"
    if tasks.isEmpty,
      let cached: (clients: [NativeDownloaderClient], tasks: [NativeDownloadTask]) =
        NativePageDataCache.shared.get(cacheKey, session: session)
    {
      clients = cached.clients
      tasks = cached.tasks
      isLoading = false
      loadFailed = false
    }
    if tasks.isEmpty && !silent { isLoading = true }
    if !silent { loadFailed = false }
    defer { if generation == loadGeneration { isLoading = false } }
    do {
      let shouldFetchClients = !silent || clients.isEmpty
      let query = selectedClient.map { [URLQueryItem(name: "name", value: $0)] } ?? []
      let tasksEndpoint = try APIEndpoint(path: ["download"], query: query, trailingSlash: true)
      async let loadedClients: [NativeDownloaderClient]? =
        shouldFetchClients
        ? (try? await session.request(
          try APIEndpoint(path: ["download", "clients"]),
          as: [NativeDownloaderClient].self
        ).value)
        : nil
      let loadedTasks = try await session.request(
        tasksEndpoint, as: [NativeLossyDownloadTask].self
      ).value.compactMap(\.value)
      let resolvedClients = await loadedClients
      try Task.checkCancellation()
      guard generation == loadGeneration else { return }
      if let resolvedClients { clients = resolvedClients }
      tasks = loadedTasks
      loadFailed = false
      NativePageDataCache.shared.set(
        (clients: clients, tasks: loadedTasks), for: cacheKey, session: session)
    } catch is CancellationError {
      return
    } catch {
      if generation == loadGeneration && tasks.isEmpty && !silent { loadFailed = true }
    }
  }

  /// 显式执行单次启动或暂停请求，完成后重新拉取任务快照。
  private func toggleTaskState(_ task: NativeDownloadTask) async {
    guard canManage, task.actionable, mutatingID == nil, editing == nil else { return }
    loadGeneration += 1
    mutatingID = task.id
    defer { mutatingID = nil }
    let action = task.isPaused ? "start" : "stop"
    do {
      let query = task.downloader.map { [URLQueryItem(name: "name", value: $0)] } ?? []
      let endpoint = try APIEndpoint(path: ["download", action, task.hash], query: query)
      try await session.perform(endpoint, requiring: downloadManagement)
      try Task.checkCancellation()
      feedback = NativeDownloadFeedback(
        isError: false, message: task.isPaused ? "已发送继续下载指令。" : "已发送暂停下载指令。")
      attempt += 1
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeDownloadFeedback(isError: true, message: "更新任务状态失败，请稍后重试。")
    }
  }

  /// 二次确认后单次提交删除任务。
  private func deleteTask(_ task: NativeDownloadTask) async {
    guard canManage, task.actionable, mutatingID == nil, editing == nil else { return }
    loadGeneration += 1
    mutatingID = task.id
    defer { mutatingID = nil }
    do {
      let query = task.downloader.map { [URLQueryItem(name: "name", value: $0)] } ?? []
      let endpoint = try APIEndpoint(
        path: ["download", task.hash], method: .delete, query: query)
      try await session.perform(endpoint, requiring: downloadManagement)
      try Task.checkCancellation()
      tasks.removeAll { $0.id == task.id }
      attempt += 1
      feedback = NativeDownloadFeedback(isError: false, message: "已删除下载任务。")
    } catch is CancellationError {
      return
    } catch {
      feedback = NativeDownloadFeedback(isError: true, message: "删除下载任务失败，请稍后重试。")
    }
  }
}

/// 下载操作提示载体。
private struct NativeDownloadFeedback {
  let isError: Bool
  let message: String
}

/// 下载器客户端基础投影。
private struct NativeDownloaderClient: Decodable, Sendable, Identifiable {
  let name: String
  let type: String?

  /// 下载器名称作为筛选标识。
  var id: String { name }
}

/// 宽容列表元素包装，避免单条任务字段异构导致整个下载列表解码失败。
private struct NativeLossyDownloadTask: Decodable, Sendable {
  let value: NativeDownloadTask?

  /// 单行失败只跳过该任务。
  init(from decoder: Decoder) throws {
    value = try? NativeDownloadTask(from: decoder)
  }
}

/// `GET /api/v1/download/` 单条任务投影（宽容解码后端 `int | list[int] | str` 混合季集与数值字段）。
private struct NativeDownloadTask: Decodable, Sendable, Identifiable {
  /// 任务绑定的媒体摘要信息。
  struct Media: Decodable, Sendable {
    let type: String?
    let title: String?
    let season: String?
    let episode: String?
    let image: String?
    let poster: String?
    let backdrop: String?
    let mediaSource: String?
    let mediaID: String?

    /// 对应 `DownloaderTorrent.media` 字段。
    private enum CodingKeys: String, CodingKey {
      case type
      case title
      case season
      case episode
      case image
      case poster
      case backdrop
      case mediaSource = "media_source"
      case mediaID = "media_id"
    }

    /// 兼容数字及字符串媒体身份。
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      type = try? c.decodeIfPresent(String.self, forKey: .type)
      title = try? c.decodeIfPresent(String.self, forKey: .title)
      season = Self.decodeSeasonEpisode(c, forKey: .season, prefix: "S")
      episode = Self.decodeSeasonEpisode(c, forKey: .episode, prefix: "E")
      image = try? c.decodeIfPresent(String.self, forKey: .image)
      poster = try? c.decodeIfPresent(String.self, forKey: .poster)
      backdrop = try? c.decodeIfPresent(String.self, forKey: .backdrop)
      mediaSource = try? c.decodeIfPresent(String.self, forKey: .mediaSource)
      if let s = try? c.decodeIfPresent(String.self, forKey: .mediaID) {
        mediaID = s
      } else if let n = try? c.decodeIfPresent(Int64.self, forKey: .mediaID) {
        mediaID = String(n)
      } else {
        mediaID = nil
      }
    }

    /// 将季、集的数字、列表和预格式化内容统一为展示文本。
    private static func decodeSeasonEpisode(
      _ container: KeyedDecodingContainer<CodingKeys>,
      forKey key: CodingKeys,
      prefix: String
    ) -> String? {
      if let text = try? container.decodeIfPresent(String.self, forKey: key) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
      }
      if let num = try? container.decodeIfPresent(Int.self, forKey: key) {
        return String(format: "%@%02d", prefix, num)
      }
      if let list = try? container.decodeIfPresent([Int].self, forKey: key), !list.isEmpty {
        let sorted = list.sorted()
        if sorted.count == 1 {
          return String(format: "%@%02d", prefix, sorted[0])
        }
        return String(format: "%@%02d-%@%02d", prefix, sorted.first!, prefix, sorted.last!)
      }
      if let strList = try? container.decodeIfPresent([String].self, forKey: key) {
        let joined = strList.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
          .joined(separator: ",")
        return joined.isEmpty ? nil : joined
      }
      return nil
    }
  }

  let downloader: String?
  let hash: String
  let actionable: Bool
  let settingsTarget: DownloadTaskTarget?
  let title: String?
  let name: String?
  let year: String?
  let seasonEpisode: String?
  let siteName: String?
  let size: Double?
  let progress: Double?
  let state: String?
  let upspeed: String?
  let dlspeed: String?
  let leftTime: String?
  let media: Media?

  /// 只有服务器提供的任务身份可用于操作。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    downloader = try? c.decodeIfPresent(String.self, forKey: .downloader)
    title = try? c.decodeIfPresent(String.self, forKey: .title)
    name = try? c.decodeIfPresent(String.self, forKey: .name)
    let rawHash = (try? c.decodeIfPresent(String.self, forKey: .hash))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    settingsTarget = DownloadTaskTarget(downloader: downloader, hash: rawHash)
    actionable =
      rawHash?.isEmpty == false
      && downloader?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    if let rawHash, !rawHash.isEmpty {
      hash = rawHash
    } else {
      hash = "\(downloader ?? "")|\(title ?? name ?? UUID().uuidString)"
    }
    if let y = try? c.decodeIfPresent(String.self, forKey: .year) {
      year = y
    } else if let yInt = try? c.decodeIfPresent(Int.self, forKey: .year) {
      year = String(yInt)
    } else {
      year = nil
    }
    seasonEpisode = try? c.decodeIfPresent(String.self, forKey: .seasonEpisode)
    siteName = try? c.decodeIfPresent(String.self, forKey: .siteName)
    if let s = try? c.decodeIfPresent(Double.self, forKey: .size) {
      size = s
    } else if let sStr = try? c.decodeIfPresent(String.self, forKey: .size), let s = Double(sStr) {
      size = s
    } else {
      size = nil
    }
    if let p = try? c.decodeIfPresent(Double.self, forKey: .progress) {
      progress = p
    } else if let pStr = try? c.decodeIfPresent(String.self, forKey: .progress),
      let p = Double(pStr)
    {
      progress = p
    } else {
      progress = nil
    }
    state = try? c.decodeIfPresent(String.self, forKey: .state)
    upspeed = Self.decodeSpeedString(c, forKey: .upspeed)
    dlspeed = Self.decodeSpeedString(c, forKey: .dlspeed)
    leftTime = try? c.decodeIfPresent(String.self, forKey: .leftTime)
    media = try? c.decodeIfPresent(Media.self, forKey: .media)
  }

  /// 将旧版本数值速率和当前格式化速率统一为展示文本。
  private static func decodeSpeedString(
    _ container: KeyedDecodingContainer<CodingKeys>,
    forKey key: CodingKeys
  ) -> String? {
    if let text = try? container.decodeIfPresent(String.self, forKey: key) {
      return text
    }
    if let bytesPerSec = try? container.decodeIfPresent(Double.self, forKey: key) {
      return bytesPerSec <= 0 ? "0B" : Self.formatBytes(bytesPerSec)
    }
    return nil
  }

  /// 同哈希可同时存在于不同实例，显示、进度和删除均按组合身份定位。
  var id: String { "\(downloader ?? "")|\(hash)" }

  /// 是否处于暂停状态。
  var isPaused: Bool {
    let normalized = (state ?? "").lowercased()
    return normalized == "unavailable" || normalized.contains("pause")
      || normalized.contains("stop")
  }

  /// 0...1 范围内的进度值。
  var clampedProgress: Double {
    let raw = progress ?? 0
    let fraction = raw > 1 ? raw / 100.0 : raw
    return min(max(fraction, 0), 1)
  }

  /// 优先展示识别后的作品名与季集。
  func displayTitle(language: AppLanguage) -> String {
    let base =
      media?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
      ?? name?.trimmingCharacters(in: .whitespacesAndNewlines)
      ?? title?.trimmingCharacters(in: .whitespacesAndNewlines)
      ?? L10n.text("未知任务", language: language)
    let suffix = [media?.season ?? seasonEpisode, media?.episode]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    return suffix.isEmpty ? base : "\(base) \(suffix)"
  }

  /// 标题下方的站点与年份补充摘要。
  func sourceSummary(language: AppLanguage) -> String? {
    var parts: [String] = []
    if let siteName, !siteName.isEmpty { parts.append(siteName) }
    if let year, !year.isEmpty { parts.append(year) }
    if parts.isEmpty, let rawTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawTitle.isEmpty, rawTitle != displayTitle(language: language)
    {
      return rawTitle
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// 右侧进度百分比文案。
  var percentText: String {
    String(format: "%.1f%%", clampedProgress * 100)
  }

  /// 底部体积与剩余时间汇总（展示已下 / 总大小及预计剩余时间）。
  func footerMetaLine(language: AppLanguage) -> String {
    var parts: [String] = []
    if let size, size > 0 {
      let downloaded = size * clampedProgress
      parts.append("\(Self.formatBytes(downloaded)) / \(Self.formatBytes(size))")
    }
    if !isPaused, let leftTime, !leftTime.isEmpty {
      parts.append(String(format: L10n.text("剩余时间 %@", language: language), leftTime))
    }
    if parts.isEmpty {
      return L10n.text(isPaused ? "已暂停" : "队列中", language: language)
    }
    return parts.joined(separator: " · ")
  }

  /// 格式化下载速率（兼容已带 `/s` 后缀的字符串）。
  var formattedDownSpeed: String {
    Self.normalizeRate(dlspeed)
  }

  /// 格式化上传速率（兼容已带 `/s` 后缀的字符串）。
  var formattedUpSpeed: String {
    Self.normalizeRate(upspeed)
  }

  /// 仅在原始速率缺少单位时补上每秒后缀。
  private static func normalizeRate(_ raw: String?) -> String {
    let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "0B/s" }
    if trimmed.lowercased().hasSuffix("/s") {
      return trimmed
    }
    return "\(trimmed)/s"
  }

  /// 仅当任务绑定有效影视主身份时提供详情跳转。
  var detailIdentity: NativeMediaIdentity? {
    guard let media, let source = media.mediaSource, !source.isEmpty,
      let mediaID = media.mediaID, !mediaID.isEmpty,
      let type = media.type, ["电影", "电视剧"].contains(type)
    else { return nil }
    return NativeMediaIdentity(source: source, mediaID: mediaID, type: type)
  }

  /// 格式化字节数为人类可读体积。
  private static func formatBytes(_ bytes: Double) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = bytes
    var index = 0
    while value >= 1024 && index < units.count - 1 {
      value /= 1024
      index += 1
    }
    return String(format: "%.1f %@", value, units[index])
  }

  /// 对应后端 `DownloaderTorrent` 字段。
  private enum CodingKeys: String, CodingKey {
    case downloader
    case hash
    case title
    case name
    case year
    case seasonEpisode = "season_episode"
    case siteName = "site_name"
    case size
    case progress
    case state
    case upspeed
    case dlspeed
    case leftTime = "left_time"
    case media
  }
}

/// 卡片、编辑器和写入请求共用当前账号的权限要求。
private let downloadManagement = PermissionRequirement(
  category: .manage, feature: "manage.downloading")

/// 由任务卡片进入的原生半屏编辑器。预览与保存使用独立动作，禁止并发写入。
@MainActor
private struct NativeTaskSettingsSheet: View {
  let session: NativeSession
  let target: DownloadTaskTarget
  let title: String
  let currentLanguage: AppLanguage
  let onSaved: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var model: DownloadTaskSettings?
  @State private var busy = false
  @State private var message = ""
  @State private var category = ""
  @State private var rename = false
  @State private var preview: DownloadSourcePlan?
  @State private var attempt = 0
  @FocusState private var focused: Bool

  /// 设置弹窗实时消费与下载列表相同的语言选择。
  private func t(_ key: String) -> String { L10n.text(key, language: currentLanguage) }

  /// 沿用设置页的标题栏、玻璃面板和原生表单，失败时保留当前输入。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        VStack(spacing: 0) {
          if !message.isEmpty {
            Text(message).font(.callout).foregroundStyle(.red)
              .padding(.horizontal).padding(.top, 10)
              .accessibilityIdentifier("native-task-feedback")
          }
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              Text(title).font(.headline).lineLimit(2)
              Text(target.downloader).font(.subheadline).foregroundStyle(.secondary)
              if let model {
                if model.client == .unknown {
                  Text(t("此下载器暂不支持高级设置")).foregroundStyle(.secondary)
                } else {
                  fields(model)
                }
              } else if !busy && !message.isEmpty {
                Button(t("重新读取")) { attempt += 1 }
              }
            }
            .frame(maxWidth: 680, alignment: .leading).padding()
            .disabled(busy)
          }
          .scrollDismissesKeyboard(.interactively)
          .accessibilityIdentifier("native-task-editor")
        }
      }
      .navigationTitle(t("任务设置")).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button(t("关闭")) { dismiss() }.disabled(busy).accessibilityIdentifier("native-task-close")
        }
        ToolbarItem(placement: .topBarTrailing) {
          if busy {
            ProgressView()
          } else {
            Button(t("保存")) { Task { await save() } }
              .disabled((try? model?.submission()) == nil)
              .accessibilityIdentifier("native-task-save")
          }
        }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button(t("完成")) { focused = false }
        }
      }
    }
    .nativeGlassSheet()
    .interactiveDismissDisabled(busy)
    .task(id: attempt) { await load() }
  }

  /// 按公开下载器类型只展示可用选项，限速始终与服务端同单位。
  @ViewBuilder private func fields(_ current: DownloadTaskSettings) -> some View {
    Text(t("速度与做种")).font(.subheadline).foregroundStyle(.secondary)
    CinematicPanel(padding: 14) {
      VStack(spacing: 12) {
        input(.download, "下载限速", hint: "0 不限速")
        Divider()
        input(.upload, "上传限速", hint: "0 不限速")
        if current.supports(.ratio) {
          Divider()
          input(.ratio, "分享率上限", hint: "留空不修改")
          Divider()
          input(.minutes, "做种时长", hint: "留空不修改")
        }
      }
    }
    Text(t("保存位置与分类")).font(.subheadline).foregroundStyle(.secondary)
    CinematicPanel(padding: 14) {
      VStack(alignment: .leading, spacing: 12) {
        input(.path, "保存路径", hint: "下载器路径")
        if current.supports(.category) {
          Divider()
          input(.category, "下载器分类", hint: "qBittorrent")
        }
        Divider()
        classification(current)
      }
    }
    Text(t("追加内容")).font(.subheadline).foregroundStyle(.secondary)
    CinematicPanel(padding: 14) {
      VStack(spacing: 12) {
        input(.tags, "新增标签", hint: "逗号或换行分隔")
        if current.supports(.trackers) {
          Divider()
          input(.trackers, "新增 Tracker", hint: "每行一个地址")
        }
      }
    }
  }

  /// 输入与错误提示紧邻，编辑保存位置时作废归类预览。
  private func input(_ field: DownloadTaskSettings.Field, _ label: String, hint: String)
    -> some View
  {
    let multi = field == .tags || field == .trackers
    let text = Binding<String>(
      get: { model?.draft[field] ?? "" },
      set: { value in
        guard !busy else { return }
        model?.draft[field] = value
        if field == .path { preview = nil }
      })
    return VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(t(label)).fixedSize(horizontal: false, vertical: true)
        TextField(t(hint), text: text, axis: multi ? .vertical : .horizontal)
          .lineLimit(multi ? 1...5 : 1...1).multilineTextAlignment(.trailing)
          .autocorrectionDisabled().textInputAutocapitalization(.never).focused($focused)
          .accessibilityLabel(t(label)).accessibilityIdentifier("native-task-\(field.rawValue)")
        if field == .download || field == .upload || field == .minutes {
          Text(field == .minutes ? t("分钟") : "KB/s").font(.footnote).foregroundStyle(.secondary)
            .fixedSize()
        }
      }
      if let problem = model?.problem(field) {
        Text(t(problem)).font(.caption).foregroundStyle(.red)
      }
    }
  }

  /// 显式展示移动和重命名目标，用户再次确认后才执行。
  @ViewBuilder private func classification(_ current: DownloadTaskSettings) -> some View {
    HStack(spacing: 10) {
      Text(t("媒体分类"))
        .fixedSize(horizontal: false, vertical: true)
      TextField(t("自动识别"), text: $category)
        .multilineTextAlignment(.trailing)
        .focused($focused).onChange(of: category) { _ in preview = nil }
        .accessibilityLabel(t("手动媒体分类（可选）"))
        .accessibilityIdentifier("native-task-media-category")
    }
    if current.client == .qbittorrent {
      Toggle(t("智能重命名根目录"), isOn: $rename).onChange(of: rename) { _ in preview = nil }
    }
    Button(t("预览来源分类")) { Task { await classify(nil) } }
      .disabled(current.pathEdited).accessibilityIdentifier("native-task-preview")
    if current.pathEdited {
      Text(t("请先保存或撤销手动修改的路径")).font(.caption).foregroundStyle(.secondary)
    }
    if let preview {
      let report = preview.report
      VStack(alignment: .leading, spacing: 6) {
        if let value = report.category { Text(String(format: t("分类：%@"), value)) }
        Text(String(format: t("当前：%@"), report.currentSavePath))
        Text(String(format: t("目标：%@"), report.targetSavePath))
          .accessibilityIdentifier("native-task-target")
        if rename, let root = report.proposedRootName { Text(String(format: t("根目录：%@"), root)) }
      }.font(.footnote).textSelection(.enabled)
      if report.changed {
        Button(t("确认执行来源分类")) { Task { await classify(preview) } }
          .accessibilityIdentifier("native-task-execute")
      } else {
        Text(t("目录无需调整")).font(.caption)
      }
    }
  }

  /// 在同一登录代次重读实例目录和任务，任何一项失败都不开放空表单。
  private func load() async {
    guard !busy else { return }
    busy = true
    message = ""
    defer { busy = false }
    do {
      let clients = try await session.request(
        APIEndpoint(path: ["download", "clients"]), as: [[String: JSONValue]].self,
        requiring: downloadManagement
      ).value
      let rows = try await session.request(
        target.listEndpoint(), as: [[String: JSONValue]].self, requiring: downloadManagement
      ).value
      model = try DownloadTaskSettings(target: target, clients: clients, tasks: rows)
    } catch { message = t("无法确认任务设置，请刷新后重试") }
  }

  /// 只重试未获成功回执的项目，整体业务失败时也处理已完成项。
  private func save() async {
    guard !busy, var current = model, let patch = try? current.submission() else { return }
    busy = true
    focused = false
    preview = nil
    defer { busy = false }
    do {
      let receipt = try await session.request(
        patch.endpoint, as: DownloadTaskSettings.Receipt.self, requiring: downloadManagement
      ).value
      let failures = try current.accept(receipt, for: patch)
      model = current
      if failures.isEmpty {
        onSaved()
        dismiss()
      } else {
        let names = [
          "tags": "标签", "trackers": "Tracker", "save_path": "保存路径", "category": "分类",
          "limits": "限速与做种",
        ]
        let operations = failures.compactMap { names[$0].map(t) }
        let formatter = ListFormatter()
        formatter.locale = Locale(identifier: currentLanguage.rawValue)
        let list = formatter.string(from: operations) ?? operations.joined(separator: ", ")
        message = String(format: t("%@ 未保存，请重试"), list)
      }
    } catch { message = t("未能确认保存结果，请检查任务后重试") }
  }

  /// 预览条件改变、保存路径冲突或执行失败后均需重新预览。
  private func classify(_ plan: DownloadSourcePlan?) async {
    guard !busy, var current = model, !current.pathEdited, plan == nil || plan == preview else {
      return
    }
    busy = true
    focused = false
    message = ""
    preview = nil
    defer { busy = false }
    do {
      let endpoint = try DownloadSourcePlan.endpoint(
        target: target, category: category, rename: rename, confirming: plan)
      let report = try await session.request(
        endpoint, as: DownloadSourcePlan.Report.self, requiring: downloadManagement
      ).value
      if let plan {
        try current.accept(report, for: plan)
        model = current
        onSaved()
        if (try? current.submission()) == nil
          && !DownloadTaskSettings.Field.allCases.contains(where: { current.problem($0) != nil })
        {
          dismiss()
        }
      } else {
        preview = try DownloadSourcePlan(
          target: target, category: category, rename: rename, report: report)
      }
    } catch { message = t("未能确认归类结果，请检查任务后重新预览") }
  }
}
