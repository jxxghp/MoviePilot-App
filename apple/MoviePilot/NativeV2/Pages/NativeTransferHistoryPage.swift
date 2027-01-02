import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit

/// 整理历史及其弹窗的文案随当前实例切换。
private struct NativeTransferHistoryStrings {
  let language: AppLanguage

  /// 翻译固定文案，记录名称与路径仅作为格式值。
  func callAsFunction(_ key: String, _ arguments: CVarArg...) -> String {
    let text = L10n.text(key, language: language)
    guard !arguments.isEmpty else { return text }
    return String(format: text, locale: Locale(identifier: language.rawValue), arguments: arguments)
  }
}

/// 原生整理历史页：分页查询整理记录、Web 风格源→目标紧凑路径卡片、长按重新整理与四选一安全删除弹窗。
@MainActor
struct NativeTransferHistoryPage: View {
  /// 整理记录状态筛选。
  private enum StatusFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case success = "成功"
    case failed = "失败"

    /// 保持既有筛选标识与无障碍 ID 跨语言稳定。
    var id: String { rawValue }

    /// 状态由服务端与关键词一起筛选。
    var serverStatus: Bool? {
      switch self {
      case .all: nil
      case .success: true
      case .failed: false
      }
    }
  }

  /// 同一查询的缓存、首批和后续页使用完全一致的筛选。
  private struct HistoryQuery: Hashable {
    let keyword: String
    let status: Bool?
  }

  let session: NativeSession
  private let t: NativeTransferHistoryStrings

  @State private var records: [NativeTransferRecord] = []
  @State private var storageNames: [String: String] = [:]
  @State private var total = 0
  @State private var nextPage = 1
  @State private var hasMore = false
  @State private var filter: StatusFilter = .all
  @State private var sortAscending = false
  @State private var searchText: String
  @State private var expandedIDs: Set<Int> = []
  @State private var isLoading = true
  @State private var isLoadingMore = false
  @State private var loadFailed = false
  @State private var loadMoreFailed = false
  @State private var displayedQuery: HistoryQuery?
  @State private var historyGeneration = 0
  @State private var referenceDate = Date()
  @State private var attempt = 0
  @State private var pendingDelete: NativeTransferRecord?
  @State private var pendingReorganize: NativeTransferRecord?
  @State private var isDeleting = false
  @State private var showsQueueSheet = false
  @State private var feedback: NativeHistoryFeedback?
  @Namespace private var detailZoomNamespace

  /// 初始化整理历史页，支持由 `moviepilot://history?search=...` 预填筛选关键词。
  init(session: NativeSession, currentLanguage: AppLanguage, initialSearch: String = "") {
    self.session = session
    t = NativeTransferHistoryStrings(language: currentLanguage)
    _searchText = State(initialValue: initialSearch)
  }

  /// 使用当前实例语言渲染整理记录、操作和筛选。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          topSearchBar
          filterBar
          if let feedback {
            feedbackBanner(feedback)
          }
          if (isLoading || displayedQuery != historyQuery) && displayedRecords.isEmpty
            && !loadFailed
          {
            NativeCardListSkeletonView(count: 5, style: .historyCard)
              .transition(.opacity)
          } else if displayedRecords.isEmpty {
            if loadFailed { failureCard } else { emptyCard }
          } else {
            LazyVStack(spacing: 12) {
              ForEach(displayedRecords) { record in
                recordCard(record)
              }
              paginationFooter
            }
          }
        }
        .frame(maxWidth: 840)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await reload(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-history-scroll")
    }
    .navigationTitle(
      displayedQuery == historyQuery && total > 0 ? t("整理历史 (%d)", total) : t("整理历史")
    )
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          showsQueueSheet = true
        } label: {
          Image(systemName: "tray.full")
        }
        .tint(.primary)
        .accessibilityLabel(t("整理队列"))
        .accessibilityIdentifier("native-history-queue")
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Section(t("排序方式")) {
            Button {
              sortAscending = false
            } label: {
              if !sortAscending {
                Label(t("最新优先"), systemImage: "checkmark")
              } else {
                Text(t("最新优先"))
              }
            }
            Button {
              sortAscending = true
            } label: {
              if sortAscending {
                Label(t("最早优先"), systemImage: "checkmark")
              } else {
                Text(t("最早优先"))
              }
            }
          }
        } label: {
          Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .tint(.primary)
        .accessibilityLabel(t("筛选与排序"))
        .accessibilityIdentifier("native-history-filter-menu")
      }
    }
    .sheet(isPresented: $showsQueueSheet) {
      NativeTransferQueueSheet(session: session, canManage: canManage, t: t)
    }
    .sheet(item: $pendingReorganize) { record in
      NativeManualTransferSheet(
        session: session,
        language: t.language,
        historyLogID: record.id,
        sourceHint: record.src,
        titleHint: record.displayTitle(t),
        defaultTargetStorage: record.destStorage ?? record.srcStorage,
        defaultMediaType: record.type,
        defaultMediaSource: record.mediaSource,
        defaultMediaID: record.mediaID
      ) { message, _ in
        feedback = NativeHistoryFeedback(isError: false, message: message)
        NativePageDataCache.shared.remove("history|all|", session: session)
        Task { await reload(forceRefresh: true) }
      }
    }
    .sheet(item: $pendingDelete) { record in
      NativeTransferDeleteSheet(
        record: record,
        isDeleting: isDeleting,
        t: t
      ) { deleteSrc, deleteDest in
        Task { await deleteRecord(record, deleteSrc: deleteSrc, deleteDest: deleteDest) }
      }
      .presentationDetents([.height(340), .medium])
      .presentationDragIndicator(.visible)
    }
    .task { await loadStorageNames() }
    .task(id: "\(filter.rawValue)|\(attempt)|\(historyQuery.keyword)") {
      if !historyQuery.keyword.isEmpty {
        try? await Task.sleep(for: .milliseconds(250))
      }
      guard !Task.isCancelled else { return }
      await reload(forceRefresh: attempt > 0)
    }
  }

  /// 当前用户具备管理权限时允许重新整理与删除记录。
  private var canManage: Bool {
    session.user.isSuperuser || session.user.allows(.init(category: .manage))
  }

  /// 仅显示与输入条件匹配的服务端快照。
  private var displayedRecords: [NativeTransferRecord] {
    guard displayedQuery == historyQuery else { return [] }
    return sortAscending ? records.reversed() : records
  }

  /// 剔除前后空白后，由后端处理中文、通配符和路径匹配。
  private var historyQuery: HistoryQuery {
    HistoryQuery(
      keyword: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
      status: filter.serverStatus)
  }

  /// 顶部常驻玻璃搜索框，允许直接搜索服务端的历史记录。
  private var topSearchBar: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
      TextField(t("搜索片名或路径"), text: $searchText)
        .textFieldStyle(.plain)
        .font(.subheadline)
        .foregroundStyle(.primary)
        .submitLabel(.search)
        .onSubmit { attempt += 1 }
        .accessibilityIdentifier("native-history-search-field")
      if !searchText.isEmpty {
        Button {
          searchText = ""
          attempt += 1
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("清空搜索"))
      }
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 10)
    .background {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(NativeTheme.chipFill)
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
        }
    }
  }

  /// 状态筛选胶囊栏。
  private var filterBar: some View {
    HStack(spacing: 8) {
      ForEach(StatusFilter.allCases) { option in
        let selected = filter == option
        Button {
          filter = option
        } label: {
          Text(t(option.rawValue))
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? NativeTheme.brand : .secondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background {
              Capsule()
                .fill(selected ? NativeTheme.brand.opacity(0.18) : NativeTheme.chipFill)
                .overlay {
                  Capsule().strokeBorder(
                    selected ? NativeTheme.brand.opacity(0.42) : NativeTheme.chipBorder,
                    lineWidth: 0.6)
                }
            }
            .frame(minHeight: 36)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-history-filter-\(option.rawValue)")
      }
      Spacer()
    }
  }

  /// 单条整理记录玻璃卡片：海报、状态徽标、方式/体积/时间、Web 风格链式路径视图与完整长按菜单。
  private func recordCard(_ record: NativeTransferRecord) -> some View {
    let poster = NativeMediaDetailPage.resolveArtwork(
      record.image, source: record.mediaSource ?? "themoviedb")
    let expanded = expandedIDs.contains(record.id)
    let zoomSourceID = record.detailIdentity != nil ? "transfer|\(record.id)" : nil
    return CinematicPanel(padding: 12) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 11) {
          NativeMediaArtwork(session: session, reference: poster, role: .poster, maximumWidth: 360)
            .frame(width: 50, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.5)
            }
            .nativeMediaZoomSource(id: zoomSourceID, in: detailZoomNamespace, cornerRadius: 9)
          VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
              if let identity = record.detailIdentity {
                NavigationLink {
                  NativeMediaDetailPage(session: session, identity: identity)
                    .nativeMediaZoomDestination(sourceID: zoomSourceID, in: detailZoomNamespace)
                } label: {
                  Text(record.displayTitle(t))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
              } else {
                Text(record.displayTitle(t))
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary)
                  .lineLimit(2)
              }
              Spacer(minLength: 4)
              HStack(spacing: 4) {
                statusBadge(record.status == true)
                Menu {
                  recordMenuActions(record)
                } label: {
                  Image(systemName: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(NativeTheme.chipFill, in: Circle())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("更多操作"))
                .accessibilityIdentifier("native-history-more-\(record.id)")
              }
            }

            HStack(spacing: 6) {
              if let mode = record.modeLabel(t) {
                Text(mode)
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(NativeTheme.brand)
                  .padding(.horizontal, 7)
                  .padding(.vertical, 2)
                  .background {
                    Capsule().fill(NativeTheme.brand.opacity(0.14))
                  }
              }
              if let sizeText = record.formattedSize {
                Text(sizeText)
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
              if let relativeDate = record.formattedRelativeDate(
                now: referenceDate, language: t.language)
              {
                if record.formattedSize != nil {
                  Text("·")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
                Text(relativeDate)
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .accessibilityValue(record.date ?? relativeDate)
              }
            }
          }
        }

        // Web 风格源→目标链式路径块：点击切换紧凑单行 / 完整换行展示
        if (record.src?.isEmpty == false) || (record.dest?.isEmpty == false) {
          Button {
            withAnimation(.easeInOut(duration: 0.18)) {
              if expanded {
                expandedIDs.remove(record.id)
              } else {
                expandedIDs.insert(record.id)
              }
            }
          } label: {
            linkedPathView(record: record, expanded: expanded)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-history-expand-\(record.id)")
        }

        if let errmsg = record.errmsg, !errmsg.isEmpty {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
              .font(.caption)
              .foregroundStyle(NativeTheme.warning)
              .padding(.top, 1)
            Text(errmsg)
              .font(.caption)
              .foregroundStyle(NativeTheme.warning)
              .lineLimit(expanded ? nil : 2)
          }
        }
      }
    }
    .contextMenu {
      recordMenuActions(record)
    }
  }

  /// 整理历史记录卡片共用的操作菜单项，供显式 `···` 按钮与长按菜单共享。
  @ViewBuilder
  private func recordMenuActions(_ record: NativeTransferRecord) -> some View {
    if record.status == true, let dest = record.dest, !dest.isEmpty {
      let fileName = (dest as NSString).lastPathComponent
      if NativeMediaPlaybackLauncher.isPlayableMediaExtension(
        (fileName as NSString).pathExtension)
      {
        Button {
          Task {
            let err = await NativeMediaPlaybackLauncher.shared.playStorageFile(
              session: session,
              storage: record.destStorage ?? "local",
              path: dest,
              fileName: fileName)
            if let err {
              feedback = NativeHistoryFeedback(isError: true, message: err)
            }
          }
        } label: {
          Label(t("本地播放"), systemImage: "play.fill")
        }
      }
    }
    if canManage {
      Button {
        pendingReorganize = record
      } label: {
        Label(t("重新整理"), systemImage: "tray.and.arrow.down")
      }
    }
    if let dest = record.dest, !dest.isEmpty {
      Button {
        UIPasteboard.general.string = dest
        feedback = NativeHistoryFeedback(isError: false, message: t("已复制目标路径。"))
      } label: {
        Label(t("复制目标路径"), systemImage: "doc.on.doc")
      }
    } else if let src = record.src, !src.isEmpty {
      Button {
        UIPasteboard.general.string = src
        feedback = NativeHistoryFeedback(isError: false, message: t("已复制源路径。"))
      } label: {
        Label(t("复制源路径"), systemImage: "doc.on.doc")
      }
    }
    if canManage {
      Divider()
      Button(role: .destructive) {
        pendingDelete = record
      } label: {
        Label(t("删除整理记录"), systemImage: "trash")
      }
    }
  }

  /// 对标 Web `TransferHistoryView` 的链式源/目标路径块：
  /// 左侧源节点(空心圆)与目标节点(实心主题圆)由细线连接，存储徽标 + 弱化目录 + 高亮文件名，点击平滑展开完整路径。
  private func linkedPathView(record: NativeTransferRecord, expanded: Bool) -> some View {
    let hasDest = record.dest?.isEmpty == false
    return VStack(alignment: .leading, spacing: 6) {
      if let src = record.src, !src.isEmpty {
        pathRow(
          path: src,
          storageLabel: displayStorageName(record.srcStorage),
          isDestination: false,
          linkedToNext: hasDest,
          expanded: expanded)
      }
      if let dest = record.dest, !dest.isEmpty {
        pathRow(
          path: dest,
          storageLabel: displayStorageName(record.destStorage),
          isDestination: true,
          linkedToNext: false,
          expanded: expanded)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(NativeTheme.chipFill.opacity(0.85))
        .overlay {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.5)
        }
    }
  }

  /// 链式路径单行（节点圆点 + 存储短标 + 目录/文件名分段样式）。
  private func pathRow(
    path: String,
    storageLabel: String,
    isDestination: Bool,
    linkedToNext: Bool,
    expanded: Bool
  ) -> some View {
    let parts = splitPath(path)
    return HStack(alignment: expanded ? .top : .center, spacing: 7) {
      VStack(spacing: 0) {
        Circle()
          .fill(isDestination ? NativeTheme.brand : Color.clear)
          .overlay {
            Circle().strokeBorder(
              isDestination ? NativeTheme.brand : Color.secondary.opacity(0.65),
              lineWidth: 1.5)
          }
          .frame(width: 7, height: 7)
          .padding(.top, expanded ? 4 : 0)
        if linkedToNext {
          Rectangle()
            .fill(Color.secondary.opacity(0.28))
            .frame(width: 1, height: expanded ? 14 : 10)
            .padding(.top, 2)
        }
      }
      .frame(width: 9)

      Text(storageLabel)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(isDestination ? NativeTheme.brand : .secondary)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2)
        .background {
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isDestination ? NativeTheme.brand.opacity(0.14) : NativeTheme.chipFill)
        }
        .fixedSize()

      if expanded {
        (Text(parts.directory)
          .foregroundColor(.secondary)
          + Text(parts.filename)
          .foregroundColor(.primary)
          .fontWeight(.medium))
          .font(.caption2.monospaced())
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
      } else {
        HStack(spacing: 0) {
          if !parts.compactParent.isEmpty {
            Text(parts.compactParent)
              .font(.caption2.monospaced())
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.head)
              .layoutPriority(0)
          }
          Text(parts.filename)
            .font(.caption2.monospaced().weight(.medium))
            .foregroundStyle(Color.primary.opacity(isDestination ? 1.0 : 0.86))
            .lineLimit(1)
            .truncationMode(.middle)
            .layoutPriority(1)
        }
      }
      Spacer(minLength: 0)
    }
  }

  /// 将路径切分为目录前缀、紧凑父目录名与文件名，供折叠态优先保留文件名展示。
  private func splitPath(_ raw: String) -> (
    directory: String, compactParent: String, filename: String
  ) {
    let ns = raw as NSString
    let filename = ns.lastPathComponent
    let dir = ns.deletingLastPathComponent
    guard !dir.isEmpty && dir != "/" else {
      return (dir == "/" ? "/" : "", "", filename)
    }
    let parentName = (dir as NSString).lastPathComponent
    let compactParent = parentName.isEmpty ? "" : "…/\(parentName)/"
    return ("\(dir)/", compactParent, filename)
  }

  /// 优先使用配置中的存储实例名，已知类型回退到当前语言。
  private func displayStorageName(_ storage: String?) -> String {
    let key = (storage ?? "local").trimmingCharacters(in: .whitespacesAndNewlines)
    if let mapped = storageNames[key], !mapped.isEmpty { return mapped }
    switch key.lowercased() {
    case "local", "": return t("本地")
    case "alipan": return t("阿里云盘")
    case "u115": return t("115网盘")
    case "rclone": return "RClone"
    case "alist": return "OpenList"
    case "alistgo": return "AList"
    case "smb": return "SMB"
    default: return key
    }
  }

  /// 成功/失败状态胶囊。
  private func statusBadge(_ succeeded: Bool) -> some View {
    let tint: Color = succeeded ? NativeTheme.success : NativeTheme.danger
    return Text(t(succeeded ? "成功" : "失败"))
      .font(.caption2.weight(.semibold))
      .foregroundStyle(tint)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background {
        Capsule()
          .fill(tint.opacity(0.14))
          .overlay { Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.6) }
      }
  }

  /// 操作结果提示条。
  private func feedbackBanner(_ feedback: NativeHistoryFeedback) -> some View {
    CinematicPanel(padding: 11) {
      HStack(spacing: 10) {
        Image(
          systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
        Text(feedback.message).font(.subheadline).foregroundStyle(.primary)
        Spacer(minLength: 0)
        Button {
          self.feedback = nil
        } label: {
          Image(systemName: "xmark").font(.caption.weight(.semibold))
            .foregroundStyle(.secondary).frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.plain)
      }
    }
    .accessibilityIdentifier("native-history-feedback")
  }

  /// 空态卡片。
  private var emptyCard: some View {
    CinematicPanel {
      VStack(spacing: 10) {
        Image(systemName: "clock.arrow.circlepath")
          .font(.largeTitle)
          .foregroundStyle(.secondary)
        Text(t("暂无匹配的整理记录")).font(.headline)
      }
      .frame(maxWidth: .infinity, minHeight: 150)
    }
  }

  /// 载入失败卡片。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label(t("暂时无法载入整理历史"), systemImage: "exclamationmark.triangle").font(.headline)
        Button(t("重试")) { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-history-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 精确实例显示账号名称，旧类型只登记配置首项且不改写历史。
  private func loadStorageNames() async {
    guard let endpoint = try? APIEndpoint(path: ["storage", "options"]),
      let loaded = try? await session.request(endpoint, as: [NativeStorageOption].self).value
    else { return }
    guard !Task.isCancelled else { return }
    var names: [String: String] = [:]
    for option in loaded { names[option.value] = option.title }
    for option in loaded where names[option.type] == nil { names[option.type] = option.title }
    storageNames = names
  }

  /// 先前分页、刷新和筛选结果都不能覆盖本轮查询。
  private func reload(forceRefresh: Bool = false) async {
    historyGeneration += 1
    let generation = historyGeneration
    let query = historyQuery
    let cacheKey = "history|\(query.status.map { String($0) } ?? "all")|\(query.keyword)"
    referenceDate = Date()
    isLoading = true
    loadFailed = false
    isLoadingMore = false
    loadMoreFailed = false
    defer {
      if historyGeneration == generation && historyQuery == query {
        isLoading = false
      }
    }
    let cacheable = query.status == nil && query.keyword.isEmpty
    if !forceRefresh, cacheable,
      let cached: (records: [NativeTransferRecord], total: Int, nextPage: Int, hasMore: Bool) =
        NativePageDataCache.shared.get(cacheKey, session: session)
    {
      records = cached.records
      displayedQuery = query
      total = cached.total
      nextPage = cached.nextPage
      hasMore = cached.hasMore
      return
    }
    do {
      let page = try await fetchPage(1, query: query)
      try Task.checkCancellation()
      guard historyGeneration == generation, historyQuery == query else { return }
      var seen = Set<Int>()
      records = page.list.filter { seen.insert($0.id).inserted }
      displayedQuery = query
      total = page.total
      nextPage = 2
      hasMore = page.list.count > 0 && 30 < page.total
      if cacheable {
        NativePageDataCache.shared.set(
          (records: records, total: total, nextPage: nextPage, hasMore: hasMore),
          for: cacheKey, session: session)
      }
    } catch is CancellationError {
      return
    } catch {
      if historyGeneration == generation && historyQuery == query {
        loadFailed = true
      }
    }
  }

  /// 列表末尾可自动加载，失败后保留当前记录和同页重试入口。
  @ViewBuilder private var paginationFooter: some View {
    if loadFailed || hasMore {
      VStack {
        if isLoadingMore {
          ProgressView().tint(.primary)
        } else if !isLoading {
          Button(t(loadFailed || loadMoreFailed ? "读取失败，重试" : "加载更多")) {
            Task {
              if loadFailed { await reload(forceRefresh: true) } else { await loadMore() }
            }
          }
          .accessibilityIdentifier("native-history-next-page")
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 12)
      .task(id: nextPage) {
        if !loadFailed && !loadMoreFailed { await loadMore() }
      }
    }
  }

  /// 使用已显示的查询读取下一页，去重与是否还有更多分页分别计算。
  private func loadMore() async {
    let query = historyQuery
    guard displayedQuery == query, hasMore, !isLoading, !isLoadingMore else { return }
    let generation = historyGeneration
    let pageIndex = nextPage
    isLoadingMore = true
    loadMoreFailed = false
    defer {
      if historyGeneration == generation && historyQuery == query {
        isLoadingMore = false
      }
    }
    do {
      let page = try await fetchPage(pageIndex, query: query)
      try Task.checkCancellation()
      guard historyGeneration == generation, historyQuery == query else { return }
      var existing = Set(records.map(\.id))
      records.append(contentsOf: page.list.filter { existing.insert($0.id).inserted })
      total = page.total
      nextPage += 1
      hasMore = !page.list.isEmpty && pageIndex * 30 < total
    } catch is CancellationError {
      return
    } catch {
      if historyGeneration == generation && historyQuery == query {
        loadMoreFailed = true
      }
    }
  }

  /// 将查询快照的标题、状态和页码发给后端。
  private func fetchPage(_ page: Int, query: HistoryQuery) async throws
    -> NativeTransferHistoryPagePayload
  {
    var items = [
      URLQueryItem(name: "page", value: String(page)),
      URLQueryItem(name: "count", value: "30"),
    ]
    if !query.keyword.isEmpty {
      items.append(URLQueryItem(name: "title", value: query.keyword))
    }
    if let status = query.status {
      items.append(URLQueryItem(name: "status", value: String(status)))
    }
    let endpoint = try APIEndpoint(path: ["history", "transfer"], query: items)
    return try await session.request(endpoint, as: NativeTransferHistoryPagePayload.self).value
  }

  /// 按用户选择的范围删除整理记录及可选的源文件/目标媒体库文件（`DELETE /api/v1/history/transfer?deletesrc=...&deletedest=...`）。
  private func deleteRecord(
    _ record: NativeTransferRecord,
    deleteSrc: Bool,
    deleteDest: Bool
  ) async {
    guard canManage, !isDeleting else { return }
    isDeleting = true
    defer { isDeleting = false }
    do {
      let body = try JSONEncoder().encode(["id": record.id])
      let endpoint = try APIEndpoint(
        path: ["history", "transfer"],
        method: .delete,
        query: [
          URLQueryItem(name: "deletesrc", value: deleteSrc ? "true" : "false"),
          URLQueryItem(name: "deletedest", value: deleteDest ? "true" : "false"),
        ],
        body: body,
        timeout: 45)
      try await session.perform(endpoint)
      try Task.checkCancellation()
      pendingDelete = nil
      records.removeAll { $0.id == record.id }
      total = max(total - 1, 0)
      let scopeKey: String =
        switch (deleteSrc, deleteDest) {
        case (false, false): "已仅删除整理记录。"
        case (true, false): "已删除整理记录及源文件。"
        case (false, true): "已删除整理记录及媒体库文件。"
        case (true, true): "已删除整理记录、源文件及媒体库文件。"
        }
      feedback = NativeHistoryFeedback(isError: false, message: t(scopeKey))
      NativePageDataCache.shared.remove("history|all|", session: session)
      await reload(forceRefresh: true)
    } catch is CancellationError {
      return
    } catch {
      pendingDelete = nil
      feedback = NativeHistoryFeedback(isError: true, message: t("删除整理记录失败，请稍后重试。"))
    }
  }
}

/// 整理历史四选一删除确认弹窗（对标 Web `TransferHistoryDeleteDialog.vue`）。
@MainActor
private struct NativeTransferDeleteSheet: View {
  let record: NativeTransferRecord
  let isDeleting: Bool
  let t: NativeTransferHistoryStrings
  let onSelect: (Bool, Bool) -> Void

  @Environment(\.dismiss) private var dismiss

  /// 用现有原生渐变呈现此弹窗的本地化内容。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        VStack(alignment: .leading, spacing: 12) {
          Text(t("确认删除「%@」？请选择需要同步清理的文件范围：", record.displayTitle(t)))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)

          VStack(spacing: 9) {
            deleteOptionButton(
              title: t("仅删除记录"),
              subtitle: t("保留磁盘上的源文件与媒体库文件"),
              icon: "doc.badge.minus",
              tint: NativeTheme.brand
            ) { onSelect(false, false) }

            deleteOptionButton(
              title: t("删除记录和源文件"),
              subtitle: t("同时删除源下载文件，保留媒体库文件"),
              icon: "arrow.down.doc",
              tint: NativeTheme.warning
            ) { onSelect(true, false) }

            deleteOptionButton(
              title: t("删除记录和媒体库文件"),
              subtitle: t("同时删除整理后的目标文件，保留源文件"),
              icon: "film.stack",
              tint: NativeTheme.info
            ) { onSelect(false, true) }

            deleteOptionButton(
              title: t("删除记录、源文件和媒体库文件"),
              subtitle: t("彻底移除记录与两端文件，操作不可恢复"),
              icon: "trash.fill",
              tint: NativeTheme.danger
            ) { onSelect(true, true) }
          }
          .disabled(isDeleting)

          Spacer(minLength: 0)
        }
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.top, 8)
        .padding(.bottom, 14)
      }
      .navigationTitle(t("删除整理记录"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
          }
          .tint(.primary)
          .accessibilityLabel(t("关闭"))
          .disabled(isDeleting)
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 保持删除范围的名称、说明与操作颜色对应。
  private func deleteOptionButton(
    title: String,
    subtitle: String,
    icon: String,
    tint: Color,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 11) {
        Image(systemName: icon)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(tint)
          .frame(width: 24, height: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint == NativeTheme.danger ? tint : .primary)
          Text(subtitle)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if isDeleting {
          ProgressView().controlSize(.mini)
        } else {
          Image(systemName: "chevron.right")
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .background {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
          .fill(NativeTheme.chipFill)
          .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
              .strokeBorder(tint.opacity(0.24), lineWidth: 0.7)
          }
      }
    }
    .buttonStyle(.plain)
  }
}

