import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI

/// 原生系统专项设置页：覆盖目录存储、下载器与媒体服务器、通知渠道、过滤规则与识别词、刮削策略保存及网络连通性诊断，仅展示脱敏配置。
@MainActor
struct NativeSystemModulesPage: View {
  /// 八类设置对应的原生专项分区。
  enum Domain: String, CaseIterable, Identifiable {
    case siteScope = "站点范围"
    case directories = "目录与存储"
    case services = "下载与媒体服务"
    case notifications = "通知渠道"
    case rules = "规则与识别词"
    case scraping = "刮削策略"
    case nettest = "网络诊断"

    /// 稳定分区标识。
    var id: String { rawValue }

    /// SF Symbol 图标。
    var symbol: String {
      switch self {
      case .siteScope: "checklist"
      case .directories: "folder.badge.gearshape"
      case .services: "server.rack"
      case .notifications: "bell.badge"
      case .rules: "line.3.horizontal.decrease.circle"
      case .scraping: "text.below.photo"
      case .nettest: "network"
      }
    }

    /// 按资源搜索开关返回当前允许展示的系统设置分区列表。
    static func availableDomains(resourceSearchEnabled: Bool) -> [Domain] {
      resourceSearchEnabled ? allCases : allCases.filter { $0 != .siteScope }
    }
  }

  /// 站点范围分开维护，枚举原值直接作为保存配置键。
  private enum SiteScopeKind: String, CaseIterable, Identifiable {
    case search = "IndexerSites"
    case music = "MusicIndexerSites"
    case subscribe = "RssSites"
    case musicSubscribe = "MusicRssSites"
    var usesMusicCatalog: Bool { self == .music || self == .musicSubscribe }
    var id: String { rawValue }
    var title: String {
      switch self {
      case .search: "搜索站点"
      case .music: "音乐搜索站点"
      case .subscribe: "订阅站点"
      case .musicSubscribe: "音乐订阅站点"
      }
    }
  }

  let session: NativeSession
  let initialDomain: Domain

  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @State private var domain: Domain
  @State private var isLoading = true
  @State private var loadFailed = false
  @State private var loadedDomain: Domain?
  @State private var loadGeneration = UUID()
  @State private var reloadToken = 0

  @State private var allSites: [NativeSiteScopeOption] = []
  @State private var siteScopeKind: SiteScopeKind = .search
  @State private var selectedSites: [SiteScopeKind: Set<Int>] = [:]
  @State private var originalSites: [SiteScopeKind: Set<Int>] = [:]
  @State private var musicSiteIDs: Set<Int>?
  @State private var isSavingSiteScope = false
  @State private var directories: [NativeDirectoryConfig] = []
  @State private var directoryRows: [DirectoryRow] = []
  @State private var savingDirectories = false
  @State private var storages: [StorageInstanceRecord] = []
  @State private var storageCatalog: [StorageCatalogItem] = StorageCatalogItem.builtInFallback
  @State private var storageUsages: [String: StorageUsageInfo] = [:]
  @State private var downloaders: [NativeServiceConfig] = []
  @State private var mediaservers: [NativeServiceConfig] = []
  @State private var channelSettings = ChannelSettingsSnapshot()
  @State private var ruleGroups: [NativeFilterRuleGroup] = []
  @State private var customIdentifiers: [String] = []
  @State private var scrapingPolicy: ScrapingPolicy?
  @State private var scrapingDraft: [String: String] = [:]
  @State private var isSavingScraping = false
  @State private var netTargets: [NativeNetTestTarget] = []
  @State private var netResults: [String: NativeNetTestResult] = [:]
  @State private var testingTargetID: String?
  @State private var isTestingAllNet = false
  @State private var feedback: String?
  @State private var feedbackIsError = false
  @State private var editingChannelTarget: ChannelEditorTarget?
  @State private var showsChannelCreate = false
  @State private var showsTemplates = false
  @State private var showsGlobalNotificationSettings = false
  @State private var pendingDeleteChannel: ChannelDeleteTarget?
  @State private var showsStorageCreate = false
  @State private var configuringStorage: StorageInstanceRecord?
  @State private var renamingStorage: StorageInstanceRecord?
  @State private var pendingDeleteStorage: StorageInstanceRecord?
  @State private var pendingResetStorage: StorageInstanceRecord?
  @State private var editingDirectoryIndex: Int?
  @State private var showsDirectoryCreate = false
  @State private var pendingDeleteDirectoryIndex: Int?

  /// 打开统一渠道编辑弹窗的目标连接与初始分段。
  private struct ChannelEditorTarget: Identifiable {
    let connectionID: String
    let tab: NativeChannelEditorTab
    var id: String { "\(connectionID)|\(tab.rawValue)" }
  }

  /// 待确认移除的渠道连接及其引用计数。
  private struct ChannelDeleteTarget: Identifiable {
    let connection: ChannelConnectionInfoRecord
    let notificationRevision: Int?
    let interactionRevision: Int?
    let references: ChannelConnectionReferencesSnapshot?
    var id: String { connection.id }
  }

  /// 指定初始进入的设置分区。
  init(session: NativeSession, initialDomain: Domain = .directories) {
    self.session = session
    self.initialDomain = initialDomain
    _domain = State(initialValue: initialDomain)
  }

  /// 深色紫玫瑰渐变背景与当前专项配置玻璃卡片（由系统设置主菜单直接进入，不再展示横向一级跳转条）。
  var body: some View {
    mainWithModals
  }

  /// 在同一系统设置页承载独立的编辑弹层。
  private var mainWithModals: some View {
    basePage
      .sheet(isPresented: $showsChannelCreate) {
        NativeChannelCreateSheet(
          session: session,
          serverProviders: channelSettings.providers
        ) { created in
          feedbackIsError = false
          feedback = "已创建渠道连接「\(created.name)」。"
          Task { await reloadChannelSettings() }
        }
      }
      .sheet(item: $editingChannelTarget) { target in
        NativeChannelEditorSheet(
          session: session,
          connectionID: target.connectionID,
          initialSnapshot: channelSettings,
          initialTab: target.tab
        ) { message, _ in
          if let message {
            feedbackIsError = false
            feedback = message
          }
          Task { await reloadChannelSettings() }
        }
      }
      .sheet(isPresented: $showsTemplates) {
        NativeNoticeTemplates(session: session)
      }
      .sheet(isPresented: $showsGlobalNotificationSettings) {
        NativeGlobalNotificationSettingsSheet(session: session) { message in
          feedbackIsError = false
          feedback = message
        }
      }
      .sheet(isPresented: $showsStorageCreate) {
        NativeStorageAddSheet(
          catalog: storageCatalog,
          existingStorages: storages
        ) { created, shouldOpenConfig in
          await addStorageInstance(created, openConfigAfterCreate: shouldOpenConfig)
        }
      }
      .sheet(item: $configuringStorage) { storage in
        NativeStorageConfigSheet(
          session: session,
          storage: storage,
          onRename: { newName in
            await renameStorageInstance(storage, to: newName)
          },
          onCompleted: { message in
            feedbackIsError = false
            feedback = message
            Task { await reloadStoragesAndUsages() }
          }
        )
      }
      .sheet(item: $renamingStorage) { storage in
        NativeStorageRenameSheet(storage: storage) { newName in
          await renameStorageInstance(storage, to: newName)
        }
      }
      .sheet(isPresented: $showsDirectoryCreate) {
        NativeDirectoryEditorSheet(session: session, initial: nil, storages: storages) { created in
          await saveDirectory(created, replaceAt: nil)
        }
      }
      .sheet(
        isPresented: Binding(
          get: { editingDirectoryIndex != nil },
          set: { if !$0 { editingDirectoryIndex = nil } })
      ) {
        if let idx = editingDirectoryIndex, directories.indices.contains(idx) {
          NativeDirectoryEditorSheet(
            session: session, initial: directories[idx],
            storages: storages,
            onDelete: {
              editingDirectoryIndex = nil
              pendingDeleteDirectoryIndex = idx
            }
          ) { updated in
            await saveDirectory(updated, replaceAt: idx)
          }
        }
      }
      .alert(
        "移除通知渠道连接",
        isPresented: Binding(
          get: { pendingDeleteChannel != nil },
          set: { if !$0 { pendingDeleteChannel = nil } })
      ) {
        Button("移除", role: .destructive) {
          if let target = pendingDeleteChannel {
            Task { await deleteChannelConnection(target) }
          }
        }
        Button("取消", role: .cancel) {}
      } message: {
        if let target = pendingDeleteChannel {
          if let refs = target.references {
            Text(
              "移除「\(target.connection.name)」会删除连接、通知和交互设置。此连接关联 \(refs.memberCount) 条授权成员记录和 \(refs.taskCount) 个定时任务（历史记录将保留但停止生效）。"
            )
          } else {
            Text("确认移除通知渠道连接「\(target.connection.name)」吗？")
          }
        }
      }
      .alert(
        "删除存储实例",
        isPresented: Binding(
          get: { pendingDeleteStorage != nil },
          set: { if !$0 { pendingDeleteStorage = nil } })
      ) {
        Button("删除", role: .destructive) {
          if let target = pendingDeleteStorage {
            Task { await deleteStorageInstance(target) }
          }
        }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认删除存储「\(pendingDeleteStorage?.name ?? "")」吗？关联该存储的整理目录需重新检查。")
      }
      .alert(
        "重置存储配置",
        isPresented: Binding(
          get: { pendingResetStorage != nil },
          set: { if !$0 { pendingResetStorage = nil } })
      ) {
        Button("重置", role: .destructive) {
          if let target = pendingResetStorage {
            Task { await resetStorageConfig(target) }
          }
        }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认清除存储「\(pendingResetStorage?.name ?? "")」已保存的连接参数或授权信息吗？")
      }
      .alert(
        "删除整理目录",
        isPresented: Binding(
          get: { pendingDeleteDirectoryIndex != nil },
          set: { if !$0 { pendingDeleteDirectoryIndex = nil } })
      ) {
        Button("删除", role: .destructive) {
          if let idx = pendingDeleteDirectoryIndex, directories.indices.contains(idx) {
            Task { await deleteDirectory(at: idx) }
          }
        }
        Button("取消", role: .cancel) {}
      } message: {
        Text("确认删除该整理目录配置吗？")
      }
  }

  /// 当前导航栏显示的分区标题（资源搜索关闭时服务页仅展示媒体服务器）。
  private var displayedNavigationTitle: String {
    if domain == .services && !policyStore.isResourceSearchEnabled {
      return "媒体服务"
    }
    return domain.rawValue
  }

