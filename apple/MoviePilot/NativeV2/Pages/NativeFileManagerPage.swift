import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UniformTypeIdentifiers

/// 文件页面和弹窗共用当前实例的固定文案及格式参数。
private struct NativeFileStrings {
  let language: AppLanguage

  /// 从共享词条获取译文，文件名和路径仅作为格式参数传入。
  func callAsFunction(_ key: String, _ arguments: CVarArg...) -> String {
    let value = L10n.text(key, language: language)
    guard !arguments.isEmpty else { return value }
    return String(
      format: value, locale: Locale(identifier: language.rawValue), arguments: arguments)
  }

  /// 为操作结果附上服务端原始错误。
  func withDetail(_ summary: String, _ detail: String?) -> String {
    guard let detail, !detail.isEmpty else { return summary }
    return self("%@：%@", summary, detail)
  }
}

/// 原生多存储文件浏览器：支持存储切换、目录钻取、面包屑返回、新建文件夹、长按整理/智能重命名与二次确认删除。
@MainActor
struct NativeFileManagerPage: View {
  /// 仅约束项目类型，可与名称筛选叠加。
  private enum FileFilter: String, CaseIterable, Identifiable {
    case all = "全部项目"
    case directories = "仅文件夹"
    case files = "仅文件"
    var id: String { rawValue }
  }

  /// 目录与文件各自使用的展示顺序。
  private enum FileSort: String, CaseIterable, Identifiable {
    case nameAsc = "名称（A → Z）"
    case nameDesc = "名称（Z → A）"
    case typeAsc = "类型（按扩展名）"
    case sizeDesc = "大小（从大到小）"
    case sizeAsc = "大小（从小到大）"
    case timeDesc = "修改时间（最新优先）"
    case timeAsc = "修改时间（最早优先）"

    var id: String { rawValue }

    var shortLabel: String {
      switch self {
      case .nameAsc: "名称 ↑"
      case .nameDesc: "名称 ↓"
      case .typeAsc: "类型"
      case .sizeDesc: "大小 ↓"
      case .sizeAsc: "大小 ↑"
      case .timeDesc: "时间 ↓"
      case .timeAsc: "时间 ↑"
      }
    }
  }

  let session: NativeSession
  private let t: NativeFileStrings

  @State private var storages: [NativeStorageOption] = [
    NativeStorageOption(value: "local", title: "本地")
  ]
  @State private var activeStorage: String
  @State private var storageOptionsReady = false
  @State private var pathStack: [NativeFileItem]
  @State private var items: [NativeFileItem] = []
  @State private var fileQuery = ""
  @State private var fileFilter: FileFilter = .all
  @State private var fileSort: FileSort = .nameAsc
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var attempt = 0
  @State private var showingNewFolder = false
  @State private var newFolderName = ""
  @State private var pendingDelete: NativeFileItem?
  @State private var pendingRename: NativeFileItem?
  @State private var pendingTransfer: NativeFileItem?
  @State private var playingFilePath: String?
  @State private var feedback: NativeFileFeedback?
  @State private var isSelecting = false
  @State private var selectedIDs: Set<String> = []
  @StateObject private var systemPicker = NativeSystemPickerPresenter()
  @State private var showsDeviceSmb = false
  @State private var showsBluRaySheet = false
  @State private var batchTransferRequest: NativeFileBatchTransferRequest?
  @State private var batchDeleteItems: [NativeFileItem]?
  @State private var recognition: NativeFileRecognition?
  @State private var recognizingItem: NativeFileItem?
  @State private var busyMessage: String?
  @State private var batchRenameRequest: NativeFileBatchRenameRequest?
  @State private var submitNotice: NativeFileSubmitNotice?
  @State private var queuedSubmitNotice: NativeFileSubmitNotice?

  /// 初始化文件管理器，支持通过 `moviepilot://files?storage=...&path=...` 直接落位至指定存储与目录。
  init(
    session: NativeSession, currentLanguage: AppLanguage, initialStorage: String? = nil,
    initialPath: String? = nil
  ) {
    self.session = session
    t = NativeFileStrings(language: currentLanguage)
    let storage =
      initialStorage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      ? initialStorage!.trimmingCharacters(in: .whitespacesAndNewlines)
      : "local"
    _activeStorage = State(initialValue: storage)
    var stack = [NativeFileItem(storage: storage, type: "dir", path: "/", name: "根目录")]
    if let rawPath = initialPath?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawPath.isEmpty, rawPath != "/"
    {
      let segments = rawPath.split(separator: "/").map(String.init)
      var currentPath = ""
      for segment in segments {
        currentPath += "/\(segment)"
        stack.append(
          NativeFileItem(storage: storage, type: "dir", path: currentPath + "/", name: segment))
      }
    }
    _pathStack = State(initialValue: stack)
  }