/// 历史页提示载体。
private struct NativeHistoryFeedback {
  let isError: Bool
  let message: String
}

/// `GET /api/v1/history/transfer` 分页结构。
private struct NativeTransferHistoryPagePayload: Decodable, Sendable {
  let list: [NativeTransferRecord]
  let total: Int
}

/// 单条整理历史记录投影。
private struct NativeTransferRecord: Decodable, Sendable, Identifiable {
  struct FileSnapshot: Decodable, Sendable {
    let size: Int64?
  }

  let id: Int
  let title: String?
  let type: String?
  let year: String?
  let seasons: String?
  let episodes: String?
  let status: Bool?
  let mode: String?
  let date: String?
  let errmsg: String?
  let src: String?
  let dest: String?
  let srcStorage: String?
  let destStorage: String?
  let srcFileitem: FileSnapshot?
  let image: String?
  let mediaSource: String?
  let mediaID: String?

  /// 保留媒体原标题和季集，缺标题的历史记录使用本地化编号。
  func displayTitle(_ t: NativeTransferHistoryStrings) -> String {
    let base = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? t("整理任务 #%d", id)
    let suffix = [seasons, episodes]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    return suffix.isEmpty ? base : "\(base) \(suffix)"
  }

  /// 用当前实例语言显示相对时间，并保留无法解析的服务端文本。
  func formattedRelativeDate(now: Date, language: AppLanguage) -> String? {
    RelativeTimeFormatter.format(date, now: now, language: language)
  }