  /// 专项设置的滚动内容、保存入口和加载代次。
  private var basePage: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if let feedback {
            CinematicPanel(padding: 12) {
              HStack(spacing: 8) {
                Image(
                  systemName: feedbackIsError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedbackIsError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback).font(.subheadline).foregroundStyle(.primary.opacity(0.88))
                Spacer(minLength: 0)
              }
            }
            .accessibilityIdentifier("native-sysmod-feedback")
          }
          contentSection
        }
        .frame(maxWidth: 840)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await load() }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-sysmod-scroll")
    }
    .navigationTitle(displayedNavigationTitle)
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Group {
          if domain == .siteScope && policyStore.isResourceSearchEnabled {
            Button {
              Task { await saveSiteScopes() }
            } label: {
              if isSavingSiteScope {
                ProgressView().controlSize(.small).tint(.primary)
              } else {
                Text("保存").fontWeight(.semibold)
              }
            }
            .disabled(!isSiteScopeDirty || isSavingSiteScope)
            .accessibilityIdentifier("native-sysmod-sitescope-save")
          } else if domain == .scraping {
            Button {
              Task { await saveScrapingSwitches() }
            } label: {
              if isSavingScraping {
                ProgressView().controlSize(.small).tint(.primary)
              } else {
                Text("保存").fontWeight(.semibold)
              }
            }
            .disabled(!scrapingChanged || isSavingScraping || isLoading || loadFailed)
            .accessibilityIdentifier("native-sysmod-scraping-save")
          } else if domain == .nettest {
            Button {
              let generation = loadGeneration
              Task { await runAllNetTests(generation: generation) }
            } label: {
              if isTestingAllNet {
                ProgressView().controlSize(.small).tint(.primary)
              } else {
                Text("测试全部").fontWeight(.semibold)
              }
            }
            .disabled(isTestingAllNet || netTargets.isEmpty)
            .accessibilityIdentifier("native-sysmod-nettest-all")
          } else if domain == .notifications {
            HStack(spacing: 14) {
              Button {
                showsGlobalNotificationSettings = true
              } label: {
                Image(systemName: "slider.horizontal.3")
              }
              .accessibilityLabel("全局通知设置")
              .accessibilityIdentifier("native-sysmod-notification-global")

              Button {
                showsChannelCreate = true
              } label: {
                Image(systemName: "plus")
              }
              .accessibilityLabel("新建渠道连接")
              .accessibilityIdentifier("native-sysmod-notification-add")
            }
          } else if domain == .directories {
            Menu {
              Button {
                showsDirectoryCreate = true
              } label: {
                Label("新增目录", systemImage: "folder.badge.plus")
              }
              Button {
                showsStorageCreate = true
              } label: {
                Label("新增存储", systemImage: "externaldrive.badge.plus")
              }
            } label: {
              Image(systemName: "plus")
            }
            .accessibilityLabel("新增目录或存储")
            .accessibilityIdentifier("native-sysmod-directory-add")
          }
        }
        .tint(.primary)
        .disabled(isLoading || loadFailed || loadedDomain != domain)
      }
    }
    .task(id: "\(domain.rawValue)|\(reloadToken)|\(policyStore.isResourceSearchEnabled)") {
      if domain == .siteScope && !policyStore.isResourceSearchEnabled {
        domain = Self.Domain.availableDomains(resourceSearchEnabled: false).first ?? .directories
        return
      }
      await load()
    }
  }

  /// 当前分区的具体渲染内容。
  @ViewBuilder
  private var contentSection: some View {
    if domain == .siteScope && !policyStore.isResourceSearchEnabled {
      CinematicPanel {
        Label("当前服务器已关闭 APP 资源搜索功能。", systemImage: "lock.shield")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    } else if isLoading {
      domainSkeleton
        .transition(.opacity)
    } else if loadFailed {
      CinematicPanel {
        VStack(alignment: .leading, spacing: 10) {
          Label("暂时无法读取\(displayedNavigationTitle)", systemImage: "exclamationmark.triangle")
            .font(.headline)
          Button("重试") { reloadToken += 1 }
            .frame(minHeight: 44)
            .accessibilityIdentifier("native-sysmod-retry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    } else {
      switch domain {
      case .siteScope:
        siteScopeContent
      case .directories:
        directoriesContent
      case .services:
        servicesContent
      case .notifications:
        notificationsContent
      case .rules:
        rulesContent
      case .scraping:
        scrapingContent
      case .nettest:
        nettestContent
      }
    }
  }

  /// 按当前系统模块 `domain` 分支渲染与真实页面卡片形态 1:1 对齐的占位骨架。
  @ViewBuilder
  private var domainSkeleton: some View {
    switch domain {
    case .siteScope:
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 8) {
          NativeSkeletonBlock(width: 96, height: 34, cornerRadius: 17)
          NativeSkeletonBlock(width: 96, height: 34, cornerRadius: 17)
          Spacer()
        }
        .nativeSkeletonShimmer()

        CinematicPanel(padding: 12) {
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
              NativeSkeletonBlock(width: 108, height: 15, cornerRadius: 5)
              NativeSkeletonBlock(width: 216, height: 12, cornerRadius: 4)
            }
            Spacer(minLength: 6)
            NativeSkeletonBlock(width: 68, height: 16, cornerRadius: 5)
          }
        }
        .nativeSkeletonShimmer()

        NativeCardListSkeletonView(count: 5, style: .groupedIconList)
      }

    case .directories:
      VStack(alignment: .leading, spacing: 18) {
        sectionHeader("刮削策略", count: 0)
        CinematicPanel(padding: 0) {
          HStack(spacing: 14) {
            NativeSkeletonBlock(width: 24, height: 24, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 4) {
              NativeSkeletonBlock(width: 84, height: 15, cornerRadius: 5)
              NativeSkeletonBlock(width: 196, height: 12, cornerRadius: 4)
            }
            Spacer()
            NativeSkeletonBlock(width: 8, height: 13, cornerRadius: 4)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 14)
          .frame(minHeight: 58)
        }
        .nativeSkeletonShimmer()

        sectionHeader("下载与媒体库整理目录", count: 0)
        VStack(spacing: 14) {
          ForEach(0..<2, id: \.self) { _ in
            CinematicPanel(padding: 15) {
              VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                  NativeSkeletonBlock(width: 32, height: 20, cornerRadius: 10)
                  NativeSkeletonBlock(width: 124, height: 16, cornerRadius: 5)
                  Spacer()
                  NativeSkeletonBlock(width: 48, height: 20, cornerRadius: 10)
                }
                HStack(spacing: 8) {
                  NativeSkeletonBlock(width: 22, height: 22, cornerRadius: 6)
                  NativeSkeletonBlock(width: 188, height: 12, cornerRadius: 4)
                }
                HStack(spacing: 8) {
                  NativeSkeletonBlock(width: 22, height: 22, cornerRadius: 6)
                  NativeSkeletonBlock(width: 206, height: 12, cornerRadius: 4)
                }
                HStack(spacing: 6) {
                  NativeSkeletonBlock(width: 44, height: 18, cornerRadius: 9)
                  NativeSkeletonBlock(width: 56, height: 18, cornerRadius: 9)
                  NativeSkeletonBlock(width: 52, height: 18, cornerRadius: 9)
                }
              }
            }
          }
        }
        .nativeSkeletonShimmer()

        sectionHeader("已挂载存储", count: 0)
        NativeCardListSkeletonView(count: 2, style: .groupedIconList)
      }

    case .services:
      VStack(alignment: .leading, spacing: 14) {
        if policyStore.isResourceSearchEnabled {
          sectionHeader("下载器", count: 0)
          NativeCardListSkeletonView(count: 2, style: .iconRow)
        }
        sectionHeader("媒体服务器", count: 0)
        NativeCardListSkeletonView(count: 2, style: .iconRow)
      }

    case .notifications:
      VStack(alignment: .leading, spacing: 14) {
        sectionHeader("通知渠道", count: 0)
        VStack(spacing: 14) {
          ForEach(0..<3, id: \.self) { _ in
            CinematicPanel(padding: 15) {
              VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 13) {
                  NativeSkeletonBlock(width: 42, height: 42, cornerRadius: 11)
                  VStack(alignment: .leading, spacing: 4) {
                    NativeSkeletonBlock(width: 112, height: 16, cornerRadius: 5)
                    NativeSkeletonBlock(width: 148, height: 12, cornerRadius: 4)
                  }
                  Spacer()
                  NativeSkeletonBlock(width: 48, height: 20, cornerRadius: 10)
                }
                HStack(spacing: 6) {
                  NativeSkeletonBlock(width: 52, height: 18, cornerRadius: 9)
                  NativeSkeletonBlock(width: 58, height: 18, cornerRadius: 9)
                  NativeSkeletonBlock(width: 48, height: 18, cornerRadius: 9)
                }
              }
            }
          }
        }
        .nativeSkeletonShimmer()
      }

    case .rules:
      VStack(alignment: .leading, spacing: 14) {
        sectionHeader("优先级规则组", count: 0)
        VStack(spacing: 12) {
          ForEach(0..<2, id: \.self) { _ in
            CinematicPanel(padding: 13) {
              VStack(alignment: .leading, spacing: 7) {
                HStack {
                  NativeSkeletonBlock(width: 116, height: 16, cornerRadius: 5)
                  Spacer()
                  NativeSkeletonBlock(width: 42, height: 18, cornerRadius: 9)
                }
                NativeSkeletonBlock(height: 12, cornerRadius: 4)
                NativeSkeletonBlock(width: 196, height: 12, cornerRadius: 4)
              }
            }
          }
        }
        .nativeSkeletonShimmer()

        sectionHeader("自定义识别词", count: 0)
        CinematicPanel(padding: 13) {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<4, id: \.self) { idx in
              if idx > 0 { Divider().overlay(.primary.opacity(0.08)) }
              NativeSkeletonBlock(
                width: idx.isMultiple(of: 2) ? 210 : 168, height: 12, cornerRadius: 4)
            }
          }
        }
        .nativeSkeletonShimmer()
      }

    case .scraping:
      VStack(alignment: .leading, spacing: 12) {
        sectionHeader("刮削策略", count: scrapingFields.count)
        CinematicPanel(padding: 14) {
          VStack(spacing: 12) {
            ForEach(0..<min(max(scrapingFields.count, 6), 8), id: \.self) { idx in
              if idx > 0 { Divider().overlay(.primary.opacity(0.08)) }
              HStack {
                NativeSkeletonBlock(
                  width: idx.isMultiple(of: 2) ? 148 : 124, height: 15, cornerRadius: 5)
                Spacer()
                NativeSkeletonBlock(width: 48, height: 28, cornerRadius: 14)
              }
            }
          }
        }
        .nativeSkeletonShimmer()
      }

    case .nettest:
      VStack(alignment: .leading, spacing: 12) {
        sectionHeader("网络连通性测试", count: 0)
        NativeCardListSkeletonView(count: 5, style: .iconRow, showsIcon: false)
      }
    }
  }

  /// 旧后端未提供音乐配置或关闭音乐时只展示原有两类范围。
  private var visibleSiteScopes: [SiteScopeKind] {
    SiteScopeKind.allCases.filter {
      !$0.usesMusicCatalog || (policyStore.isMusicEnabled && originalSites[$0] != nil)
    }
  }

  /// 只提交用户当前可见且改动过的范围。
  private var isSiteScopeDirty: Bool {
    visibleSiteScopes.contains { selectedSites[$0] != originalSites[$0] }
  }

  /// 音乐范围仅展示音乐站和支持音乐分类的综合站。
  private var siteScopeContent: some View {
    let scope = visibleSiteScopes.contains(siteScopeKind) ? siteScopeKind : .search
    let activeSites = allSites.filter {
      $0.isActive && (!scope.usesMusicCatalog || musicSiteIDs?.contains($0.id) == true)
    }
    let selected = selectedSites[scope] ?? []
    return VStack(alignment: .leading, spacing: 14) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(visibleSiteScopes) { kind in
            Button {
              siteScopeKind = kind
            } label: {
              Text("\(kind.title) (\(selectedSites[kind]?.count ?? 0))")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(scope == kind ? Color.white : NativeTheme.chipText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(scope == kind ? NativeTheme.brand : NativeTheme.chipFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-sysmod-sitescope-\(kind.title)")
          }
        }
      }

      CinematicPanel(padding: 12) {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 3) {
            Text("\(scope.title)范围")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
            Text(
              selected.isEmpty
                ? (scope.usesMusicCatalog ? "不选时使用全部音乐站点" : "未勾选特定站点时默认覆盖全部已启用站点")
                : "已选择 \(selected.count) / \(activeSites.count) 个已启用站点"
            )
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.68))
          }
          Spacer(minLength: 6)
          Button("全选") {
            selectedSites[scope] = Set(activeSites.map(\.id))
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(NativeTheme.brand)
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-sysmod-sitescope-all")

          Button("清空") {
            selectedSites[scope] = []
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(.primary.opacity(0.72))
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-sysmod-sitescope-clear")
        }
      }

      if activeSites.isEmpty {
        emptyCard("暂无已启用站点")
      } else {
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            ForEach(Array(activeSites.enumerated()), id: \.element.id) { index, site in
              let isOn = Binding<Bool>(
                get: { selectedSites[scope]?.contains(site.id) == true },
                set: { newValue in
                  if newValue {
                    selectedSites[scope, default: []].insert(site.id)
                  } else {
                    selectedSites[scope, default: []].remove(site.id)
                  }
                }
              )
              Toggle(isOn: isOn) {
                HStack(spacing: 10) {
                  NativeSiteIconView(session: session, siteID: site.id, size: 30, active: true)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(site.name)
                      .font(.subheadline.weight(.medium))
                      .foregroundStyle(.primary)
                    if !site.domain.isEmpty {
                      Text(site.domain)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.primary.opacity(0.55))
                    }
                  }
                }
              }
              .tint(Color(red: 0.62, green: 0.48, blue: 0.94))
              .padding(.horizontal, 14)
              .padding(.vertical, 10)
              .accessibilityIdentifier("native-sysmod-sitescope-toggle-\(site.id)")
              if index < activeSites.count - 1 {
                Divider().overlay(.primary.opacity(0.08))
              }
            }
          }
        }
      }
    }
  }

  /// 目录相关设置入口采用统一的原生导航行。
  private func directoryAction(_ title: String, symbol: String, subtitle: String) -> some View {
    HStack(spacing: 14) {
      Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(width: 24)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.body.weight(.medium))
        Text(subtitle).font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(
        .secondary)
    }.padding(.horizontal, 16).padding(.vertical, 14).frame(minHeight: 58).contentShape(Rectangle())
  }

  /// 目录与存储配置视图（支持新增、编辑、优先级调整、删除整理目录，以及跳转刮削策略）。
  private var directoriesContent: some View {
    VStack(alignment: .leading, spacing: 18) {
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          NavigationLink {
            NativeDirectoryOptionsPage(session: session)
          } label: {
            directoryAction("整理选项", symbol: "slider.horizontal.3", subtitle: "刮削来源、空目录与重命名格式")
          }.accessibilityIdentifier("native-directory-options")
          Divider().padding(.leading, 54)
          NavigationLink {
            NativeSystemModulesPage(session: session, initialDomain: .scraping)
          } label: {
            directoryAction(
              "刮削策略", symbol: "text.below.photo",
              subtitle: policyStore.isMusicEnabled ? "元数据、图片和歌词" : "元数据与图片")
          }.accessibilityIdentifier("native-directory-scraping")
          Divider().padding(.leading, 54)
          NavigationLink {
            NativeClassificationPage(session: session)
          } label: {
            directoryAction("分类策略", symbol: "folder.badge.plus", subtitle: "分类、规则与效果预览")
          }.accessibilityIdentifier("native-directory-classification")
        }.buttonStyle(.plain)
      }

      sectionHeader("下载与媒体库整理目录", count: directories.count)
      if directories.isEmpty {
        emptyCard("暂无目录映射配置，点击右上角「+」新增整理目录。")
      } else {
        ForEach(
          Array(directories.enumerated()).filter {
            policyStore.policy.allowsMediaType($0.element.mediaType)
          }, id: \.offset
        ) { idx, dir in
          Button {
            editingDirectoryIndex = idx
          } label: {
            CinematicPanel(padding: 15) {
              VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                  Text("#\(idx + 1)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(NativeTheme.brand)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(NativeTheme.brand.opacity(0.14), in: Capsule())
                  Text(dir.displayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                  Spacer()
                  if !dir.transferLabel.isEmpty {
                    statusTag(dir.transferLabel, active: true)
                  }
                  Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary.opacity(0.55))
                }

                VStack(alignment: .leading, spacing: 7) {
                  if let src = dir.downloadPath, !src.isEmpty {
                    HStack(spacing: 8) {
                      NativeBrandIcon(
                        kind: .storage,
                        type: StorageInstanceRecord.resolve(dir.storage ?? "local", in: storages)?
                          .type
                          ?? dir.storage ?? "local", size: 22, cornerRadius: 6)
                      Text(src)
                        .font(.caption.monospaced())
                        .foregroundStyle(.primary.opacity(0.82))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    }
                  }
                  if let dst = dir.libraryPath, !dst.isEmpty {
                    HStack(spacing: 8) {
                      NativeBrandIcon(
                        kind: .storage,
                        type: StorageInstanceRecord.resolve(
                          dir.libraryStorage ?? "local", in: storages)?.type
                          ?? dir.libraryStorage ?? "local", size: 22,
                        cornerRadius: 6)
                      Text(dst)
                        .font(.caption.monospaced())
                        .foregroundStyle(NativeTheme.brand)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    }
                  }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                  HStack(spacing: 6) {
                    if let mediaType = dir.mediaType, !mediaType.isEmpty {
                      miniChip(mediaType)
                    }
                    if let category = dir.mediaCategory, !category.isEmpty {
                      miniChip(category)
                    }
                    if !dir.monitorLabel.isEmpty {
                      miniChip(dir.monitorLabel)
                    }
                    if dir.renaming == true {
                      miniChip("智能重命名")
                    }
                    if dir.scraping == true {
                      miniChip("自动刮削")
                    }
                    if dir.notify == true {
                      miniChip("通知")
                    }
                  }
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-directory-row-\(idx)")
          .disabled(savingDirectories)
          .contextMenu {
            Button {
              editingDirectoryIndex = idx
            } label: {
              Label("编辑目录", systemImage: "pencil")
            }
            if idx > 0 {
              Button {
                Task { await moveDirectory(from: idx, to: idx - 1) }
              } label: {
                Label("提高优先级", systemImage: "arrow.up")
              }
            }
            if idx < directories.count - 1 {
              Button {
                Task { await moveDirectory(from: idx, to: idx + 1) }
              } label: {
                Label("降低优先级", systemImage: "arrow.down")
              }
            }
            Divider()
            Button(role: .destructive) {
              pendingDeleteDirectoryIndex = idx
            } label: {
              Label("删除目录", systemImage: "trash")
            }
          }
        }
      }

      HStack {
        Text("存储管理")
          .font(.footnote.weight(.medium))
          .foregroundStyle(.secondary)
          .accessibilityAddTraits(.isHeader)
        Text("\(storages.count) 项")
          .font(.caption2)
          .foregroundStyle(.secondary.opacity(0.85))
        Spacer()
        Button {
          showsStorageCreate = true
        } label: {
          Label("新增存储", systemImage: "plus.circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(NativeTheme.brand)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-sysmod-storage-add-inline")
      }
      .padding(.horizontal, 2)

      if storages.isEmpty {
        emptyCard("暂无已挂载存储，点击「新增存储」挂载本地或远程网盘。")
      } else {
        VStack(spacing: 12) {
          ForEach(Array(storages.enumerated()), id: \.element.reference) { idx, storage in
            storageCard(storage, index: idx)
          }
        }
      }
    }
  }

  /// 下载器与媒体服务器视图（严格脱敏，不展示密钥/密码）。
  private var servicesContent: some View {
    VStack(alignment: .leading, spacing: 14) {
      if policyStore.isResourceSearchEnabled {
        sectionHeader("下载器", count: downloaders.count)
        if downloaders.isEmpty {
          emptyCard("暂无已配置下载器")
        } else {
          ForEach(downloaders) { item in
            serviceRowCard(item, iconKind: .downloader)
          }
        }
      }

      sectionHeader("媒体服务器", count: mediaservers.count)
      if mediaservers.isEmpty {
        emptyCard("暂无已配置媒体服务器")
      } else {
        ForEach(
          mediaservers.filter { policyStore.isMusicEnabled || $0.type.lowercased() != "navidrome" }
        ) { item in
          serviceRowCard(item, iconKind: .mediaServer)
        }
      }
    }
  }

  /// 单条服务脱敏卡片（显示真实下载器与媒体服务器品牌图标）。
  private func serviceRowCard(
    _ item: NativeServiceConfig, iconKind: NativeBrandIconKind
  ) -> some View {
    CinematicPanel(padding: 13) {
      HStack(spacing: 12) {
        NativeBrandIcon(kind: iconKind, type: item.type, size: 40, cornerRadius: 11)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(item.name).font(.headline).foregroundStyle(.primary)
            if item.isDefault {
              miniChip("默认")
            }
          }
          Text(item.type).font(.caption.monospaced()).foregroundStyle(.primary.opacity(0.66))
        }
        Spacer()
        statusTag(item.enabled ? "已启用" : "已停用", active: item.enabled)
      }
    }
  }

  /// 单张存储管理卡片：展示品牌图标、名称、提供方类型、配置状态标签及可用空间进度条。
  private func storageCard(_ storage: StorageInstanceRecord, index: Int) -> some View {
    let usage = storageUsages[storage.reference]
    let isLocal = storage.type.lowercased() == "local"
    let statusTitle = isLocal ? "本地" : (storage.isConfigured ? "已配置" : "未配置")
    return Button {
      configuringStorage = storage
    } label: {
      CinematicPanel(padding: 15) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 13) {
            NativeBrandIcon(kind: .storage, type: storage.type, size: 40, cornerRadius: 11)
            VStack(alignment: .leading, spacing: 3) {
              Text(storage.name)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
              Text("\(storage.displayTypeLabel) · \(storage.type)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 6)
            statusTag(statusTitle, active: storage.isConfigured)
            Image(systemName: "chevron.right")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary.opacity(0.55))
          }

          if let usage, usage.total > 0 {
            let ratio = usage.usedRatio
            let barTint: Color =
              usage.usagePercent > 90
              ? NativeTheme.danger
              : (usage.usagePercent > 70 ? NativeTheme.warning : NativeTheme.success)
            VStack(alignment: .leading, spacing: 6) {
              GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let fillWidth = max(width * min(max(ratio, 0.02), 1.0), 6)
                ZStack(alignment: .leading) {
                  Capsule().fill(NativeTheme.chipFill)
                  Capsule().fill(barTint).frame(width: fillWidth)
                }
              }
              .frame(height: 6)
              HStack {
                Text(
                  "\(NativeStorageManageAPI.formatBytes(usage.used)) / \(NativeStorageManageAPI.formatBytes(usage.total))"
                )
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f%%", usage.usagePercent))
                  .font(.caption2.monospacedDigit().weight(.semibold))
                  .foregroundStyle(barTint)
              }
            }
          }
        }
      }
    }
    .buttonStyle(.plain)
    .contextMenu {
      Button {
        configuringStorage = storage
      } label: {
        Label(isLocal ? "查看与重命名" : "配置 / 授权", systemImage: "gearshape")
      }
      Button {
        renamingStorage = storage
      } label: {
        Label("重命名", systemImage: "pencil")
      }
      if index > 0 {
        Button {
          Task { await moveStorage(from: index, to: index - 1) }
        } label: {
          Label("上移", systemImage: "arrow.up")
        }
      }
      if index < storages.count - 1 {
        Button {
          Task { await moveStorage(from: index, to: index + 1) }
        } label: {
          Label("下移", systemImage: "arrow.down")
        }
      }
      if !isLocal {
        Button(role: .destructive) {
          pendingResetStorage = storage
        } label: {
          Label("重置配置", systemImage: "arrow.counterclockwise")
        }
      }
      Divider()
      Button(role: .destructive) {
        pendingDeleteStorage = storage
      } label: {
        Label("删除存储", systemImage: "trash")
      }
    }
  }

  /// 新版通知渠道设置视图（消费 `/api/v1/notification/channels*`，提供全局通知设置及连接/通知/交互统一编辑）。
  private var notificationsContent: some View {
    let orderedConnections = channelSettings.orderedConnections
    return VStack(alignment: .leading, spacing: 14) {
      Button {
        showsGlobalNotificationSettings = true
      } label: {
        CinematicPanel(padding: 12) {
          HStack(spacing: 8) {
            Image(systemName: "bell.and.waves.left.and.right")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(NativeTheme.brand)
            VStack(alignment: .leading, spacing: 2) {
              Text("全局通知设置")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
              Text("消息范围与时段")
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary.opacity(0.55))
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("native-sysmod-notification-global-card")

      if session.user.isSuperuser {
        Button { showsTemplates = true } label: {
          CinematicPanel(padding: 12) {
            HStack(spacing: 8) {
              Image(systemName: "doc.text").foregroundStyle(NativeTheme.brand)
              Text("通知模板").font(.subheadline.weight(.semibold))
              Spacer(minLength: 0)
              Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(.secondary.opacity(0.55))
            }
          }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-notice-templates")
      }

      sectionHeader("消息渠道连接", count: orderedConnections.count)
      if orderedConnections.isEmpty {
        emptyCard("暂无共享消息渠道连接，点击右上角「+」新建连接。")
      } else {
        ForEach(Array(orderedConnections.enumerated()), id: \.element.id) { idx, conn in
          channelConnectionCard(conn, index: idx, totalCount: orderedConnections.count)
        }
      }
    }
  }

  /// 单张共享消息渠道连接卡片：展示品牌 Logo、名称、总开关、待核验警告与通知/交互状态摘要。
  private func channelConnectionCard(
    _ conn: ChannelConnectionInfoRecord,
    index: Int,
    totalCount: Int
  ) -> some View {
    let route = channelSettings.notificationRoute(for: conn.id)
    let policy = channelSettings.interactionPolicy(for: conn.id)
    let providerLabel = ChannelSettingsHelper.displayProviderName(
      conn.provider, serverProviders: channelSettings.providers)
    let notifySummary: String = {
      guard let route else { return "通知：未配置" }
      if !route.enabled { return "通知：已停用" }
      if let rules = route.rules {
        return "通知：\(rules.count) 条规则"
      }
      return "通知：\(route.messageTypes.count) 类消息"
    }()
    let interactionSummary: String? = policy.map { item in
      if !item.enabled { return "交互：已停用" }
      return "交互：\(ChannelSettingsHelper.admissionModeLabel(item.admission))"
    }

    return Button {
      editingChannelTarget = ChannelEditorTarget(connectionID: conn.id, tab: .connection)
    } label: {
      CinematicPanel(padding: 15) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 13) {
            NativeBrandIcon(
              kind: .notification, type: conn.provider, size: 42, cornerRadius: 11)
            VStack(alignment: .leading, spacing: 3) {
              Text(conn.name)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
              Text("\(providerLabel) · \(conn.provider)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 6)
            if conn.requiresVerification {
              Text("待核验")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(NativeTheme.warning)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(NativeTheme.warning.opacity(0.14), in: Capsule())
            }
            statusTag(conn.enabled ? "已启用" : "已停用", active: conn.enabled)
            Image(systemName: "chevron.right")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary.opacity(0.55))
          }

          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              miniChip(notifySummary)
              if let interactionSummary {
                miniChip(interactionSummary)
              }
            }
          }
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("native-channel-card-\(conn.id)")
    .contextMenu {
      Button {
        editingChannelTarget = ChannelEditorTarget(connectionID: conn.id, tab: .connection)
      } label: {
        Label("连接配置", systemImage: "link")
      }
      Button {
        editingChannelTarget = ChannelEditorTarget(connectionID: conn.id, tab: .notification)
      } label: {
        Label("通知管理", systemImage: "bell")
      }
      if policy != nil {
        Button {
          editingChannelTarget = ChannelEditorTarget(connectionID: conn.id, tab: .interaction)
        } label: {
          Label("交互管理", systemImage: "bubble.left.and.bubble.right")
        }
      }
      if index > 0 {
        Button {
          Task { await moveChannelConnection(from: index, to: index - 1) }
        } label: {
          Label("上移", systemImage: "arrow.up")
        }
      }
      if index < totalCount - 1 {
        Button {
          Task { await moveChannelConnection(from: index, to: index + 1) }
        } label: {
          Label("下移", systemImage: "arrow.down")
        }
      }
      if channelSettings.canDeleteConnections {
        Divider()
        Button(role: .destructive) {
          Task { await requestDeleteChannel(conn) }
        } label: {
          Label("移除连接", systemImage: "trash")
        }
      }
    }
  }

  /// 过滤规则组与自定义识别词视图。
  private var rulesContent: some View {
    VStack(alignment: .leading, spacing: 14) {
      sectionHeader("优先级规则组", count: ruleGroups.count)
      if ruleGroups.isEmpty {
        emptyCard("暂无自定义过滤规则组")
      } else {
        ForEach(ruleGroups) { group in
          CinematicPanel(padding: 13) {
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Text(group.name).font(.headline).foregroundStyle(.primary)
                Spacer()
                if let mediaType = group.mediaType, !mediaType.isEmpty {
                  miniChip(mediaType)
                }
              }
              if !group.ruleString.isEmpty {
                Text(group.ruleString)
                  .font(.caption.monospaced())
                  .foregroundStyle(.primary.opacity(0.76))
                  .lineLimit(3)
              }
            }
          }
        }
      }

      sectionHeader("自定义识别词", count: customIdentifiers.count)
      if customIdentifiers.isEmpty {
        emptyCard("暂无自定义识别词")
      } else {
        CinematicPanel(padding: 13) {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(customIdentifiers.prefix(30).enumerated()), id: \.offset) { idx, line in
              if idx > 0 { Divider().overlay(.primary.opacity(0.08)) }
              Text(line)
                .font(.caption.monospaced())
                .foregroundStyle(.primary.opacity(0.86))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
      }
    }
  }

  /// 音乐功能关闭后不展示或提交音乐相关字段。
  private var scrapingFields: [ScrapingField] {
    ScrapingForm.fields.filter { $0.visible(music: policyStore.isMusicEnabled) }
  }

  /// 仅可见的实际改动允许保存。
  private var scrapingChanged: Bool {
    guard let scrapingPolicy else { return false }
    return scrapingFields.contains { scrapingDraft[$0.key] != scrapingPolicy.initial[$0.key] }
  }

  /// 按媒体分组，使用与系统表单一致的原生单选菜单。
  private var scrapingContent: some View {
    let groups = Dictionary(grouping: scrapingFields, by: \.group)
    let names = scrapingFields.filter { $0.key.hasSuffix("_nfo") }.map(\.group)
    return VStack(alignment: .leading, spacing: 16) {
      ForEach(names, id: \.self) { name in
        let fields = groups[name] ?? []
        sectionHeader(name, count: fields.count)
        CinematicPanel(padding: 14) {
          VStack(spacing: 0) {
            ForEach(fields, id: \.key) { field in
              if field.key != fields.first?.key { Divider() }
              HStack {
                Text(field.title).font(.subheadline)
                Spacer(minLength: 8)
                Picker(
                  field.title,
                  selection: Binding(
                    get: { scrapingDraft[field.key] ?? field.initial },
                    set: {
                      scrapingDraft[field.key] = $0
                      feedback = nil
                    }
                  )
                ) {
                  ForEach(field.options.indices, id: \.self) { i in
                    Text(field.labels[i]).tag(field.options[i])
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .accessibilityIdentifier("native-sysmod-scrape-\(field.key)")
              }
              .frame(minHeight: 44)
            }
          }
        }
      }
    }
    .disabled(isSavingScraping)
  }

  /// 网络连通性诊断视图（`GET /api/v1/system/nettest/targets` + 单目标测速）。
  private var nettestContent: some View {
    VStack(alignment: .leading, spacing: 12) {
      sectionHeader("网络连通性测试", count: netTargets.count)
      if netTargets.isEmpty {
        emptyCard("暂无可用网络测试目标")
      } else {
        ForEach(netTargets) { target in
          let result = netResults[target.id]
          let isTesting = testingTargetID == target.id
          CinematicPanel(padding: 13) {
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 3) {
                Text(target.name).font(.headline).foregroundStyle(.primary)
                Text(target.address)
                  .font(.caption.monospaced())
                  .foregroundStyle(.primary.opacity(0.64))
                  .lineLimit(1)
                if let result {
                  Text(result.summary)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(
                      result.success
                        ? NativeTheme.success
                        : NativeTheme.danger)
                }
              }
              Spacer(minLength: 6)
              Button {
                let generation = loadGeneration
                Task { await runNetTest(target, generation: generation) }
              } label: {
                HStack(spacing: 4) {
                  if isTesting {
                    ProgressView().controlSize(.mini).tint(.primary)
                  } else {
                    Image(systemName: "bolt.horizontal.circle").font(.caption)
                  }
                  Text("测速").font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                  Capsule()
                    .fill(Color(red: 0.56, green: 0.40, blue: 0.86).opacity(0.76))
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.22), lineWidth: 0.6) }
                }
                .frame(minHeight: 34)
              }
              .buttonStyle(.plain)
              .disabled(testingTargetID != nil)
              .accessibilityIdentifier("native-sysmod-nettest-\(target.id)")
            }
          }
        }
      }
    }
  }

  private func sectionHeader(_ title: String, count: Int) -> some View {
    HStack {
      Text(title)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .accessibilityAddTraits(.isHeader)
      Spacer()
      Text("\(count) 项")
        .font(.caption2)
        .foregroundStyle(.secondary.opacity(0.85))
    }
    .padding(.horizontal, 2)
  }

  private func statusTag(_ text: String, active: Bool) -> some View {
    let tint: Color = active ? Color(red: 0.48, green: 0.86, blue: 0.64) : .secondary
    return Text(text)
      .font(.caption2.weight(.medium))
      .foregroundStyle(tint)
      .padding(.horizontal, 7)
      .padding(.vertical, 2.5)
      .background {
        Capsule()
          .fill(.primary.opacity(0.07))
          .overlay { Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.6) }
      }
  }

  private func miniChip(_ text: String) -> some View {
    Text(text)
      .font(.caption2.weight(.medium))
      .foregroundStyle(NativeTheme.brand)
      .padding(.horizontal, 7)
      .padding(.vertical, 2.5)
      .background { Capsule().fill(.primary.opacity(0.09)) }
  }

  private func emptyCard(_ text: String) -> some View {
    CinematicPanel {
      Text(text)
        .font(.subheadline)
        .foregroundStyle(.primary.opacity(0.70))
        .frame(maxWidth: .infinity, minHeight: 80)
    }
  }

  /// 按进入时捕获的分区读取数据；仅当前请求可提交结果、错误与结束状态。
  private func load() async {
    guard !Task.isCancelled else { return }
    if domain == .scraping && (isSavingScraping || scrapingChanged) { return }
    if domain == .directories
      && (savingDirectories || editingDirectoryIndex != nil || showsDirectoryCreate)
    {
      return
    }
    let requestedDomain = domain
    let generation = UUID()
    loadGeneration = generation
    isLoading = true
    loadFailed = false
    isTestingAllNet = false
    testingTargetID = nil
    defer {
      if isCurrentLoad(for: requestedDomain, generation: generation) {
        isLoading = false
      }
    }
    do {
      var shouldRunNetworkTests = false
      switch requestedDomain {
      case .siteScope:
        guard policyStore.isResourceSearchEnabled else { return }
        let sitesEndpoint = try APIEndpoint(path: ["site"], trailingSlash: true)
        async let sitesTask = session.request(
          sitesEndpoint, as: [NativeSiteScopeOption].self,
          requiring: PermissionRequirement(category: .admin)
        ).value
        async let indexerTask: [Int]? = readSetting("IndexerSites")
        async let rssTask: [Int]? = readSetting("RssSites")
        async let musicTask = NativeMusicSiteScope.load(
          session: session, enabled: policyStore.isMusicEnabled)
        let (sites, indexer, subscribe, music) = try await (
          sitesTask, indexerTask, rssTask, musicTask
        )
        try Task.checkCancellation()
        guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
        allSites = sites
        musicSiteIDs = music?.available
        selectedSites = [.search: Set(indexer ?? []), .subscribe: Set(subscribe ?? [])]
        selectedSites[.music] = music?.search
        selectedSites[.musicSubscribe] = music?.subscribe
        originalSites = selectedSites
      case .directories:
        async let dirsTask: [DirectoryRow]? = readSetting("Directories")
        async let storTask: [StorageInstanceRecord]? = readSetting("Storages")
        async let catalogTask: [StorageCatalogItem] = NativeStorageManageAPI.fetchCatalog(
          session: session)
        let (loadedDirectories, loadedStorages, loadedCatalog) = try await (
          dirsTask, storTask, catalogTask
        )
        try Task.checkCancellation()
        guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
        try installDirectories(loadedDirectories ?? [])
        storages = loadedStorages ?? []
        storageCatalog = loadedCatalog
        let snapshotStorages = storages
        Task { await refreshStorageUsages(for: snapshotStorages, generation: generation) }
      case .services:
        let allowDownloaderFetch = policyStore.isResourceSearchEnabled
        async let dlTask: [NativeServiceConfig]? =
          allowDownloaderFetch ? readSetting("Downloaders") : nil
        async let msTask: [NativeServiceConfig]? = readSetting("MediaServers")
        let (loadedDownloaders, loadedMediaServers) = try await (dlTask, msTask)
        try Task.checkCancellation()
        guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
        downloaders = loadedDownloaders ?? []
        mediaservers = loadedMediaServers ?? []
      case .notifications:
        let loadedChannels = try await NativeChannelSettingsAPI.fetchSettings(session: session)
        try Task.checkCancellation()
        guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
        channelSettings = loadedChannels
      case .rules:
        async let grpTask: [NativeFilterRuleGroup]? = readSetting("UserFilterRuleGroups")
        async let idTask: [String]? = readSetting("CustomIdentifiers")
        let (loadedGroups, loadedIdentifiers) = try await (grpTask, idTask)
        try Task.checkCancellation()
        guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
        ruleGroups = loadedGroups ?? []
        customIdentifiers = loadedIdentifiers ?? []
      case .scraping:
        let policy = try await readScrapingPolicy()
        try Task.checkCancellation()
        guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
        scrapingPolicy = policy
        scrapingDraft = policy.initial
      case .nettest:
        let endpoint = try APIEndpoint(path: ["system", "nettest", "targets"])
        let loadedTargets = try await session.request(
          endpoint, as: [NativeNetTestTarget].self,
          requiring: PermissionRequirement(category: .admin)
        ).value
        try Task.checkCancellation()
        guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
        netTargets = loadedTargets
        shouldRunNetworkTests = netResults.isEmpty && !loadedTargets.isEmpty
      }
      try Task.checkCancellation()
      guard isCurrentLoad(for: requestedDomain, generation: generation) else { return }
      loadedDomain = requestedDomain
      guard shouldRunNetworkTests else { return }
      isLoading = false
      await runAllNetTests(generation: generation)
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled, isCurrentLoad(for: requestedDomain, generation: generation) else {
        return
      }
      loadFailed = true
    }
  }

  /// 同时核对请求代次与可见分区，隔离切页、刷新和同分区重试的迟到响应。
  private func isCurrentLoad(for requestedDomain: Domain, generation: UUID) -> Bool {
    loadGeneration == generation && domain == requestedDomain
  }

  /// 严格读取单键配置；仅显式 null 表示未配置，错误必须进入页面重试状态。
  private func readSetting<T: Decodable & Sendable>(_ key: String) async throws -> T? {
    let endpoint = try APIEndpoint(path: ["system", "setting", key])
    return try await session.request(
      endpoint, as: NativeSettingValue<T>.self,
      requiring: PermissionRequirement(category: .admin)
    ).value.value
  }

  /// 每个范围独立确认已提交的快照，失败时保留其余修改。
  private func saveSiteScopes() async {
    guard loadedDomain == .siteScope, !isLoading, !loadFailed, !isSavingSiteScope else { return }
    isSavingSiteScope = true
    defer { isSavingSiteScope = false }
    do {
      for kind in visibleSiteScopes {
        guard let ids = selectedSites[kind], ids != originalSites[kind] else { continue }
        let body = try JSONEncoder().encode(ids.sorted())
        let ep = try APIEndpoint(
          path: ["system", "setting", kind.rawValue], method: .post, body: body)
        try await session.perform(ep, requiring: PermissionRequirement(category: .admin))
        originalSites[kind] = ids
      }
      try Task.checkCancellation()
      feedback = "搜索与订阅站点范围已保存。"
    } catch is CancellationError {
      return
    } catch {
      feedback = "保存站点范围失败，请稍后重试。"
    }
  }

  // MARK: - 存储管理 CRUD 与容量刷新

  /// 静默并发查询各已配置存储的容量统计，失败或未配置项忽略不报错。
  private func refreshStorageUsages(
    for items: [StorageInstanceRecord], generation: UUID
  ) async {
    var updated: [String: StorageUsageInfo] = [:]
    for item in items where item.isConfigured {
      guard !Task.isCancelled, isCurrentLoad(for: .directories, generation: generation) else {
        return
      }
      if let usage = await NativeStorageManageAPI.fetchUsage(
        target: item.reference, session: session)
      {
        updated[item.reference] = usage
      }
    }
    guard !Task.isCancelled, isCurrentLoad(for: .directories, generation: generation) else {
      return
    }
    storageUsages = updated
  }

  /// 仅刷新存储列表与容量数据，不闪烁整体骨架屏。
  private func reloadStoragesAndUsages() async {
    let generation = loadGeneration
    do {
      let loaded: [StorageInstanceRecord] = try await readSetting("Storages") ?? []
      guard !Task.isCancelled, isCurrentLoad(for: .directories, generation: generation) else {
        return
      }
      storages = loaded
      await refreshStorageUsages(for: loaded, generation: generation)
    } catch {
      return
    }
  }

  /// 新增存储实例并立即调用 `POST /api/v1/storage/instances` 持久化，按需自动打开配置/授权弹窗。
  private func addStorageInstance(
    _ record: StorageInstanceRecord, openConfigAfterCreate: Bool
  ) async -> String? {
    guard loadedDomain == .directories, !isLoading, !loadFailed else {
      return "当前列表尚未加载完成，请稍后重试。"
    }
    var next = storages
    next.append(record)
    do {
      try await NativeStorageManageAPI.saveInstances(next, session: session)
      await reloadStoragesAndUsages()
      feedbackIsError = false
      feedback = "已新增存储「\(record.name)」。"
      if openConfigAfterCreate {
        let resolved = storages.first(where: { $0.reference == record.reference }) ?? record
        configuringStorage = resolved
      }
      return nil
    } catch {
      return "保存新增存储失败，请检查名称与类型后重试。"
    }
  }

  /// 重命名指定存储实例并持久化元数据（绝不提交 `config`）。
  private func renameStorageInstance(_ target: StorageInstanceRecord, to newName: String) async
    -> String?
  {
    guard let idx = storages.firstIndex(where: { $0.reference == target.reference }) else {
      return "目标存储不存在，请下拉刷新。"
    }
    var next = storages
    next[idx].name = newName
    do {
      try await NativeStorageManageAPI.saveInstances(next, session: session)
      storages = next
      feedbackIsError = false
      feedback = "已将存储重命名为「\(newName)」。"
      return nil
    } catch {
      return "重命名存储失败，请稍后重试。"
    }
  }

  /// 上移或下移存储实例顺序并持久化。
  private func moveStorage(from source: Int, to destination: Int) async {
    guard storages.indices.contains(source), storages.indices.contains(destination) else { return }
    var next = storages
    let item = next.remove(at: source)
    next.insert(item, at: destination)
    do {
      try await NativeStorageManageAPI.saveInstances(next, session: session)
      storages = next
      feedbackIsError = false
      feedback = "已调整存储顺序。"
    } catch {
      feedbackIsError = true
      feedback = "调整存储顺序失败，请稍后重试。"
    }
  }

  /// 重置非本地存储的连接配置与授权状态。
  private func resetStorageConfig(_ target: StorageInstanceRecord) async {
    do {
      let res = try await NativeStorageManageAPI.manage(
        target: target.reference,
        action: "reset_config",
        as: JSONValue.self,
        session: session
      )
      if res.success {
        storageUsages.removeValue(forKey: target.reference)
        await reloadStoragesAndUsages()
        feedbackIsError = false
        feedback = "已重置存储「\(target.name)」配置。"
      } else {
        feedbackIsError = true
        feedback = res.message.isEmpty ? "重置存储配置失败。" : res.message
      }
    } catch {
      feedbackIsError = true
      feedback = "重置存储配置失败，请稍后重试。"
    }
  }

  /// 删除指定存储实例并持久化剩余元数据列表。
  private func deleteStorageInstance(_ target: StorageInstanceRecord) async {
    let next = storages.filter { $0.reference != target.reference }
    do {
      try await NativeStorageManageAPI.saveInstances(next, session: session)
      storages = next
      storageUsages.removeValue(forKey: target.reference)
      feedbackIsError = false
      feedback = "已删除存储「\(target.name)」。"
    } catch {
      feedbackIsError = true
      feedback = "删除存储失败，请稍后重试。"
    }
  }

  // MARK: - 新版通知渠道 CRUD 持久化

  /// 静默刷新渠道设置总快照。
  private func reloadChannelSettings() async {
    let generation = loadGeneration
    do {
      let latest = try await NativeChannelSettingsAPI.fetchSettings(session: session)
      guard !Task.isCancelled, isCurrentLoad(for: .notifications, generation: generation) else {
        return
      }
      channelSettings = latest
    } catch {
      return
    }
  }

  /// 调整通知渠道卡片顺序，冲突（HTTP 409）时自动提示并重新读取最新列表。
  private func moveChannelConnection(from source: Int, to destination: Int) async {
    let current = channelSettings.orderedConnections.map(\.id)
    guard current.indices.contains(source), current.indices.contains(destination) else { return }
    var nextOrder = current
    let moved = nextOrder.remove(at: source)
    nextOrder.insert(moved, at: destination)
    let expectedOrder = channelSettings.orders["notification"] ?? current
    do {
      try await NativeChannelSettingsAPI.reorderNotifications(
        payload: ChannelCardOrderPayload(order: nextOrder, expectedOrder: expectedOrder),
        session: session
      )
      await reloadChannelSettings()
      feedbackIsError = false
      feedback = "已调整通知渠道顺序。"
    } catch {
      if NativeChannelSettingsAPI.isConflict(error) {
        feedbackIsError = true
        feedback = "其他页面已调整通知渠道顺序，已自动刷新。"
        await reloadChannelSettings()
      } else {
        feedbackIsError = true
        feedback = "调整通知渠道顺序失败，请稍后重试。"
      }
    }
  }

  /// 删除连接前先读取成员与任务引用数量并弹出确认对话框。
  private func requestDeleteChannel(_ conn: ChannelConnectionInfoRecord) async {
    let refs = try? await NativeChannelSettingsAPI.fetchReferences(
      connectionID: conn.id, session: session)
    pendingDeleteChannel = ChannelDeleteTarget(
      connection: conn,
      notificationRevision: channelSettings.notificationRoute(for: conn.id)?.revision,
      interactionRevision: channelSettings.interactionPolicy(for: conn.id)?.revision,
      references: refs
    )
  }

  /// 执行共享连接删除，遇 409 版本冲突自动刷新最新配置。
  private func deleteChannelConnection(_ target: ChannelDeleteTarget) async {
    let payload = ChannelConnectionDeletePayload(
      expectedRevision: target.connection.revision,
      notificationRevision: target.notificationRevision,
      interactionRevision: target.interactionRevision
    )
    do {
      let res = try await NativeChannelSettingsAPI.deleteConnection(
        connectionID: target.connection.id,
        payload: payload,
        session: session
      )
      if res.success {
        await reloadChannelSettings()
        feedbackIsError = false
        feedback = "已移除渠道连接「\(target.connection.name)」。"
      } else {
        feedbackIsError = true
        feedback = res.message.isEmpty ? "移除渠道连接失败。" : res.message
      }
    } catch {
      if NativeChannelSettingsAPI.isConflict(error) {
        feedbackIsError = true
        feedback = "该连接配置已在其他页面更新，已自动重新读取，请确认后再移除。"
        await reloadChannelSettings()
      } else {
        feedbackIsError = true
        feedback = "移除渠道连接失败，请稍后重试。"
      }
    }
  }

  // MARK: - 整理目录 CRUD 持久化

  /// 原始表和显示模型同时更新，保证编辑索引始终指向同一条记录。
  private func installDirectories(_ rows: [DirectoryRow]) throws {
    let decoded = try JSONDecoder().decode(
      [NativeDirectoryConfig].self, from: JSONEncoder().encode(rows))
    directories = decoded
    directoryRows = rows
  }

  /// 仅替换正在编辑的记录。保留扩展字段、未编辑目录和原有优先级。
  private func saveDirectory(_ item: NativeDirectoryConfig, replaceAt index: Int?) async -> Bool {
    var next = directoryRows
    guard
      !directories.enumerated().contains(where: {
        $0.offset != index
          && $0.element.name?.trimmingCharacters(in: .whitespacesAndNewlines) == item.name
      }),
      let data = try? JSONEncoder().encode(item),
      let fields = try? JSONDecoder().decode(DirectoryRow.self, from: data)
    else { return false }
    if let index {
      guard next.indices.contains(index) else { return false }
      next[index] = DirectoryWrite.replacing(
        next[index], known: NativeDirectoryConfig.managedKeys, with: fields)
    } else {
      var created = fields
      created["priority"] = .number(Decimal((directories.compactMap(\.priority).max() ?? -1)) + 1)
      next.append(created)
    }
    return await persistDirectories(
      next,
      successMessage: index == nil
        ? "已新增整理目录「\(item.displayName)」。" : "已保存整理目录「\(item.displayName)」。")
  }

  /// 仅显式移动目录时重排优先级，保留账号引用和未识别字段。
  private func moveDirectory(from source: Int, to destination: Int) async {
    guard directoryRows.indices.contains(source), directoryRows.indices.contains(destination) else {
      return
    }
    var next = directoryRows
    let item = next.remove(at: source)
    next.insert(item, at: destination)
    for index in next.indices { next[index]["priority"] = .number(Decimal(index)) }
    _ = await persistDirectories(next, successMessage: "已更新整理目录优先级。")
  }

  /// 删除只作用于用户确认过的快照。
  private func deleteDirectory(at index: Int) async {
    guard directoryRows.indices.contains(index) else { return }
    var next = directoryRows
    next.remove(at: index)
    _ = await persistDirectories(
      next, successMessage: "已删除整理目录「\(directories[index].displayName)」。")
  }

  /// 写前再次核对整表，拒绝覆盖其他端的新值。失败后再次保存可确认此前已经生效的请求。
  private func persistDirectories(_ next: [DirectoryRow], successMessage: String) async -> Bool {
    guard loadedDomain == .directories, !isLoading, !loadFailed, !savingDirectories else {
      return false
    }
    savingDirectories = true
    defer { savingDirectories = false }
    let generation = loadGeneration
    let baseline = directoryRows
    do {
      var current: [DirectoryRow] = try await readSetting("Directories") ?? []
      guard isCurrentLoad(for: .directories, generation: generation) else { return false }
      if !DirectoryWrite.confirmed(next, by: current) {
        guard current == baseline else { throw SystemPolicy.Failure.conflict }
        let ep = try APIEndpoint(
          path: ["system", "setting", "Directories"], method: .post,
          body: JSONEncoder().encode(next))
        try await session.perform(ep, requiring: PermissionRequirement(category: .admin))
        current = try await readSetting("Directories") ?? []
        guard DirectoryWrite.confirmed(next, by: current) else {
          throw SystemPolicy.Failure.invalid
        }
      }
      guard isCurrentLoad(for: .directories, generation: generation) else { return false }
      try installDirectories(current)
      feedbackIsError = false
      feedback = successMessage
      return true
    } catch {
      guard isCurrentLoad(for: .directories, generation: generation) else { return false }
      feedbackIsError = true
      feedback = "未能确认整理目录，请刷新后核对。"
      return false
    }
  }

  /// 只在明确未配置时使用服务端默认策略。
  private func readScrapingPolicy() async throws -> ScrapingPolicy {
    let raw: [String: JSONValue]? = try await readSetting("ScrapingSwitchs")
    return try ScrapingPolicy(raw ?? [:])
  }

  /// 写前补入其它客户端的新值，写后重新确认。回读失败保留草稿供重试。
  private func saveScrapingSwitches() async {
    guard loadedDomain == .scraping, !isLoading, !loadFailed, !isSavingScraping,
      scrapingChanged, let policy = scrapingPolicy
    else { return }
    let generation = loadGeneration
    let draft = scrapingDraft
    isSavingScraping = true
    feedback = nil
    defer { isSavingScraping = false }
    do {
      var saved = try await readScrapingPolicy()
      guard isCurrentLoad(for: .scraping, generation: generation), !Task.isCancelled else { return }
      let music = policyStore.isMusicEnabled
      if let update = try policy.update(draft, latest: saved, music: music) {
        let endpoint = try APIEndpoint(
          path: ["system", "setting", "ScrapingSwitchs"], method: .post,
          body: JSONEncoder().encode(update))
        try await session.perform(endpoint, requiring: PermissionRequirement(category: .admin))
        saved = try await readScrapingPolicy()
        guard try policy.update(draft, latest: saved, music: music) == nil else {
          throw ScrapingPolicy.Failure.invalid
        }
      }
      guard isCurrentLoad(for: .scraping, generation: generation), !Task.isCancelled else { return }
      scrapingPolicy = saved
      scrapingDraft = saved.initial
      feedbackIsError = false
      feedback = "刮削策略已保存。"
    } catch {
      guard isCurrentLoad(for: .scraping, generation: generation), !Task.isCancelled else { return }
      feedbackIsError = true
      feedback =
        error as? ScrapingPolicy.Failure == .conflict
        ? "同一策略已被修改，请重新进入后核对。" : "未能确认刮削策略，请重试。"
    }
  }

  /// 顺序测试全部网络目标；请求失效后停止后续目标，结束状态仅归属于原请求。
  private func runAllNetTests(generation: UUID) async {
    guard !Task.isCancelled, isCurrentLoad(for: .nettest, generation: generation),
      loadedDomain == .nettest,
      !isTestingAllNet, !netTargets.isEmpty
    else { return }
    isTestingAllNet = true
    defer {
      if isCurrentLoad(for: .nettest, generation: generation) {
        isTestingAllNet = false
      }
    }
    let snapshot = netTargets
    for target in snapshot {
      if Task.isCancelled || !isCurrentLoad(for: .nettest, generation: generation) { break }
      await runNetTest(target, generation: generation)
    }
  }

  /// 执行单目标测速，等待后验证请求代次，取消或过期请求不得写入成功或失败结果。
  private func runNetTest(_ target: NativeNetTestTarget, generation: UUID) async {
    guard !Task.isCancelled, isCurrentLoad(for: .nettest, generation: generation),
      loadedDomain == .nettest,
      !isLoading, !loadFailed
    else { return }
    testingTargetID = target.id
    defer {
      if isCurrentLoad(for: .nettest, generation: generation) {
        testingTargetID = nil
      }
    }
    do {
      let endpoint = try APIEndpoint(
        path: ["system", "nettest"],
        query: [URLQueryItem(name: "target_id", value: target.id)])
      let data = try await session.request(
        endpoint, as: NativeNetTestTimePayload.self,
        requiring: PermissionRequirement(category: .admin)
      ).value
      try Task.checkCancellation()
      guard isCurrentLoad(for: .nettest, generation: generation) else { return }
      let ms = data.time.map { "\(Int($0.rounded())) ms" } ?? "连通正常"
      netResults[target.id] = NativeNetTestResult(success: true, summary: "连通正常 · \(ms)")
    } catch {
      guard !Task.isCancelled, isCurrentLoad(for: .nettest, generation: generation) else { return }
      netResults[target.id] = NativeNetTestResult(success: false, summary: "连接超时或不可达")
    }
  }
}