  /// 连续语义背景、一体化存储切换与面包屑地址栏、目录/文件玻璃列表。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          breadcrumbBar
          directorySearchBar
          let visibleItems = sortedItems
          if let feedback {
            feedbackBanner(feedback)
          }
          if isLoading && items.isEmpty {
            NativeCardListSkeletonView(count: 6, style: .fileRow)
              .transition(.opacity)
          } else if loadFailed && items.isEmpty {
            failureCard
          } else if visibleItems.isEmpty {
            emptyCard
          } else {
            LazyVStack(spacing: 10) {
              ForEach(visibleItems) { item in
                fileRow(item)
              }
            }
          }
        }
        .frame(maxWidth: 860)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await loadCurrentDirectory(forceRefresh: true) }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-files-scroll")
    }
    .safeAreaInset(edge: .bottom) {
      if isSelecting {
        batchActionTray
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.bottom, 8)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.easeInOut(duration: 0.2), value: isSelecting)
    .navigationTitle(isSelecting ? t("已选 %d 项", selectedItems.count) : t("文件管理"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      if isSelecting {
        ToolbarItem(placement: .topBarTrailing) {
          Button(t(allDisplayedSelected ? "取消全选" : "全选")) {
            if allDisplayedSelected {
              selectedIDs = []
            } else {
              selectedIDs = Set(sortedItems.map(\.id))
            }
          }
          .font(.footnote.weight(.semibold))
          .tint(NativeTheme.brand)
          .accessibilityIdentifier("native-files-select-all")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            exitSelectionMode()
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .tint(NativeTheme.brand)
          .accessibilityLabel(t("退出多选"))
          .accessibilityIdentifier("native-files-exit-selection")
        }
      } else if canManage {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            newFolderName = ""
            showingNewFolder = true
          } label: {
            Image(systemName: "folder.badge.plus")
          }
          .tint(.primary)
          .accessibilityLabel(t("添加文件夹"))
          .accessibilityIdentifier("native-files-add-folder")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            isSelecting = true
            selectedIDs = []
          } label: {
            Image(systemName: "checklist")
          }
          .tint(.primary)
          .accessibilityLabel(t("多选"))
          .accessibilityIdentifier("native-files-enter-selection")
        }
      }
    }
    .onChange(of: currentDirectory.id) { _ in fileQuery = "" }
    .task(id: attempt) { await loadStorages() }
    .task(id: "\(storageOptionsReady)|\(activeStorage)|\(currentDirectory.path)|\(attempt)") {
      guard storageOptionsReady else { return }
      await loadCurrentDirectory(forceRefresh: attempt > 0)
    }
    .sheet(item: $pendingTransfer, onDismiss: { presentQueuedSubmitNotice() }) { item in
      NativeManualTransferSheet(
        session: session,
        language: t.language,
        fileItem: item,
        initialStorages: storages
      ) { message, _ in
        queueSubmitNotice(message)
        guard activeStorage == item.storage else { return }
        Task { await loadCurrentDirectory(forceRefresh: true) }
      }
    }
    .sheet(item: $batchRenameRequest) { request in
      NativeFileBatchRenameSheet(session: session, targets: request.items, t: t) { message in
        guard let first = request.items.first else { return }
        let parent = URL(fileURLWithPath: first.path).deletingLastPathComponent().path
        invalidateNativeFileDirectory(storage: first.storage, path: parent, session: session)
        exitSelectionMode()
        guard activeStorage == first.storage else { return }
        feedback = NativeFileFeedback(isError: false, message: message)
        Task { await loadCurrentDirectory(forceRefresh: true) }
      }
    }
    .sheet(item: $pendingRename) { item in
      NativeFileRenameSheet(session: session, item: item, t: t) { message in
        invalidateNativeFileDirectory(
          storage: item.storage,
          path: URL(fileURLWithPath: item.path).deletingLastPathComponent().path, session: session)
        exitSelectionMode()
        guard activeStorage == item.storage else { return }
        feedback = NativeFileFeedback(isError: false, message: message)
        Task { await loadCurrentDirectory(forceRefresh: true) }
      }
    }
    .sheet(item: $batchTransferRequest, onDismiss: { presentQueuedSubmitNotice() }) { request in
      NativeManualTransferSheet(
        session: session,
        language: t.language,
        fileItems: request.items,
        initialStorages: storages
      ) { message, _ in
        exitSelectionMode()
        queueSubmitNotice(message)
        Task { await loadCurrentDirectory(forceRefresh: true) }
      }
    }
    .sheet(item: $recognition) { result in
      NativeFileRecognitionSheet(result: result, t: t)
    }
    .sheet(isPresented: $showsDeviceSmb) { NativeDeviceSmbPage() }
    .sheet(isPresented: $showsBluRaySheet) { NativeBluRaySheet() }
    .onDisappear {
      systemPicker.cancelPendingPresentation()
    }
    .confirmationDialog(
      t("删除选中项目"),
      isPresented: Binding(
        get: { batchDeleteItems != nil },
        set: { if !$0 { batchDeleteItems = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let targets = batchDeleteItems {
        Button(t("确认删除 %d 项", targets.count), role: .destructive) {
          Task { await deleteItems(targets) }
        }
      }
      Button(t("取消"), role: .cancel) {}
    } message: {
      Text(t("此操作无法撤销。"))
    }
    .overlay { busyOverlay }
    .alert(t("新建文件夹"), isPresented: $showingNewFolder) {
      TextField(t("文件夹名称"), text: $newFolderName)
      Button(t("创建")) {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task { await createFolder(named: name) }
      }
      Button(t("取消"), role: .cancel) {}
    } message: {
      Text(t("将在 %@ 下创建新目录。", currentDirectory.path))
    }
    .alert(
      t("删除项目"),
      isPresented: Binding(
        get: { pendingDelete != nil },
        set: { if !$0 { pendingDelete = nil } }
      ),
      presenting: pendingDelete
    ) { item in
      Button(t("确认删除"), role: .destructive) {
        Task { await deleteItem(item) }
      }
      Button(t("取消"), role: .cancel) {}
    } message: { item in
      Text(t("确认删除「%@」吗？此操作无法撤销。", item.displayName))
    }
    .alert(
      submitNotice?.title ?? t("提交结果"),
      isPresented: Binding(
        get: { submitNotice != nil },
        set: { if !$0 { submitNotice = nil } }
      )
    ) {
      Button(t("知道了")) { submitNotice = nil }
    } message: {
      Text(submitNotice?.message ?? "")
    }
  }

  /// 当前用户具备管理权限时允许新建目录、整理、重命名与删除文件。
  private var canManage: Bool {
    session.user.isSuperuser || session.user.allows(.init(category: .manage))
  }

  private enum NativeFileCategory {
    case directory, video, audio, subtitle, lyrics, other
  }

  private static let subtitleExtensions: Set<String> = [
    "srt", "ass", "ssa", "sub", "sup", "vtt", "smi", "idx",
  ]
  private static let lyricsExtensions: Set<String> = ["lrc"]
  private static let recognizeCategories: Set<NativeFileCategory> = [.video, .audio]
  private static let scrapeCategories: Set<NativeFileCategory> = [.directory, .video, .audio]
  private static let transferCategories: Set<NativeFileCategory> = [
    .directory, .video, .audio, .subtitle, .lyrics,
  ]

  /// 多选集合只包含当前筛选结果中仍可见的项目。
  private var selectedItems: [NativeFileItem] {
    sortedItems.filter { selectedIDs.contains($0.id) }
  }

  private var allDisplayedSelected: Bool {
    !sortedItems.isEmpty && sortedItems.allSatisfy { selectedIDs.contains($0.id) }
  }

  /// 当前多选目标是否满足重命名条件（单选支持任意文件/目录重命名，多选支持媒体文件智能批量重命名）。
  private var canBatchRenameSelected: Bool {
    guard canManage, !selectedItems.isEmpty else { return false }
    if selectedItems.count == 1 { return true }
    return selectedItems.allSatisfy { !$0.isDirectory }
      && selectedItems.allSatisfy { Self.recognizeCategories.contains(category(of: $0)) }
  }

  /// 多选模式下底部悬浮批量操作栏（整理 / 重命名 / 删除 / 全选），全部按钮提供 >=44pt 触控热区。
  private var batchActionTray: some View {
    let targets = selectedItems
    let hasSelection = !targets.isEmpty
    let hasTransferable = targets.contains { Self.transferCategories.contains(category(of: $0)) }
    return HStack(spacing: 6) {
      batchTrayButton(
        title: t("整理"),
        systemImage: "tray.and.arrow.down",
        tint: NativeTheme.brand,
        disabled: !hasTransferable,
        accessibilityID: "native-files-batch-transfer"
      ) {
        beginTransfer(targets)
      }

      if canManage {
        batchTrayButton(
          title: t("重命名"),
          systemImage: "pencil",
          tint: .primary,
          disabled: !canBatchRenameSelected,
          accessibilityID: "native-files-batch-rename"
        ) {
          if targets.count == 1, let first = targets.first {
            pendingRename = first
          } else if targets.count > 1 {
            batchRenameRequest = NativeFileBatchRenameRequest(items: targets)
          }
        }

        batchTrayButton(
          title: t("删除"),
          systemImage: "trash",
          tint: NativeTheme.danger,
          disabled: !hasSelection,
          role: .destructive,
          accessibilityID: "native-files-batch-delete"
        ) {
          beginDelete(targets)
        }
      }

      batchTrayButton(
        title: t(allDisplayedSelected ? "取消全选" : "全选"),
        systemImage: allDisplayedSelected ? "checklist.unchecked" : "checklist.checked",
        tint: .primary,
        disabled: sortedItems.isEmpty,
        accessibilityID: "native-files-batch-select-all"
      ) {
        if allDisplayedSelected {
          selectedIDs = []
        } else {
          selectedIDs = Set(sortedItems.map(\.id))
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .frame(maxWidth: 540)
    .background {
      RoundedRectangle(cornerRadius: 22, style: .continuous)
        .fill(.ultraThinMaterial)
        .overlay {
          RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
        }
    }
    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    .accessibilityIdentifier("native-files-batch-tray")
  }

  /// 批量操作栏单个标准按钮，确保纵向与横向点击热区均不小于 44pt。
  private func batchTrayButton(
    title: String,
    systemImage: String,
    tint: Color,
    disabled: Bool,
    role: ButtonRole? = nil,
    accessibilityID: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(role: role, action: action) {
      VStack(spacing: 3) {
        Image(systemName: systemImage)
          .font(.system(size: 16, weight: .semibold))
        Text(title)
          .font(.caption2.weight(.semibold))
          .lineLimit(1)
      }
      .foregroundStyle(disabled ? Color.secondary.opacity(0.45) : tint)
      .frame(maxWidth: .infinity, minHeight: 46)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .accessibilityIdentifier(accessibilityID)
  }

  /// 结束多选时一并清除被筛选隐藏的选择。
  private func exitSelectionMode() {
    isSelecting = false
    selectedIDs = []
  }

  /// 按完整存储身份切换选择，避免同名条目串选。
  private func toggleSelection(_ item: NativeFileItem) {
    if selectedIDs.contains(item.id) {
      selectedIDs.remove(item.id)
    } else {
      selectedIDs.insert(item.id)
    }
  }

  private func category(of item: NativeFileItem) -> NativeFileCategory {
    if item.isDirectory { return .directory }
    let ext = item.normalizedExtension
    if Self.lyricsExtensions.contains(ext) || item.path.lowercased().hasSuffix(".lyricsfile.yaml") {
      return .lyrics
    }
    if Self.subtitleExtensions.contains(ext) { return .subtitle }
    switch PlayableMediaFormat.kind(forExtension: ext, includeStreaming: false) {
    case .audio?: return .audio
    case .video?: return .video
    default: return .other
    }
  }

  private func splitTargets(
    _ targets: [NativeFileItem], allowed: Set<NativeFileCategory>
  ) -> ([NativeFileItem], Int) {
    let supported = targets.filter { allowed.contains(category(of: $0)) }
    return (supported, targets.count - supported.count)
  }

  /// 将协议中的已知媒体类型归一到共享文案键。
  fileprivate static func mediaTypeKey(_ raw: String) -> String? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    switch value.lowercased() {
    case "movie", "film", "电影": return "电影"
    case "tv", "series", "电视剧", "剧集": return "电视剧"
    case "anime", "animation", "动漫", "动画": return "动漫"
    case "music", "音乐": return "音乐"
    case "variety", "综艺": return "综艺"
    case "documentary", "纪录片": return "纪录片"
    default: return nil
    }
  }

  /// 报告不能用于本次操作的所选文件数。
  private func reportIgnored(_ count: Int) {
    guard count > 0 else { return }
    feedback = NativeFileFeedback(isError: false, message: t("已忽略 %d 个不支持的项目。", count))
  }

  /// 修剪服务端或输入框的文案，把空白值留给调用者处理。
  private func nonEmpty(_ value: String?) -> String? {
    let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }

  private func handleRowTap(_ item: NativeFileItem) {
    if isSelecting {
      toggleSelection(item)
    } else if item.isDirectory {
      pathStack.append(item)
    } else if session.user.allows(.init(category: .library)),
      NativeMediaPlaybackLauncher.isPlayableMediaExtension(item.fileExtension)
    {
      Task { await playLocalFile(item) }
    }
  }

  /// 使用正式业务信封读取结果，失败保留准确错误，不把包装对象误判为空识别。
  private func beginRecognize(_ item: NativeFileItem) {
    guard !item.isDirectory else { return }
    guard recognizingItem == nil, busyMessage == nil else { return }
    recognizingItem = item
    busyMessage = t("正在识别「%@」…", item.displayName)
    Task {
      defer {
        recognizingItem = nil
        busyMessage = nil
      }
      do {
        let endpoint = try FileRecognitionContext.endpoint(path: item.path)
        let context = try await session.request(endpoint, as: FileRecognitionContext.self).value
        recognition = makeRecognition(item: item, context: context)
      } catch {
        recognition = NativeFileRecognition(
          fileName: item.displayName, error: t("识别失败：%@", error.localizedDescription))
      }
    }
  }

  /// 将识别上下文投影为弹窗信息，真实空结果继续提示未识别。
  private func makeRecognition(
    item: NativeFileItem, context: FileRecognitionContext
  ) -> NativeFileRecognition {
    let media = context.mediaInfo
    let meta = context.metaInfo
    guard
      let title = nonEmpty(media?.title) ?? nonEmpty(media?.name) ?? nonEmpty(meta?.name)
        ?? nonEmpty(meta?.title)
    else {
      return NativeFileRecognition(
        fileName: item.displayName, error: t("未识别到媒体信息，请检查文件命名或稍后重试。"))
    }
    let mediaTypeRaw = nonEmpty(media?.type) ?? nonEmpty(meta?.type) ?? ""
    let typeKey = Self.mediaTypeKey(mediaTypeRaw)
    let rawCategory =
      nonEmpty(media?.libraryCategory) ?? nonEmpty(media?.category) ?? nonEmpty(meta?.category)
    let categoryKey = Self.mediaTypeKey(rawCategory ?? "")
    let category = categoryKey.map { t($0) } ?? rawCategory ?? typeKey.map { t($0) } ?? mediaTypeRaw
    let isMovie = typeKey == "电影" || categoryKey == "电影"
    let episodeText: String? = {
      if let season = meta?.beginSeason, let episode = meta?.beginEpisode {
        return String(format: "S%02dE%02d", season, episode)
      }
      return nonEmpty(meta?.seasonEpisode)
    }()
    return NativeFileRecognition(
      fileName: item.displayName,
      title: title,
      originalTitle: nonEmpty(media?.originalTitle) ?? nonEmpty(media?.enTitle),
      category: category.isEmpty ? nil : category,
      year: nonEmpty(media?.year) ?? nonEmpty(meta?.year),
      seasonEpisode: isMovie ? nil : episodeText,
      resolution: nonEmpty(meta?.resourcePix),
      resourceType: nonEmpty(meta?.resourceType),
      resourceTeam: nonEmpty(meta?.resourceTeam),
      videoEncode: nonEmpty(meta?.videoEncode),
      audioEncode: nonEmpty(meta?.audioEncode),
      mediaSource: nonEmpty(media?.mediaSource) ?? nonEmpty(meta?.mediaSource),
      webSource: nonEmpty(meta?.webSource),
      overview: nonEmpty(media?.overview),
      isMovie: isMovie,
      error: nil)
  }

  /// 提交成功时统一用弹窗提示，任务完成由 MoviePilot 服务端通知，App 内不再等待。
  private func makeSubmitNotice(_ message: String) -> NativeFileSubmitNotice {
    if message == "已提交服务器" {
      return NativeFileSubmitNotice(
        title: t("已提交服务器"), message: t("任务已提交到服务器，完成后由 MoviePilot 通知。"))
    }
    return NativeFileSubmitNotice(title: t("提交结果"), message: message)
  }

  private func presentSubmitNotice(_ message: String) {
    submitNotice = makeSubmitNotice(message)
  }

  private func queueSubmitNotice(_ message: String) {
    queuedSubmitNotice = makeSubmitNotice(message)
  }

  /// 等整理弹窗完全关闭后再弹出提交结果，避免与 sheet 的呈现过程冲突。
  private func presentQueuedSubmitNotice() {
    guard let notice = queuedSubmitNotice else { return }
    queuedSubmitNotice = nil
    submitNotice = notice
  }

  /// 筛出可提交刮削的项目，并提示被跳过的数量。
  private func beginScrape(_ targets: [NativeFileItem]) {
    let (supported, ignored) = splitTargets(targets, allowed: Self.scrapeCategories)
    reportIgnored(ignored)
    guard !supported.isEmpty else { return }
    exitSelectionMode()
    Task { await scrape(supported) }
  }

  /// 请求刮削并反馈部分失败的数量及第一条错误。
  private func scrape(_ targets: [NativeFileItem]) async {
    var failed = 0
    var firstError: String?
    for item in targets {
      do {
        let endpoint = try APIEndpoint(
          path: ["media", "scrape", item.storage],
          method: .post,
          body: try JSONEncoder().encode(item),
          responseContract: .payload,
          timeout: 300)
        let resp = try await session.request(
          endpoint, as: NativeManualTransferEnvelope<JSONValue>.self
        ).value
        if resp.success == false {
          failed += 1
          if firstError == nil { firstError = nonEmpty(resp.message) }
        }
      } catch {
        failed += 1
        if firstError == nil { firstError = error.localizedDescription }
      }
    }
    if failed == 0 {
      presentSubmitNotice("已提交服务器")
    } else {
      submitNotice = NativeFileSubmitNotice(
        title: t("提交结果"),
        message: t.withDetail(t("已提交 %d 项，失败 %d 项", targets.count - failed, failed), firstError))
    }
  }

  private func beginTransfer(_ targets: [NativeFileItem]) {
    let (supported, ignored) = splitTargets(targets, allowed: Self.transferCategories)
    reportIgnored(ignored)
    guard let first = supported.first else { return }
    if supported.count == 1 {
      pendingTransfer = first
    } else {
      batchTransferRequest = NativeFileBatchTransferRequest(items: supported)
    }
  }

  private func beginDelete(_ targets: [NativeFileItem]) {
    guard !targets.isEmpty else { return }
    if targets.count == 1 {
      pendingDelete = targets.first
    } else {
      batchDeleteItems = targets
    }
  }

  /// 删除确认过的项目并刷新当前目录，保留批量操作的失败反馈。
  private func deleteItems(_ targets: [NativeFileItem]) async {
    guard !targets.isEmpty else { return }
    batchDeleteItems = nil
    var failed = 0
    var firstError: String?
    for item in targets {
      do {
        let endpoint = try APIEndpoint(
          path: ["storage", "delete"], method: .post, body: try JSONEncoder().encode(item))
        try await session.perform(endpoint)
      } catch {
        failed += 1
        if firstError == nil { firstError = error.localizedDescription }
      }
    }
    exitSelectionMode()
    invalidateNativeFileDirectory(
      storage: currentDirectory.storage, path: currentDirectory.path, session: session)
    await loadCurrentDirectory(forceRefresh: true)
    feedback = NativeFileFeedback(
      isError: failed > 0,
      message: failed == 0
        ? t("已删除 %d 项。", targets.count)
        : t.withDetail(t("已删除 %d 项，失败 %d 项", targets.count - failed, failed), firstError))
  }

  @ViewBuilder
  private var busyOverlay: some View {
    if let busyMessage {
      ZStack {
        Color.black.opacity(0.28).ignoresSafeArea()
        VStack(spacing: 10) {
          ProgressView()
          Text(busyMessage)
            .font(.footnote)
            .multilineTextAlignment(.center)
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      }
    }
  }

  /// 当前处于栈顶的目录节点。
  private var currentDirectory: NativeFileItem {
    pathStack.last
      ?? NativeFileItem(storage: activeStorage, type: "dir", path: "/", name: "根目录")
  }

  /// 按当前筛选与排序条件整理目录与文件列表（文件夹始终置前，名称采用自然数字序对比）。
  private var sortedItems: [NativeFileItem] {
    let names = DirectoryNameFilter(fileQuery)
    let filtered = items.filter { item in
      guard fileQuery.isEmpty || names.matches(item.displayName) else { return false }
      return switch fileFilter {
      case .all: true
      case .directories: item.isDirectory
      case .files: !item.isDirectory
      }
    }
    return filtered.sorted { lhs, rhs in
      if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
      switch fileSort {
      case .nameAsc:
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      case .nameDesc:
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedDescending
      case .typeAsc:
        let extCmp = lhs.normalizedExtension.localizedStandardCompare(rhs.normalizedExtension)
        if extCmp != .orderedSame { return extCmp == .orderedAscending }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      case .sizeDesc:
        let lSize = lhs.size ?? 0
        let rSize = rhs.size ?? 0
        if lSize != rSize { return lSize > rSize }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      case .sizeAsc:
        let lSize = lhs.size ?? 0
        let rSize = rhs.size ?? 0
        if lSize != rSize { return lSize < rSize }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      case .timeDesc:
        let lTime = lhs.modifyTime ?? 0
        let rTime = rhs.modifyTime ?? 0
        if lTime != rTime { return lTime > rTime }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      case .timeAsc:
        let lTime = lhs.modifyTime ?? 0
        let rTime = rhs.modifyTime ?? 0
        if lTime != rTime { return lTime < rTime }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
      }
    }
  }

  /// 当前选中存储器的展示名称。
  private var activeStorageTitle: String {
    if let storage = storages.first(where: { $0.value == activeStorage }) {
      return storageDisplayTitle(storage)
    }
    return activeStorage
  }

  /// 仅翻译客户端在存储选项载入前显示的默认本地名称。
  private func storageDisplayTitle(_ storage: NativeStorageOption) -> String {
    storageOptionsReady ? storage.title : t("本地存储")
  }

  /// 复用整目录响应，清空输入即时恢复原列表，保留当前排序和类型筛选。
  private var directorySearchBar: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(t("筛选当前目录（支持 * ?）"), text: $fileQuery)
        .textFieldStyle(.plain)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .submitLabel(.search)
        .accessibilityIdentifier("native-files-search-field")
      if !fileQuery.isEmpty {
        Button {
          fileQuery = ""
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("清空搜索"))
      }
    }
    .font(.subheadline)
    .padding(.horizontal, 13)
    .padding(.vertical, 10)
    .background(NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  /// 一体化文件管理器地址栏：首项为存储器下拉切换菜单，后续拼接可点击跳转的横向滚动路径面包屑。
  private var breadcrumbBar: some View {
    CinematicPanel(padding: 8) {
      HStack(spacing: 8) {
        ScrollViewReader { proxy in
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
              Menu {
                let localStorage =
                  storages.first(where: {
                    $0.value == "local" || $0.type == "local"
                  }) ?? storages.first
                if let localStorage {
                  storageMenuButton(localStorage)
                }
                Divider()
                Button {
                  // 本地视频可能体积较大，保持 `asCopy: false` 并由 `SecurityScopedResourceLease` 原地授权播放。
                  systemPicker.presentFilePicker(
                    contentTypes: [.movie, .video, .audio],
                    allowsMultipleSelection: false,
                    asCopy: false,
                    waitForMenuDismissal: true
                  ) { urls in
                    guard let url = urls.first,
                      let kind = PlayableMediaFormat.kind(
                        forExtension: url.pathExtension, includeStreaming: false)
                    else {
                      feedback = NativeFileFeedback(isError: true, message: t("无法识别所选本地媒体格式。"))
                      return
                    }
                    let lease = SecurityScopedResourceLease(url: url)
                    Task { @MainActor in
                      NativeMediaPlaybackLauncher.shared.enqueueOrPlayLocalFile(
                        url: url, title: url.lastPathComponent, kind: kind,
                        securityScopeLease: lease, deleteAfterClose: false)
                    }
                  }
                } label: {
                  Label(t("本机媒体"), systemImage: "iphone")
                }
                Button {
                  showsDeviceSmb = true
                } label: {
                  Label(t("设备 SMB"), systemImage: "externaldrive.connected.to.line.below")
                }
                Button {
                  showsBluRaySheet = true
                } label: {
                  Label(t("蓝光光盘"), systemImage: "opticaldisc")
                }
                let otherStorages = storages.filter { $0.value != localStorage?.value }
                if !otherStorages.isEmpty {
                  Divider()
                  ForEach(otherStorages) { storage in
                    storageMenuButton(storage)
                  }
                }
              } label: {
                HStack(spacing: 5) {
                  NativeBrandIcon(
                    kind: .storage,
                    type: storages.first(where: { $0.value == activeStorage })?.type
                      ?? activeStorage,
                    size: 18, cornerRadius: 5)
                  Text(activeStorageTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                  Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background {
                  RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(NativeTheme.brand.opacity(0.18))
                    .overlay {
                      RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(NativeTheme.brand.opacity(0.32), lineWidth: 0.6)
                    }
                }
              }
              .accessibilityLabel(t("切换存储器 %@", activeStorageTitle))
              .accessibilityIdentifier("native-files-storage-menu")

              ForEach(Array(pathStack.enumerated()), id: \.offset) { index, segment in
                let isLast = index == pathStack.count - 1
                let isImmediateParent = pathStack.count > 1 && index == pathStack.count - 2
                let title = index == 0 ? t("根目录") : segment.displayName

                Image(systemName: "chevron.right")
                  .font(.system(size: 9.5, weight: .semibold))
                  .foregroundStyle(.tertiary)
                  .padding(.horizontal, 1)

                if isLast {
                  Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background {
                      RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(NativeTheme.chipFill)
                    }
                    .id("crumb-\(index)")
                } else {
                  Button {
                    pathStack = Array(pathStack.prefix(index + 1))
                  } label: {
                    Text(title)
                      .font(.caption.weight(.medium))
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                      .padding(.horizontal, 7)
                      .padding(.vertical, 5)
                      .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                          .fill(NativeTheme.chipFill.opacity(0.6))
                      }
                  }
                  .buttonStyle(.plain)
                  .id("crumb-\(index)")
                  .accessibilityIdentifier(
                    isImmediateParent ? "native-files-up" : "native-files-crumb-\(index)")
                }
              }
            }
            .padding(.horizontal, 2)
          }
          .onChange(of: pathStack.count) { count in
            withAnimation(.easeOut(duration: 0.2)) {
              proxy.scrollTo("crumb-\(max(count - 1, 0))", anchor: .trailing)
            }
          }
        }

        Menu {
          Section(t("排列顺序")) {
            ForEach(FileSort.allCases) { option in
              Button {
                fileSort = option
              } label: {
                if fileSort == option {
                  Label(t(option.rawValue), systemImage: "checkmark")
                } else {
                  Text(t(option.rawValue))
                }
              }
            }
          }
          Section(t("筛选")) {
            ForEach(FileFilter.allCases) { option in
              Button {
                fileFilter = option
              } label: {
                if fileFilter == option {
                  Label(t(option.rawValue), systemImage: "checkmark")
                } else {
                  Text(t(option.rawValue))
                }
              }
            }
          }
        } label: {
          HStack(spacing: 3) {
            Text(t(fileSort.shortLabel))
              .font(.caption2.weight(.medium))
              .foregroundStyle(.primary)
            Image(systemName: "chevron.down")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 7)
          .padding(.vertical, 5)
          .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(NativeTheme.chipFill)
          }
        }
        .accessibilityLabel(t("文件排列顺序 %@", t(fileSort.rawValue)))
        .accessibilityIdentifier("native-files-sort-menu")

        Text(t("%d 项", sortedItems.count))
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.secondary)
          .padding(.trailing, 4)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-files-address-bar")
  }

  /// 存储下拉项保持 `/storage/options` 原始名称，仅以勾选标识当前实例。
  @ViewBuilder
  private func storageMenuButton(_ storage: NativeStorageOption) -> some View {
    Button {
      if storage.value == activeStorage {
        if pathStack.count > 1 {
          pathStack = Array(pathStack.prefix(1))
        }
      } else {
        switchStorage(to: storage.value)
      }
    } label: {
      if storage.value == activeStorage {
        Label(storageDisplayTitle(storage), systemImage: "checkmark")
      } else {
        Text(storageDisplayTitle(storage))
      }
    }
  }

  /// 单个目录或文件玻璃行；可播放音视频支持一键拉起原生本地播放器及完整长按菜单（整理/重命名/删除）。
  private func fileRow(_ item: NativeFileItem) -> some View {
    let playable =
      !item.isDirectory && session.user.allows(.init(category: .library))
      && NativeMediaPlaybackLauncher.isPlayableMediaExtension(item.fileExtension)
    let isOpeningPlay = playingFilePath == item.path
    let selected = selectedIDs.contains(item.id)
    return CinematicPanel(padding: 12) {
      HStack(spacing: 12) {
        if isSelecting {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(selected ? NativeTheme.brand : Color.secondary)
            .accessibilityLabel(t(selected ? "已选中" : "未选中"))
        }
        Button {
          handleRowTap(item)
        } label: {
          HStack(spacing: 12) {
            Group {
              if isOpeningPlay {
                ProgressView().controlSize(.mini).tint(.primary)
              } else {
                Image(systemName: item.symbolName)
                  .font(.title3.weight(.medium))
                  .foregroundStyle(item.isDirectory ? NativeTheme.brand : .primary)
              }
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 3) {
              Text(item.displayName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
              if let meta = item.isDirectory ? t("文件夹") : item.metadataSummary {
                Text(meta)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
            }
            Spacer(minLength: 4)
            if !isSelecting {
              if item.isDirectory {
                Image(systemName: "chevron.right")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.tertiary)
              } else if playable {
                Image(systemName: "play.circle.fill")
                  .font(.title3)
                  .foregroundStyle(NativeTheme.brand)
              }
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-file-open-\(item.safeIdentifier)")

        Menu {
          fileActionMenu(for: item)
        } label: {
          Image(systemName: "ellipsis")
            .font(.body.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(t("更多操作"))
        .accessibilityIdentifier("native-file-actions-\(item.safeIdentifier)")
      }
    }
    .overlay {
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(NativeTheme.brand.opacity(0.65), lineWidth: 1.2)
        .opacity(isSelecting && selected ? 1 : 0)
        .allowsHitTesting(false)
    }
    .onLongPressGesture {
      if !isSelecting { isSelecting = true }
      toggleSelection(item)
    }
  }

  /// 行内操作菜单：单选时提供识别/刮削/重命名/整理/删除，批量时收敛为刮削/整理/删除。
  @ViewBuilder
  private func fileActionMenu(for item: NativeFileItem) -> some View {
    let targets = isSelecting && !selectedItems.isEmpty ? selectedItems : [item]
    if targets.count >= 2 {
      if canManage {
        Button {
          beginScrape(targets)
        } label: {
          Label(t("刮削 (%d)", targets.count), systemImage: "wand.and.stars")
        }
      }
      Button {
        beginTransfer(targets)
      } label: {
        Label(t("整理 (%d)", targets.count), systemImage: "tray.and.arrow.down")
      }
      if canManage && targets.allSatisfy({ !$0.isDirectory })
        && targets.allSatisfy({ Self.recognizeCategories.contains(category(of: $0)) })
      {
        Button {
          batchRenameRequest = NativeFileBatchRenameRequest(items: targets)
        } label: {
          Label(t("智能重命名 (%d)", targets.count), systemImage: "wand.and.stars")
        }
      }
      if canManage {
        Divider()
        Button(role: .destructive) {
          beginDelete(targets)
        } label: {
          Label(t("删除 (%d)", targets.count), systemImage: "trash")
        }
      }
    } else if let target = targets.first {
      let targetCategory = category(of: target)
      if Self.recognizeCategories.contains(targetCategory) {
        Button {
          beginRecognize(target)
        } label: {
          Label(t("识别"), systemImage: "wand.and.stars")
        }
      }
      if canManage && Self.scrapeCategories.contains(targetCategory) {
        Button {
          beginScrape([target])
        } label: {
          Label(t("刮削"), systemImage: "magnifyingglass")
        }
      }
      if canManage {
        Button {
          pendingRename = target
        } label: {
          Label(t("重命名"), systemImage: "pencil")
        }
      }
      if Self.transferCategories.contains(targetCategory) {
        Button {
          beginTransfer([target])
        } label: {
          Label(t("整理"), systemImage: "tray.and.arrow.down")
        }
      }
      if canManage {
        Divider()
        Button(role: .destructive) {
          beginDelete([target])
        } label: {
          Label(t("删除"), systemImage: "trash")
        }
      }
    }
  }

  /// 通过当前实例存储流接口下载并拉起原生本地播放器播放该文件。
  private func playLocalFile(_ item: NativeFileItem) async {
    guard playingFilePath == nil else { return }
    playingFilePath = item.path
    defer { playingFilePath = nil }
    let error = await NativeMediaPlaybackLauncher.shared.playStorageFile(
      session: session,
      storage: item.storage,
      path: item.path,
      fileName: item.displayName)
    if let error {
      feedback = NativeFileFeedback(isError: true, message: error)
    }
  }

  /// 轻量操作反馈条。
  private func feedbackBanner(_ feedback: NativeFileFeedback) -> some View {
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
    .accessibilityIdentifier("native-files-feedback")
  }

  /// 空目录状态卡片。
  private var emptyCard: some View {
    CinematicPanel {
      VStack(spacing: 10) {
        Image(systemName: "folder")
          .font(.largeTitle)
          .foregroundStyle(.secondary)
        Text(t(items.isEmpty ? "当前目录为空" : "无符合筛选条件的项目")).font(.headline)
      }
      .frame(maxWidth: .infinity, minHeight: 150)
    }
  }

  /// 载入失败卡片。
  private var failureCard: some View {
    CinematicPanel {
      VStack(alignment: .leading, spacing: 10) {
        Label(t("暂时无法读取目录列表"), systemImage: "exclamationmark.triangle").font(.headline)
        Button(t("重试")) { attempt += 1 }
          .frame(minHeight: 44)
          .accessibilityIdentifier("native-files-retry")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// 切换存储源时重置目录和操作反馈，避免把另一账号的结果显示在当前列表。
  private func switchStorage(to storage: String) {
    guard storage != activeStorage else { return }
    activeStorage = storage
    pathStack = [NativeFileItem(storage: storage, type: "dir", path: "/", name: "根目录")]
    items = []
    feedback = nil
    loadFailed = false
    exitSelectionMode()
  }

  /// 读取可用存储选项（`GET /api/v1/storage/options`）。
  private func loadStorages() async {
    guard let endpoint = try? APIEndpoint(path: ["storage", "options"]),
      let loaded = try? await session.request(endpoint, as: [NativeStorageOption].self).value,
      !loaded.isEmpty
    else {
      guard !Task.isCancelled else { return }
      loadFailed = true
      isLoading = false
      return
    }
    guard !Task.isCancelled else { return }
    storages = loaded
    let reference = NativeStorageOption.resolve(activeStorage, in: loaded)
    if reference != activeStorage {
      activeStorage = reference
      pathStack = pathStack.map { $0.withStorage(reference) }
    }
    storageOptionsReady = true
  }

  /// 请求当前目录内容（`POST /api/v1/storage/list`）；命中目录缓存时静默复用，下拉刷新强制重拉。
  private func loadCurrentDirectory(forceRefresh: Bool = false) async {
    let directory = currentDirectory
    let reference = activeStorage
    let cacheKey = "files|\(reference)|\(directory.path)"
    if !forceRefresh,
      let cached: [NativeFileItem] = NativePageDataCache.shared.get(cacheKey, session: session)
    {
      items = cached
      isLoading = false
      loadFailed = false
      return
    }
    if items.isEmpty { isLoading = true }
    loadFailed = false
    defer {
      if !Task.isCancelled, activeStorage == reference, currentDirectory.id == directory.id {
        isLoading = false
      }
    }
    do {
      let body = try JSONEncoder().encode(directory)
      let endpoint = try APIEndpoint(
        path: ["storage", "list"], method: .post, body: body, timeout: 30)
      let loaded = try await session.request(endpoint, as: [NativeFileItem].self).value
      try Task.checkCancellation()
      guard activeStorage == reference, currentDirectory.id == directory.id else { return }
      items = loaded
      NativePageDataCache.shared.set(loaded, for: cacheKey, session: session)
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled, activeStorage == reference, currentDirectory.id == directory.id
      else { return }
      if items.isEmpty { loadFailed = true }
    }
  }

  /// 单次提交创建子目录（`POST /api/v1/storage/mkdir?name=...`）。
  private func createFolder(named name: String) async {
    guard canManage else { return }
    let directory = currentDirectory
    do {
      let body = try JSONEncoder().encode(directory)
      let endpoint = try APIEndpoint(
        path: ["storage", "mkdir"],
        method: .post,
        query: [URLQueryItem(name: "name", value: name)],
        body: body)
      try await session.perform(endpoint)
      try Task.checkCancellation()
      invalidateNativeFileDirectory(
        storage: directory.storage, path: directory.path, session: session)
      guard activeStorage == directory.storage, currentDirectory.id == directory.id else { return }
      feedback = NativeFileFeedback(isError: false, message: t("已创建文件夹「%@」。", name))
      await loadCurrentDirectory(forceRefresh: true)
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled, activeStorage == directory.storage,
        currentDirectory.id == directory.id
      else { return }
      feedback = NativeFileFeedback(isError: true, message: t("创建文件夹失败，请检查权限或路径。"))
    }
  }

  /// 二次确认后单次删除文件或目录（`POST /api/v1/storage/delete`）。
  private func deleteItem(_ item: NativeFileItem) async {
    guard canManage else { return }
    let directory = currentDirectory
    do {
      let body = try JSONEncoder().encode(item)
      let endpoint = try APIEndpoint(path: ["storage", "delete"], method: .post, body: body)
      try await session.perform(endpoint)
      try Task.checkCancellation()
      let parent = URL(fileURLWithPath: item.path).deletingLastPathComponent().path
      invalidateNativeFileDirectory(storage: item.storage, path: parent, session: session)
      guard activeStorage == item.storage, currentDirectory.id == directory.id,
        directory.storage == item.storage
      else { return }
      items.removeAll { $0.id == item.id }
      NativePageDataCache.shared.set(
        items, for: "files|\(activeStorage)|\(currentDirectory.path)", session: session)
      exitSelectionMode()
      feedback = NativeFileFeedback(isError: false, message: t("已删除「%@」。", item.displayName))
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled, activeStorage == item.storage,
        currentDirectory.id == directory.id, directory.storage == item.storage
      else { return }
      feedback = NativeFileFeedback(isError: true, message: t("删除失败，请稍后重试。"))
    }
  }
}

/// 智能重命名弹窗：支持一键识别推荐命名（`GET /api/v1/transfer/name`）及目录递归重命名（`POST /api/v1/storage/rename`）。
@MainActor
private struct NativeFileRenameSheet: View {
  let session: NativeSession
  let item: NativeFileItem
  let t: NativeFileStrings
  let onRenamed: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var newName: String
  @State private var recursive = false
  @State private var isRecommending = false
  @State private var isSubmitting = false
  @State private var statusMessage: String?
  @State private var statusIsError = false
  @State private var renameProgress: Double?
  @State private var renameProgressText: String?

  /// 使用实际文件名初始化右侧输入，并继承文件管理页的实例语言。
  init(
    session: NativeSession, item: NativeFileItem, t: NativeFileStrings,
    onRenamed: @escaping (String) -> Void
  ) {
    self.session = session
    self.item = item
    self.t = t
    self.onRenamed = onRenamed
    _newName = State(initialValue: item.displayName)
  }

  /// 沿用文件操作半模态及单行输入布局。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            CinematicPanel(padding: 0) {
              VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                  Image(systemName: item.symbolName)
                    .foregroundStyle(NativeTheme.brand)
                  Text(item.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                CinematicFormDivider()

                HStack(spacing: 12) {
                  Text(t("新名称"))
                    .font(.body)
                    .foregroundStyle(.primary)
                  Spacer(minLength: 8)
                  TextField(t("输入新的文件名或目录名"), text: $newName)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("native-files-rename-name")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 50)

                CinematicFormDivider()

                Button {
                  Task { await recommendName() }
                } label: {
                  HStack(spacing: 8) {
                    if isRecommending {
                      ProgressView().controlSize(.small)
                    } else {
                      Image(systemName: "text.viewfinder")
                        .foregroundStyle(NativeTheme.brand)
                    }
                    Text(t(isRecommending ? "正在智能识别命名…" : "智能识别推荐命名"))
                      .font(.body)
                      .foregroundStyle(NativeTheme.brand)
                    Spacer()
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                  .frame(minHeight: 50)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isRecommending || isSubmitting)

                if item.isDirectory {
                  CinematicFormDivider()
                  Toggle(isOn: $recursive) {
                    VStack(alignment: .leading, spacing: 2) {
                      Text(t("递归智能重命名目录内媒体"))
                        .font(.body)
                        .foregroundStyle(.primary)
                      Text(t("按当前命名规则同步识别并重命名目录内音视频与字幕文件"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                  }
                  .tint(NativeTheme.brand)
                  .padding(.horizontal, 16)
                  .padding(.vertical, 12)
                }
              }
            }

            if isSubmitting, let renameProgress {
              CinematicPanel(padding: 11) {
                VStack(alignment: .leading, spacing: 6) {
                  ProgressView(value: min(max(renameProgress, 0), 100), total: 100)
                  Text(renameProgressText ?? t("正在准备批量重命名…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            if let statusMessage {
              CinematicPanel(padding: 11) {
                HStack(spacing: 8) {
                  Image(
                    systemName: statusIsError
                      ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                  )
                  .foregroundStyle(statusIsError ? NativeTheme.warning : NativeTheme.success)
                  Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
      }
      .navigationTitle(t("重命名"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(t("取消")) { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await submitRename() }
          } label: {
            if isSubmitting {
              ProgressView().controlSize(.small).tint(.primary)
            } else {
              Text(t("确认"))
                .fontWeight(.semibold)
            }
          }
          .tint(.primary)
          .disabled(
            isSubmitting || newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 请求文件的推荐名称，并保留用户可继续编辑的草稿。
  private func recommendName() async {
    isRecommending = true
    statusMessage = nil
    defer { isRecommending = false }
    do {
      let endpoint = try APIEndpoint(
        path: ["transfer", "name"],
        query: [
          URLQueryItem(name: "path", value: item.path),
          URLQueryItem(name: "filetype", value: item.isDirectory ? "dir" : "file"),
        ],
        responseContract: .payload,
        timeout: 30)
      let resp = try await session.request(
        endpoint, as: NativeRecommendNameResponse.self
      ).value
      if resp.success == true, let recommended = resp.data?.name, !recommended.isEmpty {
        newName = recommended
        statusIsError = false
        statusMessage = t("已填充智能识别命名。")
      } else {
        statusIsError = true
        statusMessage = resp.message?.isEmpty == false ? resp.message! : t("未识别到可用推荐名称。")
      }
    } catch {
      statusIsError = true
      statusMessage = t("智能识别失败：%@", error.localizedDescription)
    }
  }

  /// 依据文件类型提交普通重命名或目录内媒体批量重命名。
  private func submitRename() async {
    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    isSubmitting = true
    statusMessage = nil
    renameProgress = nil
    renameProgressText = nil
    var progressTask: Task<Void, Never>?
    if item.isDirectory && recursive {
      renameProgress = 0
      renameProgressText = t("正在准备批量重命名…")
      if let endpoint = try? APIEndpoint(
        path: ["system", "progress", "batchrename"],
        responseContract: .eventStream,
        timeout: 120),
        let stream = try? session.streamEvents(endpoint)
      {
        progressTask = Task {
          do {
            for try await event in stream {
              if Task.isCancelled { break }
              guard let data = event.data.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
              else { continue }
              if let value = object["value"] as? Double {
                renameProgress = value
              } else if let value = object["value"] as? Int {
                renameProgress = Double(value)
              }
              if let text = object["text"] as? String, !text.isEmpty, text != "null" {
                renameProgressText = text
              }
            }
          } catch {
            // 进度流异常不阻断重命名请求本身
          }
        }
      }
    }
    defer {
      progressTask?.cancel()
      isSubmitting = false
      renameProgress = nil
      renameProgressText = nil
    }
    do {
      let body = try JSONEncoder().encode(item)
      var query = [URLQueryItem(name: "new_name", value: trimmed)]
      if item.isDirectory && recursive {
        query.append(URLQueryItem(name: "recursive", value: "true"))
      }
      let endpoint = try APIEndpoint(
        path: ["storage", "rename"],
        method: .post,
        query: query,
        body: body,
        responseContract: .payload,
        timeout: recursive ? 120 : 30)
      let resp = try await session.request(
        endpoint, as: NativeManualTransferEnvelope<JSONValue>.self
      ).value
      if resp.success == false {
        statusIsError = true
        statusMessage = resp.message?.isEmpty == false ? resp.message! : t("重命名失败。")
        return
      }
      onRenamed(t("已重命名为「%@」。", trimmed))
      dismiss()
    } catch {
      statusIsError = true
      statusMessage = t("重命名失败：%@", error.localizedDescription)
    }
  }
}

/// 多选批量智能重命名：逐项识别，成功显示绿色实心勾、失败显示红色叉；
/// 「重新智能识别」只重试失败项，已成功项不重复识别、不改名。
@MainActor
private struct NativeFileBatchRenameSheet: View {
  private enum RowState: Equatable {
    case idle, recognizing, success, failure
  }

  private struct Row: Identifiable {
    let id = UUID()
    let file: NativeFileItem
    let originalName: String
    var newName: String
    var state: RowState
  }

  let session: NativeSession
  let targets: [NativeFileItem]
  let t: NativeFileStrings
  let onCompleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var rows: [Row]
  @State private var isBusy = false
  @State private var errorMessage: String?
  @State private var statusMessage: String?

  /// 每个选中文件各有独立草稿，提示沿用文件管理页的实例语言。
  init(
    session: NativeSession, targets: [NativeFileItem], t: NativeFileStrings,
    onCompleted: @escaping (String) -> Void
  ) {
    self.session = session
    self.targets = targets
    self.t = t
    self.onCompleted = onCompleted
    _rows = State(
      initialValue: targets.map { item in
        Row(
          file: item, originalName: item.displayName, newName: item.displayName, state: .idle)
      })
  }

  /// 显示逐项识别状态、文件名草稿和提交操作。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            Text(t("已选 %d 个文件", targets.count))
              .font(.caption)
              .foregroundStyle(.secondary)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
              batchRenameRow(index: index, row: row)
            }
            Button {
              Task { await recognizeRows(indices: recommendationIndices) }
            } label: {
              HStack(spacing: 8) {
                if isBusy {
                  ProgressView().controlSize(.small).tint(NativeTheme.brand)
                } else {
                  Image(systemName: "text.viewfinder")
                    .foregroundStyle(NativeTheme.brand)
                }
                Text(recommendationButtonTitle)
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(NativeTheme.brand)
                Spacer(minLength: 0)
              }
              .padding(.horizontal, 14)
              .padding(.vertical, 12)
              .frame(maxWidth: .infinity, minHeight: 48)
              .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .fill(NativeTheme.chipFill)
                  .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                      .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.7)
                  }
              }
            }
            .buttonStyle(.plain)
            .disabled(isBusy || rows.isEmpty)
            Text(t("点击失败项左侧的叉号可单独重试。"))
              .font(.caption2)
              .foregroundStyle(.secondary)
            if let statusMessage {
              Text(statusMessage)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
            if let errorMessage {
              Text(errorMessage)
                .font(.caption)
                .foregroundStyle(NativeTheme.danger)
            }
            HStack(spacing: 12) {
              Button {
                dismiss()
              } label: {
                Text(t("取消"))
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(Color.primary.opacity(0.94))
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 13)
                  .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                      .fill(NativeTheme.chipFill)
                      .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                          .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.85)
                      }
                  }
              }
              .buttonStyle(.plain)
              .disabled(isBusy)
              Button {
                Task { await submitRename() }
              } label: {
                HStack(spacing: 6) {
                  if isBusy {
                    ProgressView().controlSize(.small).tint(NativeTheme.primaryButtonForeground)
                  }
                  Text(isBusy ? t("提交中…") : t("确认重命名 (%d)", submittableIndices.count))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(NativeTheme.primaryButtonForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background {
                  RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(NativeTheme.primaryButtonBackground)
                }
              }
              .buttonStyle(.plain)
              .disabled(isBusy || submittableIndices.isEmpty)
            }
            .padding(.top, 4)
          }
          .frame(maxWidth: 760)
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
          .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
      }
      .navigationTitle(t("批量智能重命名"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(t("关闭")) { dismiss() }
            .tint(.primary)
            .disabled(isBusy)
        }
      }
    }
    .nativeGlassSheet()
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
    .interactiveDismissDisabled(isBusy)
  }

  private var failedIndices: [Int] {
    rows.indices.filter { rows[$0].state == .failure }
  }

  private var recommendationIndices: [Int] {
    if !failedIndices.isEmpty { return failedIndices }
    return rows.indices.filter { rows[$0].state == .idle }
  }

  private var submittableIndices: [Int] {
    rows.indices.filter { index in
      let row = rows[index]
      guard row.state != .recognizing, row.state != .failure else { return false }
      return !row.newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  private var recommendationButtonTitle: String {
    if isBusy { return t("正在智能识别…") }
    if !failedIndices.isEmpty {
      return t("重新智能识别（仅失败 %d 项）", failedIndices.count)
    }
    return t("智能识别推荐命名")
  }

  /// 展示单项识别和重试状态，并绑定该文件的名称草稿。
  @ViewBuilder
  private func batchRenameRow(index: Int, row: Row) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Group {
        switch row.state {
        case .recognizing:
          ProgressView().controlSize(.small).tint(NativeTheme.brand)
        case .success:
          Image(systemName: "checkmark.circle.fill")
            .font(.title3)
            .foregroundStyle(NativeTheme.success)
        case .failure:
          Button {
            Task { await recognizeRows(indices: [index]) }
          } label: {
            Image(systemName: "xmark.circle")
              .font(.title3)
              .foregroundStyle(NativeTheme.danger)
          }
          .buttonStyle(.plain)
          .disabled(isBusy)
          .accessibilityLabel(t("重新识别"))
        case .idle:
          Image(systemName: "circle")
            .font(.title3)
            .foregroundStyle(.secondary)
        }
      }
      .frame(width: 30, height: 30)

      VStack(alignment: .leading, spacing: 4) {
        Text(row.originalName)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        TextField(
          t("新文件名"),
          text: Binding(
            get: { rows[index].newName },
            set: {
              rows[index].newName = $0
              errorMessage = nil
            }
          )
        )
        .textFieldStyle(.plain)
        .font(.subheadline)
        .foregroundStyle(.primary)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(NativeTheme.chipFill)
            .overlay {
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.6)
            }
        }
        .disabled(isBusy || row.state == .recognizing)
        if row.state == .failure {
          Text(t("未识别到媒体信息 · 点击左侧叉重新识别"))
            .font(.caption2)
            .foregroundStyle(NativeTheme.danger)
        }
      }
    }
  }

  /// 逐项识别指定文件，更新对应行的名称及可重试状态。
  private func recognizeRows(indices: [Int]) async {
    guard !isBusy, !indices.isEmpty else { return }
    isBusy = true
    errorMessage = nil
    statusMessage = nil
    defer { isBusy = false }
    for index in indices {
      guard rows.indices.contains(index) else { continue }
      rows[index].state = .recognizing
      let path = rows[index].file.path
      do {
        let endpoint = try APIEndpoint(
          path: ["transfer", "name"],
          query: [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "filetype", value: "file"),
          ],
          responseContract: .payload,
          timeout: 30)
        let resp = try await session.request(
          endpoint, as: NativeRecommendNameResponse.self
        ).value
        let recommended = resp.data?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if resp.success == true, !recommended.isEmpty {
          rows[index].newName = recommended
          rows[index].state = .success
        } else {
          rows[index].state = .failure
          if statusMessage == nil {
            statusMessage =
              resp.message?.isEmpty == false ? resp.message! : t("未识别到可用推荐名称。")
          }
        }
      } catch {
        rows[index].state = .failure
        if statusMessage == nil {
          statusMessage = t("智能识别失败：%@", error.localizedDescription)
        }
      }
    }
  }

  /// 提交有改动的名称并反馈成功和失败的数量。
  private func submitRename() async {
    let pending = submittableIndices.map { index in
      (
        file: rows[index].file,
        newName: rows[index].newName.trimmingCharacters(in: .whitespacesAndNewlines)
      )
    }
    guard !pending.isEmpty else { return }
    isBusy = true
    errorMessage = nil
    statusMessage = nil
    defer { isBusy = false }
    var failed = 0
    var firstError: String?
    for entry in pending {
      do {
        let body = try JSONEncoder().encode(entry.file)
        let endpoint = try APIEndpoint(
          path: ["storage", "rename"],
          method: .post,
          query: [URLQueryItem(name: "new_name", value: entry.newName)],
          body: body,
          responseContract: .payload,
          timeout: 30)
        let resp = try await session.request(
          endpoint, as: NativeManualTransferEnvelope<JSONValue>.self
        ).value
        if resp.success == false {
          failed += 1
          if firstError == nil {
            firstError = resp.message?.isEmpty == false ? resp.message! : t("重命名失败。")
          }
        }
      } catch {
        failed += 1
        if firstError == nil { firstError = error.localizedDescription }
      }
    }
    let success = pending.count - failed
    if success > 0 {
      let summary =
        failed == 0
        ? t("已重命名 %d 项。", success)
        : t.withDetail(t("已重命名 %d 项，失败 %d 项", success, failed), firstError)
      onCompleted(summary)
      dismiss()
    } else {
      errorMessage = firstError ?? t("重命名失败。")
    }
  }
}

/// 跨页面共用的手动整理弹窗（对标 Web `ReorganizeDialog.vue`）：
/// 支持从文件管理（`fileItem`）或整理历史（`historyLogID`）拉起，自动匹配目标目录、检测历史记录、预览结果与提交整理。
@MainActor
struct NativeManualTransferSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  /// 继承目录配置、强制开启与强制关闭的三态选项。
  private enum TriStateChoice: String, CaseIterable, Identifiable {
    case auto = "跟随目录设置"
    case enabled = "开启"
    case disabled = "关闭"
    var id: String { rawValue }
    /// 继承目录设置时省略对应请求值。
    var boolValue: Bool? {
      switch self {
      case .auto: nil
      case .enabled: true
      case .disabled: false
      }
    }
  }

  let session: NativeSession
  private let t: NativeFileStrings
  let fileItem: NativeFileItem?
  let fileItems: [NativeFileItem]
  let historyLogID: Int?
  let sourceTitleHint: String
  let sourcePathHint: String
  let sourceStorageHint: String
  /// 提交结果文案与是否走后台队列（后台由服务端执行，需要等待完成通知）。
  let onCompleted: (String, Bool) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var storages: [NativeStorageOption]
  @State private var libraryDirectories: [NativeTransferDirectoryOption] = []
  @State private var targetStorage: String
  @State private var targetPath: String = ""
  @State private var matchedTargetHint: String?
  @State private var matchedHistoryCount = 0
  @State private var skipSuccess = false
  @State private var reorganize = false

  @State private var transferType: String = ""
  @State private var mediaType: String = ""
  @State private var mediaSource: String = ""
  @State private var mediaID: String = ""
  @State private var selectedMediaTitle: String?
  @State private var seasonText: String = ""
  @State private var episodeDetail: String = ""
  @State private var episodeOffset: String = ""
  @State private var episodePart: String = ""
  @State private var episodeFormat: String = ""
  @State private var episodeGroup: String = ""
  @State private var musicType: String = ""
  @State private var musicTrackMatch: String = "strict"
  @State private var minFilesizeText: String = "0"

  @State private var scrapeChoice: TriStateChoice = .auto
  @State private var typeFolderChoice: TriStateChoice = .auto
  @State private var categoryFolderChoice: TriStateChoice = .auto
  @State private var fromHistory: Bool
  @State private var runInBackground = true

  @State private var showingMediaPicker = false
  @State private var showingAdvancedOptions = false
  @State private var showingCustomPathAlert = false
  @State private var customPathDraft = ""
  @State private var showingManualMediaIDAlert = false
  @State private var manualMediaIDDraft = ""
  @State private var isLoadingMetadata = false
  @State private var storageOptionsReady = false
  @State private var isPreviewing = false
  @State private var isSubmitting = false
  @State private var previewItems: [NativeManualTransferPreviewItem] = []
  @State private var previewError: String?
  @State private var submitFeedback: String?
  @State private var submitIsError = false

  private let transferTypes: [(label: String, value: String)] = [
    ("自动（跟随目录配置）", ""),
    ("硬链接", "link"),
    ("软链接", "softlink"),
    ("复制", "copy"),
    ("移动", "move"),
    ("Rclone 复制", "rclone_copy"),
    ("Rclone 移动", "rclone_move"),
  ]

  private let mediaTypes: [(label: String, value: String)] = [
    ("自动识别", ""),
    ("电影", "电影"),
    ("电视剧", "电视剧"),
    ("音乐", "音乐"),
  ]

  private let mediaSources: [(label: String, value: String)] = [
    ("自动", ""),
    ("TheMovieDB", "themoviedb"),
    ("豆瓣", "douban"),
    ("Bangumi", "bangumi"),
    ("MusicBrainz", "musicbrainz"),
  ]

  /// 从文件管理页拉起手动整理。
  init(
    session: NativeSession,
    language: AppLanguage,
    fileItem: NativeFileItem,
    initialStorages: [NativeStorageOption] = [],
    onCompleted: @escaping (String, Bool) -> Void
  ) {
    let strings = NativeFileStrings(language: language)
    self.session = session
    self.t = strings
    self.fileItem = fileItem
    self.fileItems = []
    self.historyLogID = nil
    self.sourceTitleHint = fileItem.displayName
    self.sourcePathHint = fileItem.path
    self.sourceStorageHint = fileItem.storage
    self.onCompleted = onCompleted
    _storages = State(
      initialValue: initialStorages.isEmpty
        ? [NativeStorageOption(value: "local", title: strings("本地"))] : initialStorages)
    _targetStorage = State(initialValue: fileItem.storage)
    _fromHistory = State(initialValue: false)
  }

  /// 从文件管理多选批量整理。
  init(
    session: NativeSession,
    language: AppLanguage,
    fileItems: [NativeFileItem],
    initialStorages: [NativeStorageOption] = [],
    onCompleted: @escaping (String, Bool) -> Void
  ) {
    let strings = NativeFileStrings(language: language)
    self.session = session
    self.t = strings
    self.fileItem = fileItems.count == 1 ? fileItems.first : nil
    self.fileItems = fileItems
    self.historyLogID = nil
    self.sourceTitleHint =
      fileItems.count == 1
      ? (fileItems.first?.displayName ?? "") : strings("已选 %d 项", fileItems.count)
    self.sourcePathHint =
      fileItems.count == 1
      ? (fileItems.first?.path ?? "") : strings("批量手动整理（%d 项）", fileItems.count)
    self.sourceStorageHint = fileItems.first?.storage ?? "local"
    self.onCompleted = onCompleted
    _storages = State(
      initialValue: initialStorages.isEmpty
        ? [NativeStorageOption(value: "local", title: strings("本地"))] : initialStorages)
    _targetStorage = State(initialValue: fileItems.first?.storage ?? "local")
    _fromHistory = State(initialValue: false)
  }

  /// 从整理历史页拉起重新整理。
  init(
    session: NativeSession,
    language: AppLanguage,
    historyLogID: Int,
    sourceHint: String?,
    titleHint: String,
    defaultTargetStorage: String?,
    defaultMediaType: String?,
    defaultMediaSource: String?,
    defaultMediaID: String?,
    onCompleted: @escaping (String, Bool) -> Void
  ) {
    let strings = NativeFileStrings(language: language)
    self.session = session
    self.t = strings
    self.fileItem = nil
    self.fileItems = []
    self.historyLogID = historyLogID
    self.sourceTitleHint = titleHint
    self.sourcePathHint = sourceHint ?? strings("历史记录 #%d", historyLogID)
    self.sourceStorageHint = defaultTargetStorage ?? "local"
    self.onCompleted = onCompleted
    _storages = State(initialValue: [NativeStorageOption(value: "local", title: strings("本地"))])
    _targetStorage = State(initialValue: defaultTargetStorage ?? "local")
    _mediaType = State(initialValue: defaultMediaType ?? "")
    _mediaSource = State(initialValue: defaultMediaSource ?? "")
    _mediaID = State(initialValue: defaultMediaID ?? "")
    if let defaultMediaID, !defaultMediaID.isEmpty, !titleHint.isEmpty {
      _selectedMediaTitle = State(initialValue: titleHint)
    }
    _fromHistory = State(initialValue: true)
    _reorganize = State(initialValue: true)
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            sourceSummaryCard
            if matchedHistoryCount > 0 {
              historyMatchBanner
            }
            targetSection
            mediaOverrideSection
            behaviorSection
            if !previewItems.isEmpty || previewError != nil {
              previewSection
            }
            if let submitFeedback {
              CinematicPanel(padding: 12) {
                HStack(spacing: 8) {
                  Image(
                    systemName: submitIsError
                      ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                  )
                  .foregroundStyle(submitIsError ? NativeTheme.warning : NativeTheme.success)
                  Text(submitFeedback)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            actionFooter
          }
          .frame(maxWidth: 760)
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle(t(historyLogID != nil ? "重新整理" : "手动整理"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button(t("关闭")) {
            dismiss()
          }
          .tint(.primary)
        }
      }
      .task {
        await bootstrap()
        reconcileMusicPolicy()
      }
      .onChange(of: policyStore.isMusicEnabled) { _ in reconcileMusicPolicy() }
      .onChange(of: targetStorage) { _ in
        if !availableTransferTypes.contains(where: { $0.value == transferType }) {
          transferType = ""
        }
      }
      .alert(t("手动输入目标目录"), isPresented: $showingCustomPathAlert) {
        TextField(t("留空自动按目录规则匹配"), text: $customPathDraft)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button(t("确定")) {
          targetPath = customPathDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        Button(t("取消"), role: .cancel) {}
      }
      .alert(t("手动输入媒体 ID"), isPresented: $showingManualMediaIDAlert) {
        TextField(t("TMDB / 豆瓣 / Bangumi / MusicBrainz ID"), text: $manualMediaIDDraft)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button(t("确定")) {
          let cleaned = manualMediaIDDraft.trimmingCharacters(in: .whitespacesAndNewlines)
          if cleaned != mediaID {
            selectedMediaTitle = nil
          }
          mediaID = cleaned
        }
        Button(t("取消"), role: .cancel) {}
      }
      .sheet(isPresented: $showingMediaPicker) {
        NativeManualTransferMediaPickerSheet(
          session: session,
          t: t,
          initialKeyword: sourceTitleHint,
          preferMusic: mediaType == "音乐",
          onEnterManualID: { enteredID in
            if enteredID != mediaID {
              selectedMediaTitle = nil
            }
            mediaID = enteredID
          }
        ) { picked in
          mediaSource = picked.source
          mediaID = picked.mediaID
          selectedMediaTitle = picked.displayTitle
          if let pickedType = picked.mediaType, !pickedType.isEmpty {
            mediaType = pickedType
          }
          if let pickedMusicType = picked.musicType, !pickedMusicType.isEmpty {
            musicType = pickedMusicType
          }
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 源文件摘要卡片。
  private var sourceSummaryCard: some View {
    CinematicPanel(padding: 13) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          Image(
            systemName: historyLogID != nil
              ? "arrow.clockwise.circle.fill"
              : (fileItems.count > 1
                ? "square.stack.3d.up.fill" : (fileItem?.symbolName ?? "doc.fill"))
          )
          .font(.title3)
          .foregroundStyle(appearance.accentColor)
          VStack(alignment: .leading, spacing: 2) {
            Text(sourceTitleHint)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(2)
            Text(sourcePathHint)
              .font(.caption2.monospaced())
              .foregroundStyle(.secondary)
              .lineLimit(2)
              .truncationMode(.head)
          }
          Spacer(minLength: 0)
        }
        if let matchedTargetHint, !matchedTargetHint.isEmpty {
          HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
              .font(.caption2)
              .foregroundStyle(NativeTheme.success)
            Text(t("已自动匹配目录：%@", matchedTargetHint))
              .font(.caption2.weight(.medium))
              .foregroundStyle(NativeTheme.success)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        } else if isLoadingMetadata {
          HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(t("正在匹配目标目录配置…"))
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        }
      }
    }
  }

  /// 已存在成功历史提示条。
  private var historyMatchBanner: some View {
    CinematicPanel(padding: 0) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Image(systemName: "clock.badge.checkmark")
            .foregroundStyle(NativeTheme.warning)
          Text(t("检测到 %d 条已成功的整理历史", matchedHistoryCount))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
          Spacer()
        }
        .padding(.horizontal, 15).padding(.vertical, 10)
        CinematicFormDivider()
        Toggle(t("跳过已成功记录"), isOn: $skipSuccess)
          .font(.subheadline)
          .foregroundStyle(.primary)
          .tint(appearance.accentColor)
          .padding(.horizontal, 15).padding(.vertical, 10)
        if !skipSuccess {
          CinematicFormDivider()
          Toggle(t("清理旧目标并重新整理"), isOn: $reorganize)
            .font(.subheadline)
            .foregroundStyle(.primary)
            .tint(appearance.accentColor)
            .padding(.horizontal, 15).padding(.vertical, 10)
        }
      }
    }
  }

  /// 使用原生设置行选择目标存储、目录及整理方式。
  private var targetSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionHeader(t("目标存储与方式"))
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          Menu {
            ForEach(storages) { storage in
              Button {
                targetStorage = storage.value
                Task { await matchTargetPath() }
              } label: {
                if storage.value == targetStorage {
                  Label(storage.title, systemImage: "checkmark")
                } else {
                  Text(storage.title)
                }
              }
            }
          } label: {
            settingsMenuRowContent(
              title: t("目标存储"),
              value: storages.first(where: { $0.value == targetStorage })?.title ?? targetStorage
            )
          }
          .buttonStyle(.plain)

          CinematicFormDivider()

          HStack(spacing: 8) {
            Menu {
              Button {
                targetPath = ""
              } label: {
                if targetPath.isEmpty {
                  Label(t("自动按目录规则匹配"), systemImage: "checkmark")
                } else {
                  Text(t("自动按目录规则匹配"))
                }
              }
              if !filteredLibraryDirectories.isEmpty {
                Divider()
                ForEach(filteredLibraryDirectories) { dir in
                  Button {
                    targetPath = dir.libraryPath
                    if let mode = dir.transferType, !mode.isEmpty,
                      availableTransferTypes.contains(where: { $0.value == mode })
                    {
                      transferType = mode
                    }
                  } label: {
                    if targetPath == dir.libraryPath {
                      Label(dir.displayLabel, systemImage: "checkmark")
                    } else {
                      Text(dir.displayLabel)
                    }
                  }
                }
              }
              Divider()
              Button {
                customPathDraft = targetPath
                showingCustomPathAlert = true
              } label: {
                Label(t("手动输入目录路径…"), systemImage: "pencil")
              }
            } label: {
              let displayValue: String = {
                let trimmed = targetPath.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
                if let hint = matchedTargetHint, !hint.isEmpty { return t("自动 · %@", hint) }
                return t("自动匹配")
              }()
              HStack(spacing: 10) {
                Text(t("目标目录"))
                  .font(.body)
                  .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(displayValue)
                  .font(!targetPath.isEmpty ? .caption.monospaced() : .subheadline)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                  .font(.caption.weight(.medium))
                  .foregroundStyle(.secondary.opacity(0.65))
              }
              .padding(.vertical, 13)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !targetPath.isEmpty {
              inlineClearButton {
                targetPath = ""
              }
            }
          }
          .padding(.horizontal, 16)
          .frame(minHeight: 52)

          CinematicFormDivider()

          Menu {
            ForEach(availableTransferTypes, id: \.value) { option in
              Button {
                transferType = option.value
              } label: {
                if transferType == option.value {
                  Label(t(option.label), systemImage: "checkmark")
                } else {
                  Text(t(option.label))
                }
              }
            }
          } label: {
            settingsMenuRowContent(
              title: t("整理方式"),
              value: t(transferTypes.first(where: { $0.value == transferType })?.label ?? "自动")
            )
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  /// 分组 2：媒体识别覆写（类型、数据源、无边框单行媒体搜索与回显、季集/音乐参数）。
  private var mediaOverrideSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionHeader(t("媒体识别与定位（可选）"))
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          Menu {
            ForEach(mediaTypes.filter { policyStore.policy.allowsMediaType($0.value) }, id: \.value)
            { option in
              Button {
                mediaType = option.value
              } label: {
                if mediaType == option.value {
                  Label(t(option.label), systemImage: "checkmark")
                } else {
                  Text(t(option.label))
                }
              }
            }
          } label: {
            settingsMenuRowContent(
              title: t("媒体类型"),
              value: t(mediaTypes.first(where: { $0.value == mediaType })?.label ?? "自动识别")
            )
          }
          .buttonStyle(.plain)

          CinematicFormDivider()

          Menu {
            ForEach(
              mediaSources.filter { policyStore.policy.allowsMediaSource($0.value) }, id: \.value
            ) { option in
              Button {
                mediaSource = option.value
              } label: {
                if mediaSource == option.value {
                  Label(t(option.label), systemImage: "checkmark")
                } else {
                  Text(t(option.label))
                }
              }
            }
          } label: {
            settingsMenuRowContent(
              title: t("识别数据源"),
              value: t(mediaSources.first(where: { $0.value == mediaSource })?.label ?? "自动")
            )
          }
          .buttonStyle(.plain)

          CinematicFormDivider()

          HStack(spacing: 8) {
            Button {
              showingMediaPicker = true
            } label: {
              let trimmedID = mediaID.trimmingCharacters(in: .whitespacesAndNewlines)
              let labelText: String = {
                guard !trimmedID.isEmpty else { return t("自动识别") }
                if let selectedMediaTitle, !selectedMediaTitle.isEmpty {
                  return "\(selectedMediaTitle) (\(trimmedID))"
                }
                return "ID · \(trimmedID)"
              }()
              HStack(spacing: 10) {
                Text(t("指定媒体"))
                  .font(.body)
                  .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(labelText)
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                Image(systemName: "chevron.right")
                  .font(.footnote.weight(.semibold))
                  .foregroundStyle(.secondary.opacity(0.55))
              }
              .padding(.vertical, 13)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button {
                showingMediaPicker = true
              } label: {
                Label(t("搜索并选择媒体"), systemImage: "magnifyingglass")
              }
              Button {
                manualMediaIDDraft = mediaID
                showingManualMediaIDAlert = true
              } label: {
                Label(t("手动输入媒体 ID…"), systemImage: "number")
              }
              if !mediaID.isEmpty {
                Button(role: .destructive) {
                  mediaID = ""
                  selectedMediaTitle = nil
                } label: {
                  Label(t("清除指定媒体"), systemImage: "xmark.circle")
                }
              }
            }

            if !mediaID.isEmpty {
              inlineClearButton {
                mediaID = ""
                selectedMediaTitle = nil
              }
            }
          }
          .padding(.horizontal, 16)
          .frame(minHeight: 52)

          if mediaType == "电视剧"
            || !seasonText.isEmpty
            || !episodeDetail.isEmpty
            || !episodeOffset.isEmpty
          {
            CinematicFormDivider()
            compactField(
              title: t("指定季号"), placeholder: t("留空自动，如 1"), text: $seasonText, numeric: true)
            CinematicFormDivider()
            compactField(title: t("指定集数"), placeholder: t("如 1 或 1-12"), text: $episodeDetail)
            CinematicFormDivider()
            compactField(title: t("集数偏移"), placeholder: t("如 EP+12"), text: $episodeOffset)
          }

          if policyStore.isMusicEnabled && mediaType == "音乐" {
            CinematicFormDivider()
            Menu {
              Button {
                musicType = ""
              } label: {
                if musicType.isEmpty {
                  Label(t("自动"), systemImage: "checkmark")
                } else {
                  Text(t("自动"))
                }
              }
              Button {
                musicType = "album"
              } label: {
                if musicType == "album" {
                  Label(t("专辑 (album)"), systemImage: "checkmark")
                } else {
                  Text(t("专辑 (album)"))
                }
              }
              Button {
                musicType = "recording"
              } label: {
                if musicType == "recording" {
                  Label(t("单曲 (recording)"), systemImage: "checkmark")
                } else {
                  Text(t("单曲 (recording)"))
                }
              }
            } label: {
              settingsMenuRowContent(
                title: t("音乐实体类型"),
                value: t(musicType == "album" ? "专辑" : (musicType == "recording" ? "单曲" : "自动"))
              )
            }
            .buttonStyle(.plain)
            if musicType == "album" {
              CinematicFormDivider()
              Menu {
                Button(t("严格校验 (strict)")) { musicTrackMatch = "strict" }
                Button(t("忽略时长 (ignore_duration)")) { musicTrackMatch = "ignore_duration" }
                Button(t("按路径顺序 (sequential)")) { musicTrackMatch = "sequential" }
              } label: {
                settingsMenuRowContent(
                  title: t("曲目对齐方式"),
                  value: t(
                    musicTrackMatch == "ignore_duration"
                      ? "忽略时长"
                      : (musicTrackMatch == "sequential" ? "按路径顺序" : "严格校验"))
                )
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }
  }

  /// 分组 3：整理行为与高级开关。
  private var behaviorSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionHeader(t("执行选项"))
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          Toggle(t("后台异步执行"), isOn: $runInBackground)
            .font(.body)
            .foregroundStyle(.primary)
            .tint(appearance.accentColor)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(minHeight: 52)

          if historyLogID != nil {
            CinematicFormDivider()
            Toggle(t("复用历史识别信息"), isOn: $fromHistory)
              .font(.body)
              .foregroundStyle(.primary)
              .tint(appearance.accentColor)
              .padding(.horizontal, 16).padding(.vertical, 12)
              .frame(minHeight: 52)
          }

          CinematicFormDivider()
          Button {
            withAnimation(.easeInOut(duration: 0.2)) {
              showingAdvancedOptions.toggle()
            }
          } label: {
            HStack {
              Text(t("更多高级参数"))
                .font(.body)
                .foregroundStyle(.primary)
              Spacer()
              Image(systemName: showingAdvancedOptions ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary.opacity(0.65))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          if showingAdvancedOptions {
            CinematicFormDivider()
            triStatePicker(title: t("刮削元数据"), selection: $scrapeChoice)
            CinematicFormDivider()
            triStatePicker(title: t("按类型分类子目录"), selection: $typeFolderChoice)
            CinematicFormDivider()
            triStatePicker(title: t("按二级分类子目录"), selection: $categoryFolderChoice)
            CinematicFormDivider()
            compactField(
              title: t("最低文件大小阈值 (MiB)"), placeholder: t("0 表示不限制"),
              text: $minFilesizeText, numeric: true)
            if mediaType != "音乐" {
              CinematicFormDivider()
              compactField(
                title: t("自定义剧集识别格式"), placeholder: t("留空使用默认"), text: $episodeFormat)
              CinematicFormDivider()
              compactField(title: t("指定 PART"), placeholder: t("如 part1"), text: $episodePart)
              CinematicFormDivider()
              compactField(title: t("剧集组 ID"), placeholder: t("可选"), text: $episodeGroup)
            }
          }
        }
      }
    }
  }

  /// 手动整理预览结果展示区。
  private var previewSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionHeader(t("整理预览（%d 项）", previewItems.count))
      CinematicPanel(padding: 13) {
        VStack(alignment: .leading, spacing: 10) {
          if let previewError {
            HStack(spacing: 6) {
              Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(NativeTheme.warning)
              Text(previewError)
                .font(.caption)
                .foregroundStyle(.primary)
            }
          }
          ForEach(Array(previewItems.enumerated()), id: \.offset) { index, entry in
            if index > 0 { Divider().overlay(NativeTheme.chipBorder) }
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 6) {
                Image(
                  systemName: entry.success == false
                    ? "xmark.circle.fill" : "checkmark.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(
                  entry.success == false ? NativeTheme.danger : NativeTheme.success)
                Text(entry.displayTitle(fallback: t("媒体项")))
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                Spacer(minLength: 4)
                if let type = entry.type, !type.isEmpty {
                  Text(NativeFileManagerPage.mediaTypeKey(type).map { t($0) } ?? type)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
              }
              if let src = entry.source, !src.isEmpty {
                Text(t("源：%@", (src as NSString).lastPathComponent))
                  .font(.caption2.monospaced())
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              if let target = entry.target, !target.isEmpty {
                Text(t("至：%@", target))
                  .font(.caption2.monospaced())
                  .foregroundStyle(NativeTheme.brand)
                  .lineLimit(2)
              }
              if entry.success == false {
                Text(nonEmptyResultMessage(entry.message) ?? t("预览失败"))
                  .font(.caption2)
                  .foregroundStyle(NativeTheme.warning)
              }
            }
          }
        }
      }
    }
  }

  /// 底部双按钮：预览与提交整理（高对比主次动作设计）。
  private var actionFooter: some View {
    HStack(spacing: 12) {
      Button {
        Task { await executeTransfer(preview: true) }
      } label: {
        HStack(spacing: 6) {
          if isPreviewing {
            ProgressView().controlSize(.small).tint(.primary)
          } else {
            Image(systemName: "eye")
          }
          Text(t(isPreviewing ? "预览中…" : "预览整理"))
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.primary.opacity(0.94))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 13)
        .background {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(NativeTheme.chipFill)
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.85)
            }
        }
      }
      .buttonStyle(.plain)
      .disabled(!storageOptionsReady || isLoadingMetadata || isPreviewing || isSubmitting)

      Button {
        Task { await executeTransfer(preview: false) }
      } label: {
        HStack(spacing: 6) {
          if isSubmitting {
            ProgressView().controlSize(.small).tint(NativeTheme.primaryButtonForeground)
          } else {
            Image(systemName: "tray.and.arrow.down")
          }
          let action = runInBackground ? "添加到整理队列" : "开始整理"
          Text(t(isSubmitting ? "正在整理…" : action))
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(NativeTheme.primaryButtonForeground)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 13)
        .background {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(NativeTheme.primaryButtonBackground)
        }
      }
      .buttonStyle(.plain)
      .disabled(!storageOptionsReady || isLoadingMetadata || isPreviewing || isSubmitting)
    }
    .padding(.top, 4)
  }

  /// 按解析后的实例过滤目录，同路径的兄弟账号不会参与选择。
  private var filteredLibraryDirectories: [NativeTransferDirectoryOption] {
    libraryDirectories.filter { dir in
      guard !dir.libraryPath.isEmpty, policyStore.policy.allowsMediaType(dir.mediaType) else {
        return false
      }
      return dir.libraryStorage.isEmpty
        || NativeStorageOption.resolve(dir.libraryStorage, in: storages) == targetStorage
    }
  }

  /// 不同实例之间只允许可跨账号执行的整理方式，链接仍由后端最终校验。
  private var availableTransferTypes: [(label: String, value: String)] {
    let source = NativeStorageOption.resolve(fileItem?.storage ?? sourceStorageHint, in: storages)
    return transferTypes.filter {
      if policyStore.policy.isLite && $0.value.hasPrefix("rclone_") { return false }
      return source == targetStorage || !["link", "softlink", "reflink"].contains($0.value)
    }
  }

  /// 构建同层表单区块标题。
  private func sectionHeader(_ text: String) -> some View {
    Text(text)
      .font(.subheadline.weight(.medium))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 8)
  }

  /// 构建展示文件管理设置名称与当前值的菜单行。
  private func settingsMenuRowContent(title: String, value: String) -> some View {
    HStack(spacing: 10) {
      Text(title)
        .font(.body)
        .foregroundStyle(.primary)
      Spacer(minLength: 8)
      Text(value)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
      Image(systemName: "chevron.up.chevron.down")
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary.opacity(0.65))
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 13)
    .frame(minHeight: 52)
    .contentShape(Rectangle())
  }

  /// 构建用于清空当前输入值的紧凑按钮。
  private func inlineClearButton(action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: "xmark.circle.fill")
        .font(.subheadline)
        .foregroundStyle(Color.secondary.opacity(0.85))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(t("清空"))
  }

  /// 构建支持继承与显式开关的右侧选单。
  private func triStatePicker(title: String, selection: Binding<TriStateChoice>) -> some View {
    Menu {
      ForEach(TriStateChoice.allCases) { option in
        Button {
          selection.wrappedValue = option
        } label: {
          if selection.wrappedValue == option {
            Label(t(option.rawValue), systemImage: "checkmark")
          } else {
            Text(t(option.rawValue))
          }
        }
      }
    } label: {
      settingsMenuRowContent(title: title, value: t(selection.wrappedValue.rawValue))
    }
    .buttonStyle(.plain)
  }

  /// 使用与同组选择行一致的左侧标签和右侧输入。
  private func compactField(
    title: String,
    placeholder: String,
    text: Binding<String>,
    numeric: Bool = false
  ) -> some View {
    HStack(spacing: 8) {
      Text(title)
        .font(.body)
        .foregroundStyle(.primary)
        .layoutPriority(1)
      Spacer(minLength: 8)
      TextField(placeholder, text: text)
        .textFieldStyle(.plain)
        .font(.subheadline)
        .foregroundStyle(.primary)
        .multilineTextAlignment(.trailing)
        .keyboardType(numeric ? .numberPad : .default)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .frame(maxWidth: 200)
      if !text.wrappedValue.isEmpty && !(numeric && text.wrappedValue == "0") {
        inlineClearButton { text.wrappedValue = numeric ? "0" : "" }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(minHeight: 52)
  }

  /// 初始化存储列表、媒体库目录、自动目的路径与已有整理历史检测。
  private func bootstrap() async {
    isLoadingMetadata = true
    defer { isLoadingMetadata = false }
    guard await loadStoragesIfNeeded() else {
      previewError = t("存储选项加载失败，请关闭后重试。")
      return
    }
    guard !Task.isCancelled else { return }
    storageOptionsReady = true
    async let dirsTask: Void = loadLibraryDirectories()
    async let matchTask: Void = matchTargetPath()
    async let historyTask: Void = checkExistingHistory()
    _ = await (dirsTask, matchTask, historyTask)
  }

  /// 先解析旧类型首项，再启动目的路径匹配，未知明确身份保持原样。
  private func loadStoragesIfNeeded() async -> Bool {
    guard let endpoint = try? APIEndpoint(path: ["storage", "options"]),
      let loaded = try? await session.request(endpoint, as: [NativeStorageOption].self).value,
      !loaded.isEmpty
    else { return false }
    guard !Task.isCancelled else { return false }
    storages = loaded
    targetStorage = NativeStorageOption.resolve(targetStorage, in: loaded)
    return true
  }

  /// 加载目录配置但不在读取时迁移其旧存储字段。
  private func loadLibraryDirectories() async {
    guard
      let endpoint = try? APIEndpoint(
        path: ["storage", "directories"],
        query: [URLQueryItem(name: "directory_type", value: "library")]),
      let loaded = try? await session.request(
        endpoint, as: [NativeTransferDirectoryOption].self
      ).value
    else { return }
    guard !Task.isCancelled else { return }
    libraryDirectories = loaded
  }

  /// 匹配默认目的路径，并把返回的旧提供方引用固定为当前选项首项。
  private func matchTargetPath() async {
    let requestedStorage = targetStorage
    let requestedPath = targetPath
    let payload = buildRequestPayload(preview: false, onlyForMatch: true)
    guard let body = try? JSONEncoder().encode(payload),
      let endpoint = try? APIEndpoint(
        path: ["transfer", "manual", "target-path"], method: .post, body: body,
        responseContract: .payload, timeout: 20),
      let resp = try? await session.request(
        endpoint, as: NativeManualTransferEnvelope<NativeManualTargetPathData>.self
      ).value,
      let data = resp.data
    else { return }
    guard !Task.isCancelled else { return }
    guard targetStorage == requestedStorage, targetPath == requestedPath else { return }
    if let matchedStorage = data.targetStorage, !matchedStorage.isEmpty {
      targetStorage = NativeStorageOption.resolve(matchedStorage, in: storages)
    }
    if let matchedPath = data.targetPath, !matchedPath.isEmpty {
      matchedTargetHint = matchedPath
      if targetPath.isEmpty {
        targetPath = matchedPath
      }
    }
    if transferType.isEmpty, let mode = data.transferType, !mode.isEmpty,
      availableTransferTypes.contains(where: { $0.value == mode })
    {
      transferType = mode
    }
  }

  /// 查询本次源文件的已有整理记录。
  private func checkExistingHistory() async {
    guard fileItem != nil else { return }
    let payload = buildRequestPayload(preview: false, onlyForMatch: true)
    guard let body = try? JSONEncoder().encode(payload),
      let endpoint = try? APIEndpoint(
        path: ["transfer", "manual", "history"], method: .post, body: body,
        responseContract: .payload, timeout: 15),
      let resp = try? await session.request(
        endpoint, as: NativeManualTransferEnvelope<NativeManualHistoryInfo>.self
      ).value,
      let data = resp.data
    else { return }
    matchedHistoryCount = data.historyCount ?? 0
    if data.reorganize == true {
      reorganize = true
    }
  }

  /// 撤销关闭前选中的音乐身份，后续自动识别由后端按当前策略处理。
  private func reconcileMusicPolicy() {
    guard
      !policyStore.policy.allowsMediaType(mediaType)
        || !policyStore.policy.allowsMediaSource(mediaSource)
    else { return }
    mediaType = ""
    mediaSource = ""
    mediaID = ""
    selectedMediaTitle = nil
    showingMediaPicker = false
  }

  /// 所有请求均使用本弹窗固定的实例身份，不改写历史或调用方文件项。
  private func buildRequestPayload(preview: Bool, onlyForMatch: Bool = false)
    -> NativeManualTransferPayload
  {
    let trimmedTargetPath = targetPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedMediaID = mediaID.trimmingCharacters(in: .whitespacesAndNewlines)
    let parsedSeason = Int(seasonText.trimmingCharacters(in: .whitespacesAndNewlines))
    let parsedMinSize = Int(minFilesizeText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    let cleanedDetail = episodeDetail.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedOffset = episodeOffset.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedPart = episodePart.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedFormat = episodeFormat.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedGroup = episodeGroup.trimmingCharacters(in: .whitespacesAndNewlines)

    let isBatch = fileItems.count > 1
    return NativeManualTransferPayload(
      fileitem: isBatch
        ? nil
        : (fileItems.first ?? fileItem).map {
          $0.withStorage(NativeStorageOption.resolve($0.storage, in: storages))
        },
      fileitems: isBatch
        ? fileItems.map {
          $0.withStorage(NativeStorageOption.resolve($0.storage, in: storages))
        } : nil,
      logid: historyLogID,
      targetStorage: targetStorage.isEmpty ? nil : targetStorage,
      targetPath: onlyForMatch || trimmedTargetPath.isEmpty ? nil : trimmedTargetPath,
      mediaSource: mediaSource.isEmpty || !policyStore.policy.allowsMediaSource(mediaSource)
        ? nil : mediaSource,
      mediaID: trimmedMediaID.isEmpty || !policyStore.policy.allowsMediaType(mediaType)
        || !policyStore.policy.allowsMediaSource(mediaSource) ? nil : trimmedMediaID,
      musicType: (policyStore.isMusicEnabled && mediaType == "音乐" && !musicType.isEmpty)
        ? musicType : nil,
      musicTrackMatch: (policyStore.isMusicEnabled && mediaType == "音乐" && musicType == "album")
        ? musicTrackMatch : "strict",
      typeName: mediaType.isEmpty || !policyStore.policy.allowsMediaType(mediaType)
        ? nil : mediaType,
      season: parsedSeason,
      transferType: !transferType.isEmpty
        && availableTransferTypes.contains(where: { $0.value == transferType })
        ? transferType : nil,
      episodeFormat: cleanedFormat.isEmpty ? nil : cleanedFormat,
      episodeDetail: cleanedDetail.isEmpty ? nil : cleanedDetail,
      episodePart: cleanedPart.isEmpty ? nil : cleanedPart,
      episodeOffset: cleanedOffset.isEmpty ? nil : cleanedOffset,
      minFilesize: max(0, parsedMinSize),
      scrape: scrapeChoice.boolValue,
      libraryTypeFolder: typeFolderChoice.boolValue,
      libraryCategoryFolder: categoryFolderChoice.boolValue,
      fromHistory: fromHistory,
      episodeGroup: cleanedGroup.isEmpty ? nil : cleanedGroup,
      preview: preview,
      reorganize: skipSuccess ? false : reorganize,
      skipSuccess: skipSuccess)
  }

  /// 过滤空白回执，保留有内容的服务端提示原文。
  private func nonEmptyResultMessage(_ message: String?) -> String? {
    guard let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    return message
  }

  /// 执行整理预览或正式整理提交（`POST /api/v1/transfer/manual?background=...`）。
  private func executeTransfer(preview: Bool) async {
    guard storageOptionsReady, !isLoadingMetadata else { return }
    if preview {
      isPreviewing = true
      previewError = nil
    } else {
      isSubmitting = true
      submitFeedback = nil
    }
    defer {
      if preview { isPreviewing = false } else { isSubmitting = false }
    }
    do {
      let payload = buildRequestPayload(preview: preview)
      let body = try JSONEncoder().encode(payload)
      let endpoint = try APIEndpoint(
        path: ["transfer", "manual"],
        method: .post,
        query: [
          URLQueryItem(
            name: "background", value: preview ? "false" : (runInBackground ? "true" : "false"))
        ],
        body: body,
        responseContract: .payload,
        timeout: preview ? 60 : (runInBackground ? 30 : 120))
      let resp = try await session.request(
        endpoint, as: NativeManualTransferEnvelope<NativeManualTransferResultPayload>.self
      ).value
      let serverMessage =
        nonEmptyResultMessage(resp.message) ?? nonEmptyResultMessage(resp.data?.message)
      if preview {
        previewItems = resp.data?.items ?? []
        if resp.success == false || previewItems.isEmpty {
          previewError = serverMessage ?? t(resp.success == false ? "预览失败" : "未生成可预览的整理项。")
        }
      } else {
        if resp.success == false {
          submitIsError = true
          submitFeedback = serverMessage ?? t("整理提交失败，请检查参数后重试。")
          return
        }
        let message = serverMessage ?? t("已提交服务器")
        if let item = payload.fileitem {
          invalidateNativeFileDirectory(
            storage: item.storage,
            path: URL(fileURLWithPath: item.path).deletingLastPathComponent().path, session: session
          )
        }
        if !targetPath.isEmpty {
          invalidateNativeFileDirectory(storage: targetStorage, path: targetPath, session: session)
        }
        onCompleted(message, runInBackground)
        dismiss()
      }
    } catch {
      if preview {
        previewError = t("预览失败：%@", error.localizedDescription)
      } else {
        submitIsError = true
        submitFeedback = t("整理请求失败：%@", error.localizedDescription)
      }
    }
  }
}

/// 手动整理内的媒体快速搜索选择器（`GET /api/v1/media/search`）。
@MainActor
private struct NativeManualTransferMediaPickerSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  /// 传回已选择的显示标题与服务端媒体身份。
  struct PickedMedia {
    let source: String
    let mediaID: String
    let displayTitle: String
    let mediaType: String?
    let musicType: String?
  }

  let session: NativeSession
  let t: NativeFileStrings
  let preferMusic: Bool
  let onEnterManualID: ((String) -> Void)?
  let onPicked: (PickedMedia) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var keyword: String
  @State private var searchScope: String
  @State private var results: [NativeManualMediaCandidate] = []
  @State private var isSearching = false
  @State private var errorMessage: String?
  @State private var showsDirectIDAlert = false
  @State private var directIDInput = ""

  /// 保留入口的实例语言及初始搜索范围。
  init(
    session: NativeSession,
    t: NativeFileStrings,
    initialKeyword: String,
    preferMusic: Bool,
    onEnterManualID: ((String) -> Void)? = nil,
    onPicked: @escaping (PickedMedia) -> Void
  ) {
    self.session = session
    self.t = t
    self.preferMusic = preferMusic
    self.onEnterManualID = onEnterManualID
    self.onPicked = onPicked
    _keyword = State(initialValue: initialKeyword)
    _searchScope = State(initialValue: preferMusic ? "music" : "media")
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        VStack(spacing: 10) {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
              .font(.subheadline)
              .foregroundStyle(.secondary)
            TextField(t("输入片名、剧名或专辑名搜索"), text: $keyword)
              .textFieldStyle(.plain)
              .font(.subheadline)
              .foregroundStyle(.primary)
              .submitLabel(.search)
              .onSubmit { Task { await runSearch() } }
            if !keyword.isEmpty {
              Button {
                keyword = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
                  .foregroundStyle(.secondary)
              }
              .buttonStyle(.plain)
            }
            Button {
              Task { await runSearch() }
            } label: {
              Text(t("搜索"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativeTheme.primaryButtonForeground)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(NativeTheme.primaryButtonBackground, in: Capsule())
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 13)
          .padding(.vertical, 8)
          .background {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
              .fill(NativeTheme.chipFill)
              .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                  .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.6)
              }
          }
          .padding(.horizontal, CinematicStyle.margin)

          Picker(t("范围"), selection: $searchScope) {
            Text(t("影视")).tag("media")
            if policyStore.isMusicEnabled { Text(t("音乐")).tag("music") }
          }
          .pickerStyle(.segmented)
          .padding(.horizontal, CinematicStyle.margin)
          .onChange(of: searchScope) { _ in
            if !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              Task { await runSearch() }
            }
          }

          if isSearching {
            ScrollView {
              VStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { _ in
                  CinematicPanel(padding: 10) {
                    HStack(spacing: 11) {
                      NativeSkeletonBlock(width: 44, height: 64, cornerRadius: 8)
                      VStack(alignment: .leading, spacing: 5) {
                        NativeSkeletonBlock(height: 15, cornerRadius: 5)
                        HStack(spacing: 6) {
                          NativeSkeletonBlock(width: 34, height: 12, cornerRadius: 4)
                          NativeSkeletonBlock(width: 112, height: 11, cornerRadius: 4)
                        }
                      }
                      Spacer(minLength: 0)
                    }
                  }
                }
              }
              .nativeSkeletonShimmer()
              .padding(.horizontal, CinematicStyle.margin)
              .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .transition(.opacity)
          } else if let errorMessage {
            Text(errorMessage)
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .padding()
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else if results.isEmpty {
            Text(t("输入关键词搜索并点选目标媒体以自动填入 ID"))
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .padding()
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            ScrollView {
              LazyVStack(spacing: 10) {
                ForEach(results) { item in
                  Button {
                    onPicked(
                      PickedMedia(
                        source: item.resolvedSource,
                        mediaID: item.resolvedMediaID,
                        displayTitle: item.displayTitle(fallback: t("未知媒体")),
                        mediaType: item.type,
                        musicType: item.musicType))
                    dismiss()
                  } label: {
                    CinematicPanel(padding: 10) {
                      HStack(spacing: 11) {
                        NativeMediaArtwork(
                          session: session,
                          reference: NativeMediaDetailPage.resolveArtwork(
                            item.posterPath, source: item.resolvedSource),
                          role: .poster,
                          maximumWidth: 240
                        )
                        .frame(width: 44, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                          Text(item.displayTitle(fallback: t("未知媒体")))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                          HStack(spacing: 6) {
                            if let type = item.type, !type.isEmpty {
                              Text(NativeFileManagerPage.mediaTypeKey(type).map { t($0) } ?? type)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(NativeTheme.brand)
                            }
                            Text("\(item.resolvedSource) · \(item.resolvedMediaID)")
                              .font(.caption2.monospaced())
                              .foregroundStyle(.secondary)
                              .lineLimit(1)
                          }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                          .font(.caption2)
                          .foregroundStyle(.tertiary)
                      }
                    }
                  }
                  .buttonStyle(.plain)
                }
              }
              .padding(.horizontal, CinematicStyle.margin)
              .padding(.bottom, 16)
            }
          }
        }
        .padding(.top, 10)
      }
      .navigationTitle(t("选择识别媒体"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button(t("取消")) {
            dismiss()
          }
          .tint(.primary)
        }
        if let onEnterManualID {
          ToolbarItem(placement: .topBarTrailing) {
            Button(t("填 ID")) {
              showsDirectIDAlert = true
            }
            .tint(.primary)
          }
        }
      }
      .onChange(of: policyStore.isMusicEnabled) { enabled in
        if !enabled {
          searchScope = "media"
          results = []
        }
      }
      .alert(t("直接输入媒体 ID"), isPresented: $showsDirectIDAlert) {
        TextField(t("TMDB / 豆瓣 / Bangumi / MusicBrainz ID"), text: $directIDInput)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button(t("确定")) {
          let cleaned = directIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
          if !cleaned.isEmpty {
            onEnterManualID?(cleaned)
            dismiss()
          }
        }
        Button(t("取消"), role: .cancel) {}
      }
      .task {
        if !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          await runSearch()
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 按实时音乐策略搜索，关闭前发起的音乐回执不能重新写回。
  private func runSearch() async {
    await policyStore.ensureLoaded()
    guard policyStore.isMusicEnabled || searchScope != "music" else { return }
    let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    isSearching = true
    errorMessage = nil
    defer { isSearching = false }
    do {
      let endpoint = try APIEndpoint(
        path: ["media", "search"],
        query: [
          URLQueryItem(name: "title", value: trimmed),
          URLQueryItem(name: "type", value: searchScope),
          URLQueryItem(name: "page", value: "1"),
          URLQueryItem(name: "count", value: "20"),
        ],
        timeout: 25)
      let loaded = try await session.request(endpoint, as: [NativeManualMediaCandidate].self).value
      results = loaded.filter {
        !$0.resolvedMediaID.isEmpty && policyStore.policy.allowsMediaType($0.type)
          && policyStore.policy.allowsMediaSource($0.resolvedSource)
      }
      if results.isEmpty {
        errorMessage = t("未找到匹配的媒体结果，请简化关键词重试。")
      }
    } catch {
      errorMessage = t("搜索失败：%@", error.localizedDescription)
    }
  }
}

/// 只失效指定实例的目录缓存，兼容后端保留或省略路径尾斜杠的形式。
@MainActor
private func invalidateNativeFileDirectory(storage: String, path: String, session: NativeSession) {
  var directory = path
  while directory.count > 1 && directory.hasSuffix("/") { directory.removeLast() }
  NativePageDataCache.shared.remove("files|\(storage)|\(directory)", session: session)
  if directory != "/" {
    NativePageDataCache.shared.remove("files|\(storage)|\(directory)/", session: session)
  }
}

/// 文件操作提示载体。
private struct NativeFileFeedback {
  let isError: Bool
  let message: String
}

/// 存储选项优先使用不可变 ID，兼容旧 type/name 与 value/title，品牌类型独立保留。
struct NativeStorageOption: Decodable, Sendable, Identifiable {
  let value: String
  let title: String
  let type: String

  var id: String { value }

  /// 保留旧调用方两个参数的初始化方式，品牌类型与实例身份独立。
  init(value: String, title: String, type: String? = nil) {
    self.value = value
    self.title = title
    self.type = type ?? value
  }

  /// 新响应优先使用 ID，旧响应继续接受 type/name 与 value/title。
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let provider =
      try container.decodeIfPresent(String.self, forKey: .type)
      ?? container.decodeIfPresent(String.self, forKey: .value)
      ?? ""
    let instance = try container.decodeIfPresent(String.self, forKey: .id)
    let resolvedValue = instance?.isEmpty == false ? instance! : provider
    let resolvedTitle =
      try container.decodeIfPresent(String.self, forKey: .name)
      ?? container.decodeIfPresent(String.self, forKey: .title)
      ?? resolvedValue
    guard !resolvedValue.isEmpty else {
      throw DecodingError.dataCorruptedError(
        forKey: .type, in: container, debugDescription: "存储选项缺少有效类型标识")
    }
    value = resolvedValue
    title = resolvedTitle
    type = provider.isEmpty ? resolvedValue : provider
  }

  /// 精确实例优先；旧类型按配置顺序取首项；未知身份禁止回退到另一账号。
  static func resolve(_ reference: String, in options: [NativeStorageOption]) -> String {
    options.first(where: { $0.value == reference })?.value
      ?? options.first(where: { $0.type == reference })?.value
      ?? reference
  }

  /// 兼容的新旧响应字段名。
  private enum CodingKeys: String, CodingKey {
    case id, type, name, value, title
  }
}

/// `POST /api/v1/storage/list`、`/mkdir`、`/rename`、`/delete` 与 `/transfer/manual` 共用的文件项模型。
struct NativeFileItem: Codable, Sendable, Identifiable {
  let storage: String
  let type: String
  let path: String
  let name: String?
  let basename: String?
  let fileExtension: String?
  let size: Int64?
  let modifyTime: Double?
  let fileid: String?
  let parentFileid: String?

  /// 创建不丢失远端文件定位字段的原生文件项。
  init(
    storage: String, type: String, path: String, name: String? = nil, basename: String? = nil,
    fileExtension: String? = nil, size: Int64? = nil, modifyTime: Double? = nil,
    fileid: String? = nil, parentFileid: String? = nil
  ) {
    self.storage = storage
    self.type = type
    self.path = path
    self.name = name
    self.basename = basename
    self.fileExtension = fileExtension
    self.size = size
    self.modifyTime = modifyTime
    self.fileid = fileid
    self.parentFileid = parentFileid
  }

  /// 解码新旧文件响应并保留远端 fileid 与 parent_fileid。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    storage = (try? c.decodeIfPresent(String.self, forKey: .storage)) ?? "local"
    type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "file"
    path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? "/"
    name = try? c.decodeIfPresent(String.self, forKey: .name)
    basename = try? c.decodeIfPresent(String.self, forKey: .basename)
    fileExtension = try? c.decodeIfPresent(String.self, forKey: .fileExtension)
    size = try? c.decodeIfPresent(Int64.self, forKey: .size)
    if let ts = try? c.decodeIfPresent(Double.self, forKey: .modifyTime) {
      modifyTime = ts
    } else if let tsStr = try? c.decodeIfPresent(String.self, forKey: .modifyTime),
      let parsed = Double(tsStr)
    {
      modifyTime = parsed
    } else {
      modifyTime = nil
    }
    fileid = try? c.decodeIfPresent(String.self, forKey: .fileid)
    parentFileid = try? c.decodeIfPresent(String.self, forKey: .parentFileid)
  }

  var id: String { "\(storage)|\(type)|\(fileid ?? path)" }

  /// 固定旧类型引用时只复制存储身份，其余原生文件字段原样保留。
  func withStorage(_ reference: String) -> NativeFileItem {
    NativeFileItem(
      storage: reference, type: type, path: path, name: name, basename: basename,
      fileExtension: fileExtension, size: size, modifyTime: modifyTime,
      fileid: fileid, parentFileid: parentFileid)
  }

  var normalizedExtension: String {
    let raw = fileExtension ?? URL(fileURLWithPath: path).pathExtension
    return raw.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
  }

  var safeIdentifier: String {
    let raw = displayName
    let clean = raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(24)
    return clean.isEmpty ? "item" : String(String.UnicodeScalarView(clean))
  }

  var isDirectory: Bool { type.lowercased() == "dir" }

  var displayName: String {
    if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
      return name
    }
    return URL(fileURLWithPath: path).lastPathComponent
  }

  var symbolName: String {
    if isDirectory { return "folder.fill" }
    let ext = (fileExtension ?? URL(fileURLWithPath: path).pathExtension).lowercased()
    if ["mkv", "mp4", "avi", "mov", "ts", "iso", "strm"].contains(ext) { return "film" }
    if ["flac", "mp3", "m4a", "wav", "aac", "alac", "ape", "dsf"].contains(ext) {
      return "music.note"
    }
    if ["srt", "ass", "ssa", "vtt", "sub"].contains(ext) { return "captions.bubble" }
    if ["jpg", "jpeg", "png", "webp"].contains(ext) { return "photo" }
    return "doc"
  }

  var metadataSummary: String? {
    if isDirectory { return "文件夹" }
    var parts: [String] = []
    if let size, size > 0 { parts.append(Self.formatBytes(Double(size))) }
    let ext = (fileExtension ?? URL(fileURLWithPath: path).pathExtension).uppercased()
    if !ext.isEmpty { parts.append(ext) }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// 将文件大小转换为列表中的简短容量说明。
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

  private enum CodingKeys: String, CodingKey {
    case storage
    case type
    case path
    case name
    case basename
    case fileExtension = "extension"
    case size
    case modifyTime = "modify_time"
    case fileid
    case parentFileid = "parent_fileid"
  }
}

/// 智能推荐命名接口响应载荷。
private struct NativeRecommendNameResponse: Decodable, Sendable {
  struct NamePayload: Decodable, Sendable {
    let name: String?
  }
  let success: Bool?
  let message: String?
  let data: NamePayload?
}

/// 批量整理请求：数组本身不能作为 `sheet(item:)` 的稳定标识。
private struct NativeFileBatchTransferRequest: Identifiable {
  let id = UUID()
  let items: [NativeFileItem]
}

/// 批量智能重命名请求。
private struct NativeFileBatchRenameRequest: Identifiable {
  let id = UUID()
  let items: [NativeFileItem]
}

/// 提交成功后的统一弹窗提示。
private struct NativeFileSubmitNotice: Identifiable {
  let id = UUID()
  let title: String
  let message: String
}

/// 文件路径识别结果弹窗数据。
private struct NativeFileRecognition: Identifiable {
  let id = UUID()
  let fileName: String
  var title: String? = nil
  var originalTitle: String? = nil
  var category: String? = nil
  var year: String? = nil
  var seasonEpisode: String? = nil
  var resolution: String? = nil
  var resourceType: String? = nil
  var resourceTeam: String? = nil
  var videoEncode: String? = nil
  var audioEncode: String? = nil
  var mediaSource: String? = nil
  var webSource: String? = nil
  var overview: String? = nil
  var isMovie: Bool = false
  let error: String?
}

/// 识别结果半屏弹窗：按信息列表展示名称、原名、类别、季集、编码与来源，简介可展开滚动查看。
private struct NativeFileRecognitionSheet: View {
  let result: NativeFileRecognition
  let t: NativeFileStrings
  @Environment(\.dismiss) private var dismiss
  @State private var overviewExpanded = false

  /// 呈现识别信息或识别失败原因，详细简介可展开。
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text(result.fileName)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(2)
          if let error = result.error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
              .font(.subheadline)
              .foregroundStyle(.orange)
          } else {
            infoRow("名称", result.title)
            if let original = result.originalTitle, original != (result.title ?? "") {
              infoRow("原名", original)
            }
            infoRow("类别", result.category)
            infoRow("年份", result.year)
            if !result.isMovie {
              infoRow("当前季集", result.seasonEpisode)
            }
            infoRow("分辨率", result.resolution)
            infoRow("制作组/字幕组", result.resourceTeam)
            infoRow("视频/音频编码", joined([result.videoEncode, result.audioEncode], separator: " / "))
            infoRow("数据源/平台", joined([result.mediaSource, result.webSource], separator: " · "))
            if let overview = result.overview, !overview.isEmpty {
              Divider().overlay(NativeTheme.chipBorder)
              HStack {
                Text(t("简介"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button {
                  withAnimation(.easeInOut(duration: 0.2)) {
                    overviewExpanded.toggle()
                  }
                } label: {
                  Text(t(overviewExpanded ? "收起" : "展开"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(NativeTheme.brand)
                }
                .buttonStyle(.plain)
              }
              if overviewExpanded {
                ScrollView {
                  Text(overview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .frame(height: 160)
                .padding(8)
                .background {
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NativeTheme.chipFill)
                }
              } else {
                Text(overview)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(4)
              }
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
      }
      .navigationTitle(t("识别媒体信息"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button(t("关闭")) { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  /// 仅在有结果时显示一行，固定字段从当前实例语言读取。
  @ViewBuilder
  private func infoRow(_ label: String, _ value: String?) -> some View {
    if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      HStack(alignment: .top, spacing: 10) {
        Text(t(label))
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(width: 92, alignment: .leading)
        Text(value)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.primary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// 拼接服务端的非空编码或来源名。
  private func joined(_ values: [String?], separator: String) -> String? {
    let parts = values.compactMap { value -> String? in
      let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return trimmed.isEmpty ? nil : trimmed
    }
    return parts.isEmpty ? nil : parts.joined(separator: separator)
  }
}

/// 通用 `_SchemaResponse` 信封。
private struct NativeManualTransferEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
  let success: Bool?
  let message: String?
  let data: T?
}

/// `GET /api/v1/storage/directories` 目录选项。
private struct NativeTransferDirectoryOption: Decodable, Sendable, Identifiable {
  let name: String?
  let libraryStorage: String
  let libraryPath: String
  let mediaType: String?
  let transferType: String?

  var id: String { "\(libraryStorage)|\(libraryPath)|\(name ?? "")" }

  var displayLabel: String {
    let prefix = (name?.isEmpty == false) ? "\(name!) · " : ""
    return "\(prefix)\(libraryPath)"
  }

  private enum CodingKeys: String, CodingKey {
    case name
    case libraryStorage = "library_storage"
    case libraryPath = "library_path"
    case mediaType = "media_type"
    case transferType = "transfer_type"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try? c.decodeIfPresent(String.self, forKey: .name)
    libraryStorage = (try? c.decodeIfPresent(String.self, forKey: .libraryStorage)) ?? "local"
    libraryPath = (try? c.decodeIfPresent(String.self, forKey: .libraryPath)) ?? ""
    mediaType = try? c.decodeIfPresent(String.self, forKey: .mediaType)
    transferType = try? c.decodeIfPresent(String.self, forKey: .transferType)
  }
}

/// `POST /api/v1/transfer/manual/target-path` 响应数据。
private struct NativeManualTargetPathData: Decodable, Sendable {
  let targetStorage: String?
  let targetPath: String?
  let transferType: String?
  let scrape: Bool?

  private enum CodingKeys: String, CodingKey {
    case targetStorage = "target_storage"
    case targetPath = "target_path"
    case transferType = "transfer_type"
    case scrape
  }
}

/// `POST /api/v1/transfer/manual/history` 响应数据。
private struct NativeManualHistoryInfo: Decodable, Sendable {
  let reorganize: Bool?
  let historyCount: Int?

  private enum CodingKeys: String, CodingKey {
    case reorganize
    case historyCount = "history_count"
  }
}

/// `POST /api/v1/transfer/manual` 请求体（严格匹配 `ManualTransferItem`）。
private struct NativeManualTransferPayload: Encodable, Sendable {
  let fileitem: NativeFileItem?
  let fileitems: [NativeFileItem]?
  let logid: Int?
  let targetStorage: String?
  let targetPath: String?
  let mediaSource: String?
  let mediaID: String?
  let musicType: String?
  let musicTrackMatch: String
  let typeName: String?
  let season: Int?
  let transferType: String?
  let episodeFormat: String?
  let episodeDetail: String?
  let episodePart: String?
  let episodeOffset: String?
  let minFilesize: Int
  let scrape: Bool?
  let libraryTypeFolder: Bool?
  let libraryCategoryFolder: Bool?
  let fromHistory: Bool
  let episodeGroup: String?
  let preview: Bool
  let reorganize: Bool
  let skipSuccess: Bool

  private enum CodingKeys: String, CodingKey {
    case fileitem
    case fileitems
    case logid
    case targetStorage = "target_storage"
    case targetPath = "target_path"
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case musicType = "music_type"
    case musicTrackMatch = "music_track_match"
    case typeName = "type_name"
    case season
    case transferType = "transfer_type"
    case episodeFormat = "episode_format"
    case episodeDetail = "episode_detail"
    case episodePart = "episode_part"
    case episodeOffset = "episode_offset"
    case minFilesize = "min_filesize"
    case scrape
    case libraryTypeFolder = "library_type_folder"
    case libraryCategoryFolder = "library_category_folder"
    case fromHistory = "from_history"
    case episodeGroup = "episode_group"
    case preview
    case reorganize
    case skipSuccess = "skip_success"
  }
}

/// 手动整理预览/提交结果数据载荷。
private struct NativeManualTransferResultPayload: Decodable, Sendable {
  let items: [NativeManualTransferPreviewItem]?
  let message: String?
}

/// 单项手动整理预览条目。
private struct NativeManualTransferPreviewItem: Decodable, Sendable {
  let source: String?
  let target: String?
  let success: Bool?
  let message: String?
  let type: String?
  let title: String?
  let season: Int?
  let episode: Int?

  /// 预览缺少标题和文件名时使用调用方提供的译文。
  func displayTitle(fallback: String) -> String {
    let base =
      (title?.isEmpty == false) ? title! : ((source as NSString?)?.lastPathComponent ?? fallback)
    if let season, let episode {
      return String(format: "%@ S%02dE%02d", base, season, episode)
    } else if let season {
      return String(format: "%@ S%02d", base, season)
    }
    return base
  }
}

/// 手动整理搜索媒体候选项。
private struct NativeManualMediaCandidate: Decodable, Sendable, Identifiable {
  let title: String?
  let year: String?
  let type: String?
  let mediaSource: String?
  let mediaID: String?
  let musicType: String?
  let posterPath: String?

  var id: String { "\(resolvedSource)|\(resolvedMediaID)|\(title ?? "")" }

  var resolvedSource: String {
    mediaSource?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      ? mediaSource! : "themoviedb"
  }

  var resolvedMediaID: String {
    mediaID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  /// 候选结果保留原始标题和年份，空标题使用调用方译文。
  func displayTitle(fallback: String) -> String {
    let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let base = trimmed.isEmpty ? fallback : trimmed
    if let year, !year.isEmpty { return "\(base) (\(year))" }
    return base
  }

  private enum CodingKeys: String, CodingKey {
    case title, year, type
    case mediaSource = "media_source"
    case mediaID = "media_id"
    case musicType = "music_type"
    case posterPath = "poster_path"
  }
}