  var formattedSize: String? {
    guard let size = srcFileitem?.size, size > 0 else { return nil }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(size)
    var index = 0
    while value >= 1024 && index < units.count - 1 {
      value /= 1024
      index += 1
    }
    return String(format: "%.2f %@", value, units[index])
  }

  /// 翻译已知整理方式，保留其他服务端值。
  func modeLabel(_ t: NativeTransferHistoryStrings) -> String? {
    switch (mode ?? "").lowercased() {
    case "copy": t("复制")
    case "move": t("移动")
    case "link": t("硬链接")
    case "softlink": t("软链接")
    case "rclone_copy": t("Rclone 复制")
    case "rclone_move": t("Rclone 移动")
    case "": nil
    default: mode
    }
  }

  var detailIdentity: NativeMediaIdentity? {
    guard let type, ["电影", "电视剧"].contains(type),
      let source = mediaSource, !source.isEmpty,
      let mediaID, !mediaID.isEmpty
    else { return nil }
    return NativeMediaIdentity(source: source, mediaID: mediaID, type: type)
  }

  private enum CodingKeys: String, CodingKey {
    case id, title, type, year, seasons, episodes, status, mode, date, errmsg, src, dest, image
    case srcStorage = "src_storage"
    case destStorage = "dest_storage"
    case srcFileitem = "src_fileitem"
    case mediaSource = "media_source"
    case mediaID = "media_id"
  }
}