/// 兼容可空系统设置值的旧接口响应。
private struct NativeSettingValueWrapper<Value: Decodable & Sendable>: Decodable, Sendable {
  let value: Value?
}

/// 目录编辑 DTO 保留源、目标的独立存储引用和完整整理开关。
private struct NativeDirectoryConfig: Codable, Sendable, Identifiable {
  var name: String?
  var priority: Int?
  var storage: String?
  var downloadPath: String?
  var mediaType: String?
  var mediaCategory: String?
  var mediaCategoryID: String?
  var downloadTypeFolder: Bool?
  var downloadCategoryFolder: Bool?
  var monitorType: String?
  var monitorMode: String?
  var transferType: String?
  var overwriteMode: String?
  var libraryPath: String?
  var libraryStorage: String?
  var renaming: Bool?
  var scraping: Bool?
  var notify: Bool?
  var libraryTypeFolder: Bool?
  var libraryCategoryFolder: Bool?

  var id: String {
    "\(priority ?? 0)|\(name ?? "")|\(storage ?? "local")|\(downloadPath ?? "")|\(libraryStorage ?? "local")|\(libraryPath ?? "")"
  }
  var displayName: String { (name?.isEmpty == false ? name : nil) ?? storage ?? "媒体目录" }

  var transferLabel: String {
    switch (transferType ?? "").lowercased() {
    case "link": "硬链接"
    case "softlink": "软链接"
    case "copy": "复制"
    case "move": "移动"
    case "reflink": "Reflink"
    case "": ""
    default: transferType ?? ""
    }
  }

  var monitorLabel: String {
    switch (monitorType ?? "").lowercased() {
    case "downloader": "下载器监控"
    case "monitor": "目录监控"
    case "": ""
    default: monitorType ?? ""
    }
  }

  /// 显式清空时只移除编辑器管理的键。
  static let managedKeys = CodingKeys.allCases.map(\.rawValue)

  /// 保留服务端目录字段名。
  private enum CodingKeys: String, CodingKey, CaseIterable {
    case name, priority, storage, renaming, scraping, notify
    case downloadPath = "download_path"
    case mediaType = "media_type"
    case mediaCategory = "media_category"
    case mediaCategoryID = "media_category_id"
    case downloadTypeFolder = "download_type_folder"
    case downloadCategoryFolder = "download_category_folder"
    case monitorType = "monitor_type"
    case monitorMode = "monitor_mode"
    case transferType = "transfer_type"
    case overwriteMode = "overwrite_mode"
    case libraryPath = "library_path"
    case libraryStorage = "library_storage"
    case libraryTypeFolder = "library_type_folder"
    case libraryCategoryFolder = "library_category_folder"
  }
}

private struct NativeServiceConfig: Decodable, Sendable, Identifiable {
  let name: String
  let type: String
  let enabled: Bool
  let isDefault: Bool
  var id: String { "\(type)-\(name)" }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "服务"
    type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? ""
    enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
    isDefault = (try? c.decodeIfPresent(Bool.self, forKey: .isDefault)) ?? false
  }

  private enum CodingKeys: String, CodingKey {
    case name, type, enabled
    case isDefault = "default"
  }
}