/// 整理队列弹窗：读取 `GET /api/v1/transfer/queue` 并支持长按移除等待中的任务。
@MainActor
private struct NativeTransferQueueSheet: View {
  let session: NativeSession
  let canManage: Bool
  let t: NativeTransferHistoryStrings

  @Environment(\.dismiss) private var dismiss
  @State private var jobs: [NativeTransferQueueJob] = []
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var feedback: String?

  /// 用现有原生渐变呈现此弹窗的本地化内容。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if let feedback {
              CinematicPanel(padding: 11) {
                Text(feedback)
                  .font(.caption)
                  .foregroundStyle(.primary)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            if isLoading && jobs.isEmpty {
              VStack(spacing: 12) {
                ForEach(0..<4, id: \.self) { _ in
                  CinematicPanel(padding: 13) {
                    VStack(alignment: .leading, spacing: 8) {
                      HStack {
                        NativeSkeletonBlock(width: 148, height: 16, cornerRadius: 5)
                        Spacer()
                        NativeSkeletonBlock(width: 36, height: 12, cornerRadius: 4)
                      }
                      Divider().overlay(NativeTheme.chipBorder)
                      HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                          NativeSkeletonBlock(width: 176, height: 13, cornerRadius: 4)
                          NativeSkeletonBlock(width: 224, height: 10, cornerRadius: 4)
                        }
                        Spacer(minLength: 4)
                        NativeSkeletonBlock(width: 48, height: 18, cornerRadius: 9)
                      }
                    }
                  }
                }
              }
              .nativeSkeletonShimmer()
              .transition(.opacity)
            } else if loadFailed && jobs.isEmpty {
              CinematicPanel {
                VStack(spacing: 10) {
                  Text(t("暂时无法读取整理队列")).font(.headline)
                  Button(t("重试")) { Task { await load() } }
                }
                .frame(maxWidth: .infinity, minHeight: 140)
              }
            } else if jobs.isEmpty {
              CinematicPanel {
                VStack(spacing: 10) {
                  Image(systemName: "tray")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                  Text(t("当前整理队列为空"))
                    .font(.headline)
                  Text(t("新的待整理任务将自动显示在此处。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 170)
              }
            } else {
              ForEach(jobs) { job in
                jobCard(job)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
        .refreshable { await load() }
        .accessibilityIdentifier("native-transfer-queue-scroll")
      }
      .navigationTitle(t("整理队列"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
          }
          .tint(.primary)
          .accessibilityLabel(t("关闭"))
          .accessibilityIdentifier("native-transfer-queue-close")
        }
      }
      .task { await load() }
    }
    .nativeGlassSheet()
  }

  /// 展示作业下的文件和各自的处理状态。
  private func jobCard(_ job: NativeTransferQueueJob) -> some View {
    CinematicPanel(padding: 13) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(job.displayTitle(t))
            .font(.headline)
            .foregroundStyle(.primary)
          Spacer()
          Text(t("%d 项", job.tasks.count))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        ForEach(job.tasks) { task in
          Divider().overlay(NativeTheme.chipBorder)
          HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
              Text(task.displayName(t))
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
              if let path = task.fileitem?.path, !path.isEmpty {
                Text(path)
                  .font(.caption2.monospaced())
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .truncationMode(.head)
              }
            }
            Spacer(minLength: 4)
            Text(t(task.stateKey))
              .font(.caption2.weight(.semibold))
              .foregroundStyle(NativeTheme.brand)
              .padding(.horizontal, 7)
              .padding(.vertical, 3)
              .background { Capsule().fill(NativeTheme.brand.opacity(0.14)) }
            if canManage, let file = task.fileitem {
              Button(role: .destructive) {
                Task { await removeFromQueue(file) }
              } label: {
                Image(systemName: "trash")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(width: 30, height: 30)
                  .background(NativeTheme.danger.opacity(0.12), in: Circle())
                  .frame(minWidth: 44, minHeight: 44)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel(t("从队列移除"))
              .accessibilityIdentifier("native-transfer-queue-remove-\(task.id)")
            }
          }
          .contextMenu {
            if canManage, let file = task.fileitem {
              Button(role: .destructive) {
                Task { await removeFromQueue(file) }
              } label: {
                Label(t("从队列移除"), systemImage: "trash")
              }
            }
          }
        }
      }
    }
  }

  /// 拉取最新队列并区分空队列与读取失败。
  private func load() async {
    isLoading = true
    loadFailed = false
    defer { isLoading = false }
    do {
      let endpoint = try APIEndpoint(path: ["transfer", "queue"])
      jobs = try await session.request(endpoint, as: [NativeTransferQueueJob].self).value
    } catch {
      loadFailed = true
    }
  }

  /// 移除队列中的单个任务并回读队列。
  private func removeFromQueue(_ file: NativeTransferQueueFileItem) async {
    do {
      let body = try JSONEncoder().encode(file)
      let endpoint = try APIEndpoint(path: ["transfer", "queue"], method: .delete, body: body)
      _ = try await session.request(
        endpoint, as: JSONValue.self, requiring: PermissionRequirement(category: .manage))
      feedback = t("已从整理队列移除「%@」。", file.name ?? file.path ?? t("任务"))
      await load()
    } catch {
      feedback = t("移出整理队列失败，请稍后重试。")
    }
  }
}