private struct NativeFilterRuleGroup: Decodable, Sendable, Identifiable {
  let name: String
  let ruleString: String
  let mediaType: String?
  var id: String { name }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "规则组"
    ruleString = (try? c.decodeIfPresent(String.self, forKey: .ruleString)) ?? ""
    mediaType = try? c.decodeIfPresent(String.self, forKey: .mediaType)
  }

  private enum CodingKeys: String, CodingKey {
    case name
    case ruleString = "rule_string"
    case mediaType = "media_type"
  }
}

private struct NativeNetTestTarget: Decodable, Sendable, Identifiable {
  let id: String
  let name: String
  let address: String
}

private struct NativeNetTestTimePayload: Decodable, Sendable {
  let time: Double?
}

private struct NativeNetTestResult {
  let success: Bool
  let summary: String
}

/// 站点范围选择项轻量解码模型。
private struct NativeSiteScopeOption: Decodable, Sendable, Identifiable {
  let id: Int
  let name: String
  let domain: String
  let isActive: Bool

  private enum CodingKeys: String, CodingKey {
    case id, name, domain
    case isActive = "is_active"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = (try? c.decode(Int.self, forKey: .id)) ?? 0
    name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "站点 #\(id)"
    domain = (try? c.decodeIfPresent(String.self, forKey: .domain)) ?? ""
    isActive = (try? c.decodeIfPresent(Bool.self, forKey: .isActive)) ?? true
  }
}

// MARK: - 整理目录新增/编辑弹窗

/// 目录编辑保持实例身份与品牌分离，显式保存时才固定旧类型首项。
@MainActor
private struct NativeDirectoryEditorSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession
  let initial: NativeDirectoryConfig?
  let storages: [StorageInstanceRecord]
  var onDelete: (() -> Void)? = nil
  let onSave: (NativeDirectoryConfig) async -> Bool

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var name: String
  @State private var storage: String
  @State private var downloadPath: String
  @State private var mediaType: String
  @State private var mediaCategory: String
  @State private var categoryID: String
  @State private var catalog: DirectoryCatalog?
  @State private var categoryFailed = false
  @State private var attempt = 0
  @State private var saving = false
  @State private var saveFailed = false
  @State private var downloadTypeFolder: Bool
  @State private var downloadCategoryFolder: Bool
  @State private var monitorType: String
  @State private var monitorMode: String
  @State private var transferType: String
  @State private var transferChoices: [(String, String)] = []
  @State private var loadedPair: [String] = []
  @State private var transferFailed = false
  @State private var transferAttempt = 0
  @State private var overwriteMode: String
  @State private var libraryStorage: String
  @State private var libraryPath: String
  @State private var libraryTypeFolder: Bool
  @State private var libraryCategoryFolder: Bool
  @State private var renaming: Bool
  @State private var scraping: Bool
  @State private var notify: Bool

  /// 以配置首项解析旧目录，不在打开编辑器时发起任何保存。
  /// 旧目录保留明确关闭的监控和整理状态，新增目录单独采用创建默认值。
  init(
    session: NativeSession, initial: NativeDirectoryConfig?,
    storages: [StorageInstanceRecord],
    onDelete: (() -> Void)? = nil,
    onSave: @escaping (NativeDirectoryConfig) async -> Bool
  ) {
    self.session = session
    self.initial = initial
    self.storages = storages
    self.onDelete = onDelete
    self.onSave = onSave
    _name = State(initialValue: initial?.name ?? "")
    let source = initial?.storage ?? "local"
    _storage = State(
      initialValue: StorageInstanceRecord.resolve(source, in: storages)?.reference ?? source)
    _downloadPath = State(initialValue: initial?.downloadPath ?? "")
    _mediaType = State(initialValue: initial?.mediaType ?? "")
    _mediaCategory = State(initialValue: initial?.mediaCategory ?? "")
    _categoryID = State(initialValue: initial?.mediaCategoryID ?? "")
    _downloadTypeFolder = State(initialValue: initial?.downloadTypeFolder ?? false)
    _downloadCategoryFolder = State(initialValue: initial?.downloadCategoryFolder ?? false)
    _monitorType = State(initialValue: initial?.monitorType ?? (initial == nil ? "downloader" : ""))
    _monitorMode = State(initialValue: initial?.monitorMode ?? "fast")
    _transferType = State(initialValue: initial?.transferType ?? (initial == nil ? "link" : ""))
    _overwriteMode = State(initialValue: initial?.overwriteMode ?? (initial == nil ? "size" : ""))
    let target = initial?.libraryStorage ?? "local"
    _libraryStorage = State(
      initialValue: StorageInstanceRecord.resolve(target, in: storages)?.reference ?? target)
    _libraryPath = State(initialValue: initial?.libraryPath ?? "")
    _libraryTypeFolder = State(initialValue: initial?.libraryTypeFolder ?? false)
    _libraryCategoryFolder = State(initialValue: initial?.libraryCategoryFolder ?? false)
    _renaming = State(initialValue: initial?.renaming ?? (initial == nil))
    _scraping = State(initialValue: initial?.scraping ?? (initial == nil))
    _notify = State(initialValue: initial?.notify ?? true)
  }

  /// 可选存储取自服务端，同时保留目录已引用的旧实例。
  private var storageChoices: [NativeBrandChoiceItem] {
    var choices = storages.map {
      NativeBrandChoiceItem(id: $0.reference, title: $0.name, iconType: $0.type)
    }
    for reference in [storage, libraryStorage]
    where !choices.contains(where: { $0.id == reference }) {
      choices.append(.init(id: reference, title: reference))
    }
    return choices
  }

  /// 切换存储或重试后，旧请求不得覆盖新选择或启用保存。
  private var transferKey: [String] { [storage, libraryStorage, String(transferAttempt)] }

  /// 按存储实例请求支持的整理方式，不从提供方名称推断能力。
  private func transferCatalog(_ target: String) async throws -> DirectoryTransfers {
    let envelope = try await NativeStorageManageAPI.manage(
      target: target, action: "support_transtype", as: DirectoryTransfers.self, session: session)
    guard envelope.success, let result = envelope.data else { throw SystemPolicy.Failure.invalid }
    return result
  }

  /// 两端均支持的方式才可选。服务端能力读取失败时保留用户原选择并提供重试。
  private func loadTransferChoices() async {
    let key = transferKey
    let source = storage
    let target = libraryStorage
    transferFailed = false
    loadedPair = []
    do {
      let origin = try await transferCatalog(source)
      try Task.checkCancellation()
      let destination = source == target ? origin : try await transferCatalog(target)
      let choices = try origin.options(to: destination, sameInstance: source == target)
      guard !Task.isCancelled, key == transferKey else { return }
      transferChoices = choices
      if !choices.contains(where: { $0.0 == transferType }) {
        transferType = choices.contains(where: { $0.0 == "copy" }) ? "copy" : ""
      }
      loadedPair = key
    } catch {
      if !Task.isCancelled && key == transferKey { transferFailed = true }
    }
  }

  /// 不允许未确认的旧路径或失效引用通过其他编辑动作写回。
  private var canSubmit: Bool {
    !saving && loadedPair == transferKey
      && transferChoices.contains(where: { $0.0 == transferType })
      && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (!hasReference || selectedCategory != nil) && policyStore.policy.allowsMediaType(mediaType)
  }

  /// 保存时仅以稳定身份或唯一旧路径为准。
  private var selectedCategory: DirectoryCategory? {
    catalog?.resolve(type: mediaType, id: categoryID, path: mediaCategory)
  }

  /// 有旧路径或 ID 时禁用类别子目录，避免额外嵌套。
  private var hasReference: Bool { !categoryID.isEmpty || !mediaCategory.isEmpty }

  /// 用户主动变更类型时才清除已有分类和类型文件夹选项。
  private var typeSelection: Binding<String> {
    Binding(
      get: { mediaType },
      set: { type in
        guard type != mediaType else { return }
        mediaType = type
        categoryID = ""
        mediaCategory = ""
        if !type.isEmpty {
          downloadTypeFolder = false
          libraryTypeFolder = false
        }
      })
  }

  /// 选择具体分类时以活动定义刷新快照，清空时同时移除旧路径。
  private var categorySelection: Binding<String> {
    Binding(
      get: { selectedCategory?.id ?? categoryID },
      set: { id in
        guard id.isEmpty || id != selectedCategory?.id else { return }
        categoryID = id
        mediaCategory = ""
        if !id.isEmpty {
          downloadCategoryFolder = false
          libraryCategoryFolder = false
        }
      })
  }

  /// 仅展示允许当前媒体类型的已启用分类。
  private var categoryOptions: [(String, String)] {
    [("", "全部")]
      + (catalog?.categories ?? []).filter { $0.enabled && $0.type == mediaType }.map {
        ($0.id, $0.label)
      }
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            if saveFailed { Text("保存未确认，请核对目录名称和服务端配置后重试").foregroundStyle(NativeTheme.danger) }
            basicSection
            sourceStorageSection
            transferRuleSection
            targetLibrarySection
            behaviorSwitchesSection
            if let onDelete {
              Button(role: .destructive) {
                dismiss()
                onDelete()
              } label: {
                Label("删除该整理目录", systemImage: "trash")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, minHeight: 50)
                  .background(
                    NativeTheme.danger.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
        .disabled(saving)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("native-directory-editor-scroll")
      }
      .navigationTitle(initial == nil ? "新增整理目录" : "编辑整理目录")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .task(id: attempt) {
        categoryFailed = false
        do {
          catalog = try await session.request(
            APIEndpoint(path: ["media", "classification", "policy"]),
            as: DirectoryCatalog.self, requiring: .init(category: .admin)
          ).value
        } catch { categoryFailed = true }
      }
      .task(id: transferKey) { await loadTransferChoices() }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }.disabled(saving)
            .tint(.primary)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(saving ? "保存中" : "保存") { Task { await commitSave() } }
            .fontWeight(.semibold)
            .tint(.primary)
            .disabled(!canSubmit)
        }
      }
    }
    .interactiveDismissDisabled(saving)
    .nativeGlassSheet()
  }

  private var basicSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("目录标识与适用范围")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          HStack(spacing: 12) {
            Text("别名")
              .font(.body)
            TextField("例如：电影主目录", text: $name)
              .multilineTextAlignment(.trailing)
              .font(.body)
          }
          .padding(.horizontal, 16)
          .frame(minHeight: 54)
          CinematicFormDivider()
          dirMenuRow(
            title: "媒体类型",
            value: mediaType.isEmpty ? "全部" : mediaType,
            options: [("", "全部"), ("电影", "电影"), ("电视剧", "电视剧"), ("音乐", "音乐")].filter {
              policyStore.isMusicEnabled || $0.0 != "音乐"
            },
            selection: typeSelection
          ).accessibilityIdentifier("directory-media-type")
          if !mediaType.isEmpty || hasReference {
            CinematicFormDivider()
            if categoryFailed {
              Button("分类读取失败，重新加载") { attempt += 1 }.padding(12)
            } else if catalog == nil {
              ProgressView().padding(12)
            } else {
              dirMenuRow(
                title: "媒体分类",
                value: selectedCategory?.label
                  ?? (hasReference ? (categoryID.isEmpty ? mediaCategory : categoryID) : "全部"),
                options: categoryOptions, selection: categorySelection
              )
              .accessibilityIdentifier("directory-media-category")
              if hasReference && selectedCategory == nil {
                Text("分类已失效或不唯一，请重新选择").font(.caption).foregroundStyle(NativeTheme.danger).padding(
                  10)
              }
            }
          }
        }
      }
    }
  }

  private var sourceStorageSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("源目录与存储")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
      NativeBrandOptionGrid(
        kind: .storage,
        items: storageChoices,
        selection: $storage,
        columns: 3,
        caseSensitive: true,
        accessibilityPrefix: "native-directory-source"
      )
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 6) {
            Text("源目录路径（下载目录）")
              .font(.footnote.weight(.medium))
              .foregroundStyle(.secondary)
            TextField("/downloads", text: $downloadPath)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.body.monospaced())
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          if mediaType.isEmpty {
            CinematicFormDivider()
            Toggle("按媒体类型建子目录", isOn: $downloadTypeFolder)
              .font(.body)
              .tint(appearance.accentColor)
              .padding(.horizontal, 16)
              .frame(minHeight: 52)
          }
          if !hasReference {
            CinematicFormDivider()
            Toggle("按媒体分类建子目录", isOn: $downloadCategoryFolder)
              .font(.body)
              .tint(appearance.accentColor)
              .padding(.horizontal, 16)
              .frame(minHeight: 52)
          }
        }
      }
    }
  }

  private var transferRuleSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("监控与整理方式")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          dirMenuRow(
            title: "监控方式",
            value: monitorType == "monitor"
              ? "目录监控" : (monitorType == "downloader" ? "下载器监控" : "不监控"),
            options: [("", "不监控"), ("downloader", "下载器监控"), ("monitor", "目录监控")],
            selection: $monitorType
          )
          if monitorType == "monitor" {
            CinematicFormDivider()
            dirMenuRow(
              title: "监控模式",
              value: monitorMode == "compatibility" ? "兼容模式" : "性能模式",
              options: [("fast", "性能模式"), ("compatibility", "兼容模式")],
              selection: $monitorMode
            )
          }
          CinematicFormDivider()
          if transferFailed {
            Button("整理方式读取失败，重新加载") { transferAttempt += 1 }.padding(12)
          } else if loadedPair != transferKey {
            ProgressView().padding(12)
          } else {
            dirMenuRow(
              title: "整理方式",
              value: transferChoices.first(where: { $0.0 == transferType })?.1 ?? transferType,
              options: transferChoices, selection: $transferType
            ).accessibilityIdentifier("directory-transfer-mode")
          }
          CinematicFormDivider()
          dirMenuRow(
            title: "覆盖模式",
            value: [
              ("", "默认"), ("never", "从不覆盖"), ("always", "总是覆盖"), ("size", "按文件大小覆盖"),
              ("latest", "仅保留最新版本"),
            ].first(where: { $0.0 == overwriteMode })?.1 ?? overwriteMode,
            options: [
              ("", "默认"), ("never", "从不覆盖"),
              ("always", "总是覆盖"),
              ("size", "按文件大小覆盖"),
              ("latest", "仅保留最新版本"),
            ],
            selection: $overwriteMode
          )
        }
      }
    }
  }

  private var targetLibrarySection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("目标媒体库目录")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
      NativeBrandOptionGrid(
        kind: .storage,
        items: storageChoices,
        selection: $libraryStorage,
        columns: 3,
        caseSensitive: true,
        accessibilityPrefix: "native-directory-target"
      )
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 6) {
            Text("媒体库路径")
              .font(.footnote.weight(.medium))
              .foregroundStyle(.secondary)
            TextField("/media", text: $libraryPath)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.body.monospaced())
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          if mediaType.isEmpty {
            CinematicFormDivider()
            Toggle("按媒体类型建子目录", isOn: $libraryTypeFolder)
              .font(.body)
              .tint(appearance.accentColor)
              .padding(.horizontal, 16)
              .frame(minHeight: 52)
          }
          if !hasReference {
            CinematicFormDivider()
            Toggle("按媒体分类建子目录", isOn: $libraryCategoryFolder)
              .font(.body)
              .tint(appearance.accentColor)
              .padding(.horizontal, 16)
              .frame(minHeight: 52)
          }
        }
      }
    }
  }

  /// 目录设置菜单按稳定值区分同名选项。
  private func dirMenuRow(
    title: String,
    value: String,
    options: [(value: String, label: String)],
    selection: Binding<String>
  ) -> some View {
    Menu {
      ForEach(options, id: \.value) { item in
        Button {
          selection.wrappedValue = item.value
        } label: {
          if selection.wrappedValue == item.value {
            Label(item.label, systemImage: "checkmark")
          } else {
            Text(item.label)
          }
        }
      }
    } label: {
      HStack(spacing: 10) {
        Text(title).font(.body).foregroundStyle(.primary)
        Spacer()
        Text(value).font(.subheadline).foregroundStyle(.secondary)
        Image(systemName: "chevron.up.chevron.down")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary.opacity(0.65))
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 54)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var behaviorSwitchesSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("入库处理选项")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          Toggle("智能重命名", isOn: $renaming)
            .font(.body)
            .tint(appearance.accentColor)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
          CinematicFormDivider()
          Toggle("自动刮削元数据", isOn: $scraping)
            .font(.body)
            .tint(appearance.accentColor)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
          CinematicFormDivider()
          Toggle("入库完成后发送通知", isOn: $notify)
            .font(.body)
            .tint(appearance.accentColor)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
        }
      }
    }
  }

  /// 显式保存目录草稿，独立提交两端实例身份与可用整理方式。
  private func commitSave() async {
    guard canSubmit else { return }
    saving = true
    defer { saving = false }
    saveFailed = false
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedDownload = downloadPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedLibrary = libraryPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let category = selectedCategory
    let record = NativeDirectoryConfig(
      name: trimmedName.isEmpty ? nil : trimmedName,
      priority: initial?.priority,
      storage: storage.isEmpty ? "local" : storage,
      downloadPath: trimmedDownload.isEmpty ? nil : trimmedDownload,
      mediaType: mediaType.isEmpty ? nil : mediaType,
      mediaCategory: category?.fullPath,
      mediaCategoryID: category?.id,
      downloadTypeFolder: downloadTypeFolder,
      downloadCategoryFolder: downloadCategoryFolder,
      monitorType: monitorType.isEmpty ? nil : monitorType,
      monitorMode: monitorType == "monitor" ? monitorMode : initial?.monitorMode,
      transferType: transferType.isEmpty ? nil : transferType,
      overwriteMode: overwriteMode.isEmpty ? nil : overwriteMode,
      libraryPath: trimmedLibrary.isEmpty ? nil : trimmedLibrary,
      libraryStorage: libraryStorage.isEmpty ? "local" : libraryStorage,
      renaming: renaming,
      scraping: scraping,
      notify: notify,
      libraryTypeFolder: libraryTypeFolder,
      libraryCategoryFolder: libraryCategoryFolder
    )
    if await onSave(record) { dismiss() } else { saveFailed = true }
  }
}