/// 整理队列单个作业解码模型。
private struct NativeTransferQueueJob: Decodable, Sendable, Identifiable {
  let id: String
  let mediaTitle: String?
  let season: Int?
  let tasks: [NativeTransferQueueTask]

  /// 保留媒体标题和季编号，未识别任务使用本地化占位名称。
  func displayTitle(_ t: NativeTransferHistoryStrings) -> String {
    let base = mediaTitle?.isEmpty == false ? mediaTitle! : t("待整理媒体")
    if let season { return "\(base) S\(String(format: "%02d", season))" }
    return base
  }

  private enum CodingKeys: String, CodingKey {
    case media, season, tasks
  }

  private struct MediaBrief: Decodable {
    let title: String?
    let titleYear: String?
    private enum CodingKeys: String, CodingKey {
      case title
      case titleYear = "title_year"
    }
  }

  /// 解码服务端作业及任务标识，允许旧响应省略媒体和季。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let brief = try? c.decodeIfPresent(MediaBrief.self, forKey: .media)
    mediaTitle = brief?.titleYear ?? brief?.title
    season = try? c.decodeIfPresent(Int.self, forKey: .season)
    tasks = (try? c.decodeIfPresent([NativeTransferQueueTask].self, forKey: .tasks)) ?? []
    id = "\(mediaTitle ?? "job")|\(season ?? -1)|\(tasks.first?.id ?? UUID().uuidString)"
  }
}

/// 整理队列单项文件任务解码模型。
private struct NativeTransferQueueTask: Decodable, Sendable, Identifiable {
  let id: String
  let fileitem: NativeTransferQueueFileItem?
  let state: String?

  /// 文件名和路径由任务携带，缺失时使用本地化占位名称。
  func displayName(_ t: NativeTransferHistoryStrings) -> String {
    fileitem?.name ?? fileitem?.path ?? t("未知文件")
  }

  /// 只将任务状态映射为稳定的界面词条。
  var stateKey: String {
    switch (state ?? "").lowercased() {
    case "running": "整理中"
    case "completed": "已完成"
    case "failed": "失败"
    case "cancelled": "已取消"
    default: "等待中"
    }
  }

  private enum CodingKeys: String, CodingKey {
    case fileitem, state
  }

  /// 用文件路径标识队列任务，并容忍旧响应缺少状态。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    fileitem = try? c.decodeIfPresent(NativeTransferQueueFileItem.self, forKey: .fileitem)
    state = try? c.decodeIfPresent(String.self, forKey: .state)
    id = fileitem?.path ?? UUID().uuidString
  }
}

/// 整理队列文件条目编解码模型。
private struct NativeTransferQueueFileItem: Codable, Sendable {
  let storage: String?
  let type: String?
  let path: String?
  let name: String?
}