/// 整理选项独立于目录列表保存，避免覆盖尚未编辑的目录记录。
@MainActor
private struct NativeDirectoryOptionsPage: View {
  let session: NativeSession
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @State private var policy: DirectoryPolicy?
  @State private var draft: [String: String] = [:]
  @State private var loading = true
  @State private var saving = false
  @State private var notice = ""
  @State private var attempt = 0

  /// 仅展示当前实例已公布的模板。
  private var templates: [String] {
    DirectoryPolicy.templates.filter {
      draft[$0] != nil && (policyStore.isMusicEnabled || $0 != DirectoryPolicy.music)
    }
  }

  /// 来源按服务端目录展示，隐藏项不影响保存。
  private var sources: [String] {
    (policy?.sources.keys.map { $0 } ?? []).filter { policyStore.policy.allowsMediaSource($0) }
      .sorted()
  }

  /// 只允许保存可见变化。
  private var changed: Bool {
    guard let policy else { return false }
    return (templates + [DirectoryPolicy.cleanup, DirectoryPolicy.source]).contains {
      draft[$0] != policy.initial[$0]
    }
  }

  /// 原生多行编辑器保留模板内部换行与缩进。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if !notice.isEmpty { Text(notice).font(.subheadline) }
          if loading {
            ProgressView()
          } else if let policy {
            CinematicPanel {
              VStack(spacing: 12) {
                if let selected = draft[DirectoryPolicy.source] {
                  HStack {
                    Text("刮削来源")
                    Spacer()
                    Menu {
                      ForEach(sources, id: \.self) { id in
                        Button(policy.sources[id] ?? id) {
                          draft[DirectoryPolicy.source] = id
                          notice = ""
                        }
                      }
                    } label: {
                      HStack {
                        Text(policy.sources[selected] ?? selected)
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                      }
                    }.disabled(sources.isEmpty).accessibilityIdentifier("directory-source")
                  }
                  Divider()
                }
                Toggle(
                  "清理挂载盘空目录",
                  isOn: Binding(
                    get: { draft[DirectoryPolicy.cleanup] == "true" },
                    set: {
                      draft[DirectoryPolicy.cleanup] = String($0)
                      notice = ""
                    }
                  )
                ).accessibilityIdentifier("directory-cleanup")
              }
            }
            ForEach(templates, id: \.self) { key in
              let title =
                key == DirectoryPolicy.music ? "音乐" : (key == "TV_RENAME_FORMAT" ? "电视剧" : "电影")
              CinematicPanel {
                VStack(alignment: .leading, spacing: 8) {
                  HStack {
                    Text(title + "重命名格式").font(.headline)
                    Spacer()
                    Button("恢复默认") {
                      draft[key] = ""
                      notice = ""
                    }.font(.caption).accessibilityIdentifier("directory-reset-" + key)
                  }
                  TextEditor(
                    text: Binding(
                      get: { draft[key] ?? "" },
                      set: {
                        draft[key] = $0
                        notice = ""
                      })
                  )
                  .autocorrectionDisabled().textInputAutocapitalization(.never)
                  .scrollContentBackground(.hidden).font(.system(.footnote, design: .monospaced))
                  .frame(minHeight: 118).accessibilityIdentifier("directory-template-" + key)
                  if draft[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                    Text("保存后使用服务端默认模板").font(.caption).foregroundStyle(.secondary)
                  }
                }
              }
            }
          } else {
            Button("重新加载") { attempt += 1 }
          }
        }
        .disabled(saving).frame(maxWidth: 840).padding(.horizontal, CinematicStyle.margin).padding(
          .vertical, 16)
      }.scrollDismissesKeyboard(.interactively).modifier(NativeSoftTopScrollEdge())
    }
    .navigationTitle("整理选项").navigationBarTitleDisplayMode(.inline).nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(saving ? "保存中" : "保存") { Task { await save() } }
          .disabled(!changed || saving || loading).accessibilityIdentifier("directory-options-save")
      }
    }
    .task(id: attempt) {
      guard policy == nil else { return }
      loading = true
      notice = ""
      defer { loading = false }
      do {
        let loaded = try await read()
        policy = loaded
        draft = loaded.initial
      } catch { notice = "读取整理选项失败，请重试" }
    }
  }

  /// 仅保留界面所需字段，服务端目录没有返回的旧来源可以保留。
  private func read() async throws -> DirectoryPolicy {
    let env = try await session.request(
      APIEndpoint(path: ["system", "env"]), as: [String: JSONValue].self,
      requiring: .init(category: .admin)
    ).value
    let cleanup = try await session.request(
      APIEndpoint(path: ["system", "setting", DirectoryPolicy.cleanup]),
      as: NativeSettingValue<Bool>.self, requiring: .init(category: .admin)
    ).value.value
    let rows = try await session.request(
      APIEndpoint(path: ["media", "source"]),
      as: [NativeMediaSourceSettingsPage.BackendMediaSourceRecord].self,
      requiring: .init(category: .admin)
    ).value
    var sources: [String: String] = [:]
    for row in rows where !row.mediaSource.isEmpty {
      let types = row.mediaTypes ?? []
      if !types.isEmpty && !types.contains(where: { policyStore.policy.allowsMediaType($0) }) {
        continue
      }
      sources[row.mediaSource] = row.name ?? row.mediaSource
    }
    return try DirectoryPolicy(environment: env, cleanup: cleanup, sources: sources)
  }

  /// 只在明确清空时读取服务端声明的默认模板，避免固化特定版本的模板内容。
  private func defaultTemplate(_ key: String) async throws -> String {
    let endpoint = try APIEndpoint(
      path: ["system", "settings", "describe", key],
      query: [.init(name: "include_value", value: "false")])
    let result = try await session.request(
      endpoint, as: [String: JSONValue].self, requiring: .init(category: .admin)
    ).value
    guard result["setting_key"] == .string(key),
      case .object(let definition) = result["definition"],
      case .string(let value) = definition["default"]
    else { throw SystemPolicy.Failure.invalid }
    return value
  }

  /// 两个接口分开确认，部分保存失败时保留输入并跳过已生效的写入。
  private func save() async {
    guard let policy, changed, !saving else { return }
    saving = true
    notice = ""
    defer { saving = false }
    do {
      var defaults: [String: String] = [:]
      for key in policy.resets(draft, music: policyStore.isMusicEnabled) {
        defaults[key] = try await defaultTemplate(key)
      }
      let latest = try await read()
      let music = policyStore.isMusicEnabled
      if let selected = draft[DirectoryPolicy.source],
        selected != policy.initial[DirectoryPolicy.source],
        !policyStore.policy.allowsMediaSource(selected)
      {
        throw SystemPolicy.Failure.invalid
      }
      var changes = try policy.changes(draft, latest: latest, defaults: defaults, music: music)
      let flag = changes.removeValue(forKey: DirectoryPolicy.cleanup)
      if !changes.isEmpty {
        let ep = try APIEndpoint(
          path: ["system", "env"], method: .post, body: JSONEncoder().encode(changes))
        try await session.perform(ep, requiring: .init(category: .admin))
      }
      if let flag {
        let ep = try APIEndpoint(
          path: ["system", "setting", DirectoryPolicy.cleanup], method: .post,
          body: JSONEncoder().encode(flag))
        try await session.perform(ep, requiring: .init(category: .admin))
      }
      let saved = try await read()
      guard try policy.changes(draft, latest: saved, defaults: defaults, music: music).isEmpty
      else { throw SystemPolicy.Failure.invalid }
      self.policy = saved
      draft = saved.initial
      notice = "整理选项已保存"
    } catch SystemPolicy.Failure.conflict { notice = "选项已在其他位置修改，请重新打开核对" } catch {
      notice = "无法确认全部设置，请检查后重试"
    }
  }
}
