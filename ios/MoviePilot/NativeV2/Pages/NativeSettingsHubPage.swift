import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 原生设置主中心：按职能聚焦为五组（媒体链路 / 消息通知 / 通用偏好 / 系统维护 / 账号安全），
/// 移除顶部域名与版本身份卡，统一采用 ScrollView + 毛玻璃分组列表卡片。
@MainActor
struct NativeSettingsHubPage: View {
  let session: NativeSession
  let snapshot: NativeSessionSnapshot
  let currentLanguage: AppLanguage
  let onNavigate: (NativeWorkspaceDestination) -> Void
  let onOpenModules: () -> Void
  let onSelectLanguage: (AppLanguage) -> Void
  let onSwitchServer: () -> Void
  let onLogout: () -> Void

  @State private var isOverviewLoading = false
  @State private var storage: NativeSettingsStorageBrief?
  @State private var userCount: Int?
  @State private var pendingAuthCount: Int = 0
  @State private var approvedAuthCount: Int = 0
  @State private var mediaServerCount: Int?
  @State private var cacheBytes: Int64 = 0
  @State private var showsNotificationSettings = false
  @State private var showsWidgetSettings = false
  @State private var showsPasskeySettings = false
  @State private var showsGitHubAuthorization = false
  @State private var showsServerUpdate = false
  @State private var showsClientUpdate = false
  @State private var serverUpdateStatus: NativeSystemUpdateStatus?
  @State private var showsClearCacheConfirm = false
  @State private var showsLogoutConfirm = false
  @State private var cacheClearedNotice = false
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage("nativeV2.showFloatingAssistant") private var showFloatingAssistant = true
  @AppStorage("nativeV2.playback.aspectFill") private var playbackAspectFill = false
  @AppStorage("nativeV2.playback.defaultRate") private var playbackDefaultRate = 1.0
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @ObservedObject private var petStore: NativeAgentPetStore

  init(
    session: NativeSession,
    snapshot: NativeSessionSnapshot,
    currentLanguage: AppLanguage,
    onNavigate: @escaping (NativeWorkspaceDestination) -> Void,
    onOpenModules: @escaping () -> Void,
    onSelectLanguage: @escaping (AppLanguage) -> Void,
    onSwitchServer: @escaping () -> Void,
    onLogout: @escaping () -> Void
  ) {
    self.session = session
    self.snapshot = snapshot
    self.currentLanguage = currentLanguage
    self.onNavigate = onNavigate
    self.onOpenModules = onOpenModules
    self.onSelectLanguage = onSelectLanguage
    self.onSwitchServer = onSwitchServer
    self.onLogout = onLogout
    _petStore = ObservedObject(wrappedValue: NativeAgentPetStore.shared(for: session))
    if snapshot.user.isSuperuser,
      let cached: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        NativeSettingsHubOverviewCache.cacheKey, session: session)
    {
      _storage = State(initialValue: cached.storage)
      _userCount = State(initialValue: cached.userCount)
      _pendingAuthCount = State(initialValue: cached.pendingAuthCount)
      _approvedAuthCount = State(initialValue: cached.approvedAuthCount)
      _mediaServerCount = State(initialValue: cached.mediaServerCount)
    }
  }

  /// 使用当前实例的界面语言展示固定文案、状态和计数。
  private func t(_ key: String, _ arguments: CVarArg...) -> String {
    let text = L10n.text(key, language: currentLanguage)
    guard !arguments.isEmpty else { return text }
    return String(
      format: text, locale: Locale(identifier: currentLanguage.rawValue), arguments: arguments)
  }

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          if snapshot.user.isSuperuser {
            if let storage {
              storageTelemetryCard(storage)
            } else if isOverviewLoading {
              storageTelemetrySkeletonCard
            }
            adminTopStatusGrid
            coreWorkflowSection
          } else {
            memberAccountBindingSection
            memberPlaybackSection
          }

          notificationsSection
          preferencesSection
          systemMaintenanceSection
          accountSecuritySection
          appVersionFooter
        }
        .frame(maxWidth: NativeDeviceLayout.isIPad ? 840 : 740, alignment: .leading)
        .padding(.horizontal, NativeDeviceLayout.isIPad ? 24 : CinematicStyle.margin)
        .padding(.top, 14)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable {
        await loadOverview(forceRefresh: true)
        await loadServerUpdateStatus()
      }
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-settings-scroll")
    }
    .navigationTitle(t("设置"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .sheet(isPresented: $showsNotificationSettings) {
      NativeNotificationSettingsSheet(session: session)
        .nativeAdaptiveSheetSizing()
    }
    .sheet(isPresented: $showsGitHubAuthorization) {
      NativeGitHubAuthorizationSheet(session: session, language: currentLanguage)
        .nativeAdaptiveSheetSizing()
    }
    .sheet(isPresented: $showsPasskeySettings) {
      NativePasskeySettingsSheet(session: session).nativeAdaptiveSheetSizing()
    }
    .sheet(isPresented: $showsWidgetSettings) {
      NativeWidgetSettingsSheet(session: session)
        .nativeAdaptiveSheetSizing()
    }
    .sheet(isPresented: $showsClientUpdate) {
      NativeClientUpdateSheet(currentLanguage: currentLanguage)
    }
    .sheet(
      isPresented: $showsServerUpdate,
      onDismiss: { Task { await loadServerUpdateStatus() } }
    ) {
      NativeServerUpdateSheet(session: session)
        .nativeAdaptiveSheetSizing()
    }
    .alert(t("清理本地缓存"), isPresented: $showsClearCacheConfirm) {
      Button(t("清理"), role: .destructive) {
        NativeMediaArtworkCache.shared.clearSession(session)
        NativePageDataCache.shared.clearAll()
        NativeMediaLibraryStatusStore.shared.clearAll()
        PluginWebViewPool.shared.resetForSessionChange()
        Task { await PluginRemoteDiskCache.shared.clearAll() }
        cacheBytes = 0
        cacheClearedNotice = true
      }
      Button(t("取消"), role: .cancel) {}
    } message: {
      Text(t("将清空本机已缓存的海报图片与页面快照，不会影响服务器数据。"))
    }
    .alert(t("退出登录"), isPresented: $showsLogoutConfirm) {
      Button(t("退出登录"), role: .destructive) { onLogout() }
      Button(t("取消"), role: .cancel) {}
    } message: {
      Text(t("退出后需要重新输入账号密码或凭据登录当前 MoviePilot 服务。"))
    }
    .task(id: snapshot.scope) {
      petStore.refresh()
      await loadOverview(forceRefresh: false)
      await loadServerUpdateStatus(resetBeforeLoad: true)
    }
    .onChange(of: scenePhase) { phase in
      if phase == .active {
        petStore.refresh()
        Task { await loadServerUpdateStatus() }
      }
    }
    .onAppear {
      Task {
        let artworkBytes = await NativeMediaArtworkCache.shared.diskCacheSizeBytes(for: session)
        let pluginBytes = await PluginRemoteDiskCache.shared.diskUsageBytes()
        cacheBytes = artworkBytes + pluginBytes
      }
    }
  }

  // MARK: - 1. 分组一：媒体链路

  /// 概览加载期间预留与 `storageTelemetryCard` 完全等高（~96pt）的存储卡片占位骨架，防止设置页首帧下沉跳动。
  private var storageTelemetrySkeletonCard: some View {
    let host = session.instance.address.url.host ?? session.instance.address.url.absoluteString
    return CinematicPanel(padding: 16) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Circle()
            .fill(NativeTheme.success)
            .frame(width: 7, height: 7)
          Text(host)
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 8)
          NativeSkeletonBlock(width: 108, height: 13, cornerRadius: 5)
        }
        NativeSkeletonBlock(height: 8, cornerRadius: 4)
        HStack {
          NativeSkeletonBlock(width: 76, height: 12, cornerRadius: 5)
          Spacer()
          NativeSkeletonBlock(width: 86, height: 12, cornerRadius: 5)
        }
      }
      .frame(minHeight: 64)
    }
    .nativeSkeletonShimmer()
  }

  private func storageTelemetryCard(_ storage: NativeSettingsStorageBrief) -> some View {
    let host = session.instance.address.url.host ?? session.instance.address.url.absoluteString
    let ratio = storage.usedRatio
    let percentText = "\(Int((ratio * 100).rounded()))%"
    let freeBytes = max(storage.total - storage.used, 0)
    return CinematicPanel(padding: 16) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Circle()
            .fill(NativeTheme.success)
            .frame(width: 7, height: 7)
          Text(host)
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 8)
          Text("\(Self.formatBytes(storage.used)) / \(Self.formatBytes(storage.total))")
            .font(.footnote.monospacedDigit().weight(.medium))
            .foregroundStyle(.primary.opacity(0.88))
        }
        GeometryReader { bar in
          let w = max(bar.size.width, 1)
          let usedW = max(w * min(max(ratio, 0.04), 1.0), 8)
          ZStack(alignment: .leading) {
            Capsule().fill(NativeTheme.chipFill)
            Capsule()
              .fill(
                LinearGradient(
                  colors: [appearance.accentColor, NativeTheme.pink],
                  startPoint: .leading, endPoint: .trailing)
              )
              .frame(width: usedW)
          }
        }
        .frame(height: 8)
        HStack {
          HStack(spacing: 5) {
            Circle().fill(appearance.accentColor).frame(width: 6.5, height: 6.5)
            Text("\(t("已用")) \(percentText)")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Spacer()
          Text("\(t("可用")) \(Self.formatBytes(freeBytes))")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  /// 第二行状态卡：用户管理与渠道授权。
  private var adminTopStatusGrid: some View {
    HStack(spacing: 12) {
      compactStatusCard(
        title: t("用户管理"),
        statusText: userCount.map { "\($0) \(t("位成员"))" } ?? t("权限角色"),
        symbol: "person.2",
        statusTint: NativeTheme.brand,
        id: "native-workspace-users"
      ) { onNavigate(.users) }

      compactStatusCard(
        title: t("渠道授权"),
        statusText: pendingAuthCount > 0
          ? "\(pendingAuthCount) \(t("待审批"))" : "\(t("已授")) \(approvedAuthCount)",
        symbol: "person.badge.key",
        statusTint: pendingAuthCount > 0 ? NativeTheme.warning : NativeTheme.success,
        id: "native-workspace-channel-auth"
      ) { onNavigate(.channelAuth) }
    }
  }

  private func compactStatusCard(
    title: String,
    statusText: String,
    symbol: String,
    statusTint: Color,
    id: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      CinematicPanel(padding: 14) {
        VStack(alignment: .leading, spacing: 12) {
          Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 26, height: 26, alignment: .leading)
          VStack(alignment: .leading, spacing: 4) {
            Text(title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
            HStack(spacing: 4) {
              Circle().fill(statusTint).frame(width: 5.5, height: 5.5)
              Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  /// 非超级管理员顶部展示渠道授权绑定入口（媒体服务器账号绑定已统一收纳于「播放偏好」中）。
  private var memberAccountBindingSection: some View {
    settingsGroup(t("账号与绑定")) {
      navRow(
        title: t("渠道授权与绑定"), subtitle: t("生成 5 分钟渠道关联绑定码"),
        symbol: "person.badge.key",
        id: "native-workspace-channel-auth"
      ) { onNavigate(.channelAuth) }
    }
  }

  // MARK: - 2. 分组一：基础

  private var coreWorkflowSection: some View {
    let unit = t("个")
    let countFmt: (Int) -> String = { count in
      unit.isEmpty ? "\(count)" : "\(count) \(unit)"
    }
    return settingsGroup(t("基础"), footer: t("底层代理、并发与高级系统参数请在 Web 管理台配置。")) {
      navRow(
        title: t("媒体服务器"), subtitle: mediaServerCount.map { t("%d 个", $0) } ?? t("新增与管理"),
        symbol: "server.rack",
        id: "native-settings-mediaservers"
      ) { onNavigate(.mediaServersManage) }
      settingsRowDivider
      navRow(
        title: t("播放偏好"), subtitle: playbackSummaryText, symbol: "play.rectangle",
        id: "native-settings-playback"
      ) { onNavigate(.playbackSettings) }
    }
  }

  private var memberPlaybackSection: some View {
    settingsGroup(t("播放")) {
      navRow(
        title: t("播放偏好"), subtitle: playbackSummaryText, symbol: "play.rectangle",
        id: "native-settings-playback"
      ) { onNavigate(.playbackSettings) }
    }
  }

  private var playbackSummaryText: String {
    let fill = playbackAspectFill ? t("铺满") : t("自适应")
    let rate = playbackDefaultRate == 1.0 ? "1.0x" : String(format: "%.2gx", playbackDefaultRate)
    return "\(fill) · \(rate)"
  }

  /// 仅在管理员会话下静默读取服务端更新状态，切换会话时清空旧值；失败或旧服务端 404 时保留入口可点击查看原因。
  private func loadServerUpdateStatus(resetBeforeLoad: Bool = false) async {
    guard snapshot.user.isSuperuser else {
      serverUpdateStatus = nil
      return
    }
    if resetBeforeLoad {
      serverUpdateStatus = nil
    }
    do {
      serverUpdateStatus = try await NativeSystemUpdateAPI.status(session: session)
    } catch is CancellationError {
      return
    } catch {
      return
    }
  }

  // MARK: - 2. 分组二：消息通知

  private var notificationsSection: some View {
    settingsGroup(t("消息通知")) {
      navRow(
        title: t("本机推送通知"), subtitle: t("APNs 提醒"), symbol: "bell.and.waves.left.and.right",
        id: "native-settings-hub-push"
      ) { showsNotificationSettings = true }
      if snapshot.user.isSuperuser {
        settingsRowDivider
        navRow(
          title: t("服务端通知渠道"), subtitle: t("连接、通知与交互"), symbol: "bell.badge",
          id: "native-settings-hub-notifications"
        ) { onNavigate(.systemModule(.notifications)) }
      }
    }
  }

  /// 管理员可管理服务端模型，普通用户仅查看本机悬浮开关的状态。
  private var assistantSummaryText: String {
    if snapshot.user.isSuperuser {
      return t("悬浮开关、模型与音频")
    }
    return showFloatingAssistant ? t("悬浮助手已开启") : t("悬浮助手已关闭")
  }

  // MARK: - 3. 分组三：通用偏好

  private var preferencesSection: some View {
    settingsGroup(t("通用偏好")) {
      navRow(
        title: t("播放偏好"), subtitle: playbackSummaryText, symbol: "play.rectangle",
        id: "native-settings-playback"
      ) { onNavigate(.playbackSettings) }
      settingsRowDivider
      navRow(
        title: t("主题与外观"), subtitle: appearance.summaryText(language: currentLanguage),
        symbol: "paintpalette",
        id: "native-settings-hub-appearance"
      ) { onNavigate(.appearance) }
      if snapshot.user.isSuperuser || petStore.canShowFloatingAssistant {
        settingsRowDivider
        navRow(
          title: t("智能助手"),
          subtitle: assistantSummaryText,
          symbol: "text.bubble",
          id: "native-settings-hub-assistant"
        ) { onNavigate(.assistantSettings) }
      }
      settingsRowDivider
      navRow(
        title: t("桌面小组件"), subtitle: t("实例与刷新"), symbol: "rectangle.3.group",
        id: "native-settings-hub-widgets"
      ) { showsWidgetSettings = true }
      settingsRowDivider
      Menu {
        ForEach(AppLanguage.allCases, id: \.rawValue) { lang in
          Button {
            onSelectLanguage(lang)
          } label: {
            if currentLanguage == lang {
              Label(lang.title, systemImage: "checkmark")
            } else {
              Text(lang.title)
            }
          }
        }
      } label: {
        HStack(spacing: 14) {
          iconBadge("globe")
          Text(t("界面语言"))
            .font(.body)
            .foregroundStyle(.primary)
          Spacer(minLength: 8)
          Text(currentLanguage.title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Image(systemName: "chevron.up.chevron.down")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary.opacity(0.65))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("native-v2-language")
    }
  }

  // MARK: - 4. 分组四：系统维护

  private var systemMaintenanceSection: some View {
    settingsGroup(t("系统维护")) {
      if snapshot.user.isSuperuser {
        navRow(
          title: t("高级设置"), subtitle: t("网络、更新与系统参数"), symbol: "slider.horizontal.3",
          id: "native-workspace-settings"
        ) { onNavigate(.settings) }
        settingsRowDivider
        navRow(
          title: t("服务器更新"),
          subtitle: serverUpdateStatus?.entrySummary(
            resourceSearchEnabled: false, language: currentLanguage
          ) ?? t("检查服务端版本与更新"),
          symbol: "arrow.clockwise.circle",
          id: "native-settings-hub-server-update"
        ) { showsServerUpdate = true }
        settingsRowDivider
      }
      navRow(
        title: t("客户端更新"), subtitle: NativeClientUpdateSheet.installedVersion,
        symbol: "arrow.down.app", id: "native-settings-client-update"
      ) { showsClientUpdate = true }
      settingsRowDivider
      navRow(
        title: t("本地缓存清理"),
        subtitle: cacheClearedNotice ? t("已清理") : Self.formatBytes(Double(cacheBytes)),
        symbol: "internaldrive",
        id: "native-settings-clear-cache"
      ) { showsClearCacheConfirm = true }
    }
  }

  // MARK: - 5. 分组五：账号安全

  /// 账号身份、授权与实例切换入口按当前用户权限与系统能力展示。
  private var accountSecuritySection: some View {
    let host = session.instance.address.url.host ?? session.instance.address.url.absoluteString
    return settingsGroup(t("账号安全")) {
      if NativePasskeyAuthenticator.isAvailable {
        navRow(
          title: t("通行密钥"), subtitle: t("管理当前账号的登录密钥"), symbol: "key",
          id: "native-settings-passkeys"
        ) { showsPasskeySettings = true }
        settingsRowDivider
      }
      if snapshot.user.isSuperuser {
        navRow(
          title: t("GitHub 授权"), symbol: "person.badge.key",
          id: "native-github-authorization"
        ) { showsGitHubAuthorization = true }
        settingsRowDivider
      }
      navRow(
        title: t("切换服务"), subtitle: host, symbol: "arrow.left.arrow.right.circle",
        id: "native-v2-switch"
      ) { onSwitchServer() }
      settingsRowDivider
      Button {
        showsLogoutConfirm = true
      } label: {
        HStack(spacing: 14) {
          iconBadge("rectangle.portrait.and.arrow.right", foreground: NativeTheme.danger)
          Text(t("退出登录"))
            .font(.body.weight(.medium))
            .foregroundStyle(NativeTheme.danger)
          Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("native-v2-logout")
    }
  }

  /// 设置页底部展示当前原生 App 版本号（兼容 iPhone / iPad / iPhone Duo 三端居中留白）。
  private var appVersionFooter: some View {
    let shortVersion =
      (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let buildNumber =
      (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let versionText: String = {
      guard !shortVersion.isEmpty else { return "MoviePilot" }
      if !buildNumber.isEmpty && buildNumber != shortVersion {
        return "MoviePilot v\(shortVersion) (\(buildNumber))"
      }
      return "MoviePilot v\(shortVersion)"
    }()
    return Text(versionText)
      .font(.footnote.monospacedDigit())
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .center)
      .padding(.top, 4)
      .accessibilityIdentifier("native-settings-app-version")
  }

  // MARK: - 原生舒朗分组列表基础组件

  private func settingsGroup<Content: View>(
    _ title: String,
    footer: String? = nil,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) { content() }
      }
      if let footer, !footer.isEmpty {
        Text(footer)
          .font(.caption)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.top, 2)
      }
    }
  }

  private var settingsRowDivider: some View {
    Divider()
      .overlay(NativeTheme.divider)
      .padding(.leading, 54)
  }

  private func iconBadge(_ symbol: String, foreground: Color = .primary) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 18, weight: .medium))
      .foregroundStyle(foreground)
      .frame(width: 24, height: 24)
  }

  /// 在同一设置行展示标题和可选状态，右侧进入详情。
  private func navRow(
    title: String,
    subtitle: String? = nil,
    symbol: String,
    id: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 14) {
        iconBadge(symbol)
        Text(title)
          .font(.body)
          .foregroundStyle(.primary)
          .lineLimit(1)
          .layoutPriority(1)
        Spacer(minLength: 8)
        if let subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
        }
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.secondary.opacity(0.55))
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .frame(minHeight: 56)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  // MARK: - 概览数据加载

  private func loadOverview(forceRefresh: Bool = false) async {
    let artworkBytes = await NativeMediaArtworkCache.shared.diskCacheSizeBytes(for: session)
    let pluginBytes = await PluginRemoteDiskCache.shared.diskUsageBytes()
    cacheBytes = artworkBytes + pluginBytes
    guard snapshot.user.isSuperuser else {
      isOverviewLoading = false
      return
    }
    let cacheKey = "settingsHub|overview.v2"
    if !forceRefresh,
      let cached: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        cacheKey, session: session)
    {
      storage = cached.storage
      userCount = cached.userCount
      pendingAuthCount = cached.pendingAuthCount
      approvedAuthCount = cached.approvedAuthCount
      mediaServerCount = cached.mediaServerCount
      return
    }
    if storage == nil {
      isOverviewLoading = true
    }
    defer { isOverviewLoading = false }
    async let storageTask: NativeSettingsStorageBrief? = {
      guard let ep = try? APIEndpoint(path: ["dashboard", "storage"]) else { return nil }
      return try? await session.request(
        ep, as: NativeSettingsStorageBrief.self, requiring: .init(category: .admin)
      ).value
    }()
    async let usersTask: [NativeSettingsIDBrief]? = {
      guard let ep = try? APIEndpoint(path: ["user"], trailingSlash: true) else { return nil }
      return try? await session.request(
        ep, as: [NativeSettingsIDBrief].self, requiring: .init(category: .admin)
      ).value
    }()
    async let authTask: NativeChannelAuthListData? = {
      guard let ep = try? APIEndpoint(path: ["authorization"], trailingSlash: true) else {
        return nil
      }
      return try? await session.request(
        ep, as: NativeChannelAuthListData.self, requiring: .init(category: .admin)
      ).value
    }()
    async let msTask: [NativeMediaServerConf]? = {
      guard let ep = try? APIEndpoint(path: ["system", "setting", "MediaServers"]) else {
        return nil
      }
      return try? await session.request(
        ep, as: NativeSettingBox<[NativeMediaServerConf]>.self, requiring: .init(category: .admin)
      ).value.value
    }()

    let (s, users, auth, mss) = await (storageTask, usersTask, authTask, msTask)
    guard !Task.isCancelled else { return }
    if let s, s.total > 0 { storage = s }
    if let users { userCount = users.count }
    if let auth {
      pendingAuthCount = auth.members.filter { $0.status == "pending" }.count
      approvedAuthCount = auth.members.filter { $0.status == "approved" }.count
    }
    if let mss { mediaServerCount = mss.count }

    NativePageDataCache.shared.set(
      NativeSettingsHubOverviewCache(
        storage: storage, userCount: userCount,
        pendingAuthCount: pendingAuthCount, approvedAuthCount: approvedAuthCount,
        mediaServerCount: mediaServerCount),
      for: cacheKey, session: session)
  }

  static func formatBytes(_ bytes: Double) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .binary
    formatter.allowedUnits = [.useGB, .useTB, .useMB, .useKB]
    return formatter.string(fromByteCount: Int64(max(0, bytes)))
  }
}

/// 原生客户端更新弹窗，检查公开 iOS 发行版并打开浏览器中的发行页。
@MainActor
private struct NativeClientUpdateSheet: View {
  let currentLanguage: AppLanguage
  @Environment(\.dismiss) private var dismiss
  @State private var release: ClientRelease?
  @State private var isChecking = true
  @State private var failed = false
  @State private var checkRevision = 0

  /// 从当前安装包读取版本，无需连接所登录的服务器。
  static var installedVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  }

  /// 沿用设置中心的 Cinematic 全局渐变、分组和右侧行值。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        Form {
          CinematicFormSection {
            CinematicFormRow {
              Text(t("当前版本"))
              Spacer()
              Text(Self.installedVersion.isEmpty ? "—" : "v\(Self.installedVersion)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            CinematicFormDivider()
            CinematicFormRow {
              Text(t("检查更新"))
              Spacer()
              if isChecking {
                ProgressView().accessibilityLabel(t("正在检查更新…"))
              } else {
                Button(t("重新检查")) { checkRevision += 1 }
              }
            }
            if let status {
              CinematicFormDivider()
              CinematicFormRow { Text(status).foregroundStyle(.secondary) }
            }
          }
          CinematicFormSection(footer: t("GitHub 提供未签名 IPA，安装前需使用适用的证书与描述文件签名。")) {
            CinematicFormRow(symbol: "arrow.up.right.square") {
              Link(t("查看官方发布"), destination: release?.page ?? ClientRelease.releasesPage)
                .accessibilityIdentifier("native-client-update-release-link")
            }
          }
        }
        .scrollContentBackground(.hidden)
      }
      .navigationTitle(t("客户端更新"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button(t("完成")) { dismiss() }.tint(.primary)
        }
      }
      .task(id: checkRevision) { await check() }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  /// 在当前语种展示检查结果，获取失败时保留固定的官方发布入口。
  private var status: String? {
    if failed || Self.installedVersion.isEmpty {
      return t("暂时无法检查客户端更新")
    }
    guard let release else { return nil }
    if release.isNewer(than: Self.installedVersion) {
      return String(format: t("发现新版 v%@"), release.version)
    }
    return t("当前版本已是最新")
  }

  /// 每次主动重试都重新读取发布信息，关闭弹窗后丢弃取消的响应。
  private func check() async {
    isChecking = true
    failed = false
    release = nil
    defer { isChecking = false }
    do {
      let latest = try await ClientRelease.latest()
      try Task.checkCancellation()
      release = latest
    } catch {
      if !Task.isCancelled { failed = true }
    }
  }

  /// 使用入口传入的当前实例语言翻译本机固定文案。
  private func t(_ key: String) -> String {
    L10n.text(key, language: currentLanguage)
  }
}

// MARK: - 1. 渠道授权页（五.1 对标 Web 渠道授权审批 + 普通用户绑定码）

@MainActor
struct NativeChannelAuthorizationPage: View {
  private enum Filter: String, CaseIterable, Identifiable {
    case pending = "待审批"
    case approved = "已授权"
    case disabled = "已停用"
    var id: String { rawValue }
  }

  let session: NativeSession
  let isSuperuser: Bool

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var members: [NativeChannelMember] = []
  @State private var channels: [NativeAuthChannel] = []
  @State private var filter: Filter = .pending
  @State private var isLoading = false
  @State private var bindingCode: String?
  @State private var bindingExpiresAt: Double?
  @State private var isGeneratingCode = false
  @State private var showsCreateSheet = false
  @State private var editingMember: NativeChannelMember?
  @State private var pendingDeleteMember: NativeChannelMember?
  @State private var isBatchMode = false
  @State private var selectedMemberIDs: Set<String> = []
  @State private var isBatchRunning = false
  @State private var pendingBatchAction: String?
  @State private var feedback: (isError: Bool, text: String)?

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let feedback {
            CinematicPanel(padding: 11) {
              HStack(spacing: 8) {
                Image(
                  systemName: feedback.isError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback.text).font(.caption.weight(.medium))
                Spacer()
              }
            }
          }

          // 当前用户渠道绑定码卡片（所有登录用户可用）
          bindingCodeSection

          if isSuperuser {
            adminMembersSection
          }
        }
        .frame(maxWidth: 740, alignment: .leading)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { if isSuperuser { await loadAuthorizations() } }
      .modifier(NativeSoftTopScrollEdge())
    }
    .navigationTitle("渠道授权")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      if isSuperuser {
        ToolbarItem(placement: .topBarTrailing) {
          HStack(spacing: 14) {
            if !members.isEmpty {
              Button(isBatchMode ? "完成" : "批量") {
                isBatchMode.toggle()
                if !isBatchMode { selectedMemberIDs.removeAll() }
              }
              .font(.subheadline.weight(.medium))
              .tint(.primary)
              .accessibilityIdentifier("native-auth-batch-toggle")
            }
            Button {
              showsCreateSheet = true
            } label: {
              Image(systemName: "plus")
            }
            .tint(.primary)
            .disabled(channels.isEmpty)
            .accessibilityLabel("新增渠道授权")
            .accessibilityIdentifier("native-auth-add")
          }
        }
      }
    }
    .sheet(isPresented: $showsCreateSheet) {
      NativeChannelAuthCreateSheet(session: session, channels: channels) { msg in
        feedback = (false, msg)
        Task { await loadAuthorizations() }
      }
    }
    .sheet(item: $editingMember) { member in
      NativeChannelAuthEditSheet(
        session: session,
        member: member,
        onSaved: { msg in
          feedback = (false, msg)
          Task { await loadAuthorizations() }
        },
        onDeleted: { msg in
          feedback = (false, msg)
          Task { await loadAuthorizations() }
        }
      )
    }
    .alert(
      pendingDeleteMember?.status == "approved" ? "再次确认删除已授权成员" : "删除授权记录",
      isPresented: Binding(
        get: { pendingDeleteMember != nil },
        set: { if !$0 { pendingDeleteMember = nil } })
    ) {
      Button("确认删除", role: .destructive) {
        if let target = pendingDeleteMember {
          Task { await deleteMember(target) }
        }
      }
      Button("取消", role: .cancel) {}
    } message: {
      if let target = pendingDeleteMember {
        if target.status == "approved" {
          Text(
            "「\(target.displayName.isEmpty ? target.senderID : target.displayName)」当前处于已授权状态。删除后该成员将立即失去渠道交互权限，历史业务记录保留。确认删除吗？"
          )
        } else {
          Text(
            "确认永久删除「\(target.displayName.isEmpty ? target.senderID : target.displayName)」的申请或授权记录吗？"
          )
        }
      }
    }
    .alert(
      batchConfirmTitle,
      isPresented: Binding(
        get: { pendingBatchAction != nil },
        set: { if !$0 { pendingBatchAction = nil } })
    ) {
      Button("确认执行", role: pendingBatchAction == "delete" ? .destructive : nil) {
        if let action = pendingBatchAction {
          Task { await executeBatchAction(action) }
        }
      }
      Button("取消", role: .cancel) {}
    } message: {
      Text(batchConfirmMessage)
    }
    .task {
      if isSuperuser { await loadAuthorizations() }
    }
  }

  private var selectedBatchMembers: [NativeChannelMember] {
    filteredMembers.filter { selectedMemberIDs.contains($0.id) }
  }

  private var batchConfirmTitle: String {
    switch pendingBatchAction {
    case "approve": return "批量批准授权"
    case "reject": return "批量拒绝申请"
    case "disable": return "批量停用成员"
    case "delete":
      let hasApproved = selectedBatchMembers.contains { $0.status == "approved" }
      return hasApproved ? "再次确认批量删除（含已授权成员）" : "批量删除授权记录"
    default: return "确认批量操作"
    }
  }

  private var batchConfirmMessage: String {
    let count = selectedBatchMembers.count
    switch pendingBatchAction {
    case "approve":
      return "确认批量批准所选 \(count) 位成员为普通成员角色吗？"
    case "reject":
      return "确认批量拒绝所选 \(count) 条申请吗？"
    case "disable":
      return "确认批量停用所选 \(count) 位成员的渠道交互权限吗？"
    case "delete":
      let approvedCount = selectedBatchMembers.filter { $0.status == "approved" }.count
      if approvedCount > 0 {
        return "所选 \(count) 条记录中包含 \(approvedCount) 位已授权成员，删除后将立即撤销其权限，确认继续吗？"
      }
      return "确认永久删除所选 \(count) 条授权记录吗？"
    default:
      return ""
    }
  }

  private var bindingCodeSection: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("绑定个人消息渠道")
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
      CinematicPanel(padding: 15) {
        VStack(alignment: .leading, spacing: 10) {
          Text("在 Telegram、企业微信等机器人私聊中发送完整绑定指令，将渠道身份与当前 MoviePilot 账号安全关联（请勿发至群聊，5 分钟内有效）。")
            .font(.caption)
            .foregroundStyle(.secondary)
          if let code = bindingCode {
            let command = ChannelSettingsHelper.bindingCommand(code: code)
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 3) {
                Text(command)
                  .font(.subheadline.monospaced().weight(.bold))
                  .foregroundStyle(appearance.accentColor)
                  .textSelection(.enabled)
                if let expiresAt = bindingExpiresAt {
                  let remaining = max(0, Int((expiresAt - Date().timeIntervalSince1970).rounded()))
                  Text(remaining > 0 ? "约 \(remaining) 秒后过期" : "绑定码已过期，请重新生成")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
              }
              Spacer()
              Button {
                UIPasteboard.general.string = command
                feedback = (false, "已复制绑定指令「\(command)」，5 分钟内有效。")
              } label: {
                Label("复制指令", systemImage: "doc.on.doc")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 6)
                  .background(appearance.accentColor, in: Capsule())
              }
              .buttonStyle(.plain)
            }
            .padding(11)
            .background(
              NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
          Button {
            Task { await generateBindingCode() }
          } label: {
            HStack(spacing: 7) {
              if isGeneratingCode {
                ProgressView().controlSize(.small).tint(.white)
              } else {
                Image(systemName: "key.fill").font(.caption.weight(.semibold))
              }
              Text(bindingCode == nil ? "生成 5 分钟绑定码" : "重新生成绑定码")
                .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(appearance.accentColor, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(isGeneratingCode)
        }
      }
    }
  }

  private var filteredMembers: [NativeChannelMember] {
    members.filter { m in
      switch filter {
      case .pending: m.status == "pending"
      case .approved: m.status == "approved"
      case .disabled: m.status == "disabled" || m.status == "rejected"
      }
    }
  }

  private var adminMembersSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        ForEach(Filter.allCases) { option in
          let count = members.filter { m in
            switch option {
            case .pending: m.status == "pending"
            case .approved: m.status == "approved"
            case .disabled: m.status == "disabled" || m.status == "rejected"
            }
          }.count
          Button {
            filter = option
            selectedMemberIDs.removeAll()
          } label: {
            NativeAdaptivePill(
              count > 0 ? "\(option.rawValue) \(count)" : option.rawValue,
              isSelected: filter == option
            )
          }
          .buttonStyle(.plain)
        }
        Spacer()
      }

      if isBatchMode && !filteredMembers.isEmpty {
        CinematicPanel(padding: 12) {
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text("已选 \(selectedBatchMembers.count) / \(filteredMembers.count) 项")
                .font(.caption.weight(.semibold))
              Spacer()
              Button(
                selectedBatchMembers.count == filteredMembers.count ? "取消全选" : "全选当前"
              ) {
                if selectedBatchMembers.count == filteredMembers.count {
                  selectedMemberIDs.removeAll()
                } else {
                  selectedMemberIDs = Set(filteredMembers.map(\.id))
                }
              }
              .font(.caption.weight(.semibold))
              .foregroundStyle(appearance.accentColor)
              .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
              batchButton("批准", action: "approve", tint: NativeTheme.success)
              batchButton("拒绝", action: "reject", tint: NativeTheme.warning)
              batchButton("停用", action: "disable", tint: .secondary)
              batchButton("删除", action: "delete", tint: NativeTheme.danger)
            }
          }
        }
      }

      if isLoading && members.isEmpty {
        NativeCardListSkeletonView(count: 4, style: .groupedIconList)
          .transition(.opacity)
      } else if filteredMembers.isEmpty {
        CinematicPanel(padding: 16) {
          Text("当前分类下暂无渠道授权成员")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 68)
        }
      } else {
        CinematicPanel(padding: 0) {
          VStack(spacing: 0) {
            ForEach(Array(filteredMembers.enumerated()), id: \.element.id) { idx, member in
              if idx > 0 { CinematicFormDivider() }
              let isSelected = selectedMemberIDs.contains(member.id)
              Button {
                if isBatchMode {
                  if isSelected {
                    selectedMemberIDs.remove(member.id)
                  } else {
                    selectedMemberIDs.insert(member.id)
                  }
                } else {
                  editingMember = member
                }
              } label: {
                HStack(spacing: 13) {
                  if isBatchMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                      .font(.system(size: 20, weight: .medium))
                      .foregroundStyle(
                        isSelected ? appearance.accentColor : Color.secondary.opacity(0.5))
                  }
                  NativeBrandIcon(
                    kind: .notification, type: member.channel, size: 38, cornerRadius: 10)
                  VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                      Text(member.displayName.isEmpty ? member.senderID : member.displayName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                      NativeAdaptiveBadge(
                        member.role == "admin" ? "管理员" : "普通成员",
                        tint: member.role == "admin" ? NativeTheme.brand : NativeTheme.info)
                    }
                    Text("\(member.source) · \(member.senderID)")
                      .font(.caption.monospaced())
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                    let visibleScopes = member.scopes.filter { $0 != "search" }
                    if !visibleScopes.isEmpty {
                      Text(visibleScopes.map(Self.scopeTitle).joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(NativeTheme.brand)
                    }
                  }
                  Spacer()
                  if !isBatchMode {
                    Image(systemName: "chevron.right")
                      .font(.footnote.weight(.semibold))
                      .foregroundStyle(.secondary.opacity(0.55))
                  }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .contextMenu {
                Button(role: .destructive) {
                  pendingDeleteMember = member
                } label: {
                  Label("删除记录", systemImage: "trash")
                }
              }
            }
          }
        }
      }
    }
  }

  private func batchButton(_ title: String, action: String, tint: Color) -> some View {
    Button {
      pendingBatchAction = action
    } label: {
      Text(title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(isBatchRunning || selectedBatchMembers.isEmpty)
  }

  private func deleteMember(_ member: NativeChannelMember) async {
    let payload = ChannelMemberDeletePayload(
      expectedUpdatedAt: member.updatedAt,
      confirmApproved: member.status == "approved"
    )
    do {
      let body = try JSONEncoder().encode(payload)
      let ep = try APIEndpoint(path: ["authorization", member.id], method: .delete, body: body)
      try await session.perform(ep, requiring: .init(category: .admin))
      feedback = (false, "已删除渠道授权记录。")
      await loadAuthorizations()
    } catch {
      if (error as? APIError) == .httpStatus(409) {
        feedback = (true, "该成员授权状态已变化，已刷新最新列表。")
        await loadAuthorizations()
      } else {
        feedback = (true, "删除渠道授权记录失败，请稍后重试。")
      }
    }
  }

  private func executeBatchAction(_ action: String) async {
    let targets = selectedBatchMembers
    guard !targets.isEmpty else { return }
    isBatchRunning = true
    defer { isBatchRunning = false }
    let defaultScopes =
      false
      ? ["search", "subscribe", "download"] : ["subscribe", "download"]
    let payload = ChannelMemberBatchPayload(
      action: action,
      members: targets.map {
        ChannelMemberBatchTargetPayload(id: $0.id, expectedUpdatedAt: $0.updatedAt)
      },
      scopes: defaultScopes,
      confirmApproved: action == "delete" && targets.contains { $0.status == "approved" }
    )
    do {
      let body = try JSONEncoder().encode(payload)
      let ep = try APIEndpoint(path: ["authorization", "batch"], method: .post, body: body)
      try await session.perform(ep, requiring: .init(category: .admin))
      selectedMemberIDs.removeAll()
      isBatchMode = false
      feedback = (false, "已完成对 \(targets.count) 条授权记录的批量操作。")
      await loadAuthorizations()
    } catch {
      if (error as? APIError) == .httpStatus(409) {
        feedback = (true, "部分成员状态已在别处变更，批量操作已中止并自动刷新列表。")
        await loadAuthorizations()
      } else {
        feedback = (true, "批量操作失败，请稍后重试。")
      }
    }
  }

  private func loadAuthorizations() async {
    isLoading = true
    defer { isLoading = false }
    do {
      let ep = try APIEndpoint(path: ["authorization"], trailingSlash: true)
      let data = try await session.request(
        ep, as: NativeChannelAuthListData.self, requiring: .init(category: .admin)
      ).value
      members = data.members
      channels = data.channels
      if filter == .pending && !members.contains(where: { $0.status == "pending" }) {
        filter = .approved
      }
    } catch {
      feedback = (true, "读取渠道授权列表失败。")
    }
  }

  private func generateBindingCode() async {
    isGeneratingCode = true
    defer { isGeneratingCode = false }
    do {
      let ep = try APIEndpoint(path: ["authorization", "binding"], method: .post)
      let res = try await session.request(ep, as: NativeBindingCodeData.self).value
      bindingCode = res.code
      bindingExpiresAt = res.expiresAt
    } catch {
      feedback = (true, "生成绑定码失败，请稍后重试。")
    }
  }

  static func scopeTitle(_ scope: String) -> String {
    switch scope {
    case "search": "搜索"
    case "subscribe": "订阅"
    case "download": "下载"
    case "schedule": "定时任务"
    default: scope
    }
  }
}

@MainActor
private struct NativeChannelAuthCreateSheet: View {
  let session: NativeSession
  let channels: [NativeAuthChannel]
  let onSaved: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var notificationID = ""
  @State private var senderID = ""
  @State private var displayName = ""
  @State private var role = "member"
  @State private var scopes: Set<String> = ["search", "subscribe", "download"]
  @State private var isSubmitting = false
  @State private var errorMsg: String?

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMsg {
              CinematicPanel(padding: 11) {
                Label(errorMsg, systemImage: "exclamationmark.triangle.fill")
                  .font(.caption)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            if !channels.isEmpty {
              VStack(alignment: .leading, spacing: 10) {
                Text("选择通知渠道")
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 6)
                NativeBrandOptionGrid(
                  kind: .notification,
                  items: channels.map {
                    NativeBrandChoiceItem(
                      id: $0.id, title: $0.name, subtitle: $0.type, iconType: $0.type)
                  },
                  selection: $notificationID,
                  columns: channels.count <= 2 ? 2 : 3
                )
              }
            }
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                inlineInputRow("发送者 ID", placeholder: "Telegram/企微用户 ID", text: $senderID)
                CinematicFormDivider()
                inlineInputRow("显示昵称", placeholder: "便于核对的昵称", text: $displayName)
                CinematicFormDivider()
                HStack {
                  Text("授权角色").font(.body)
                  Spacer()
                  Picker("角色", selection: $role) {
                    Text("普通成员").tag("member")
                    Text("管理员").tag("admin")
                  }
                  .pickerStyle(.segmented)
                  .frame(width: 176)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
              }
            }

            if role != "admin" {
              let editableScopes = ["subscribe", "download", "schedule"]
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  ForEach(Array(editableScopes.enumerated()), id: \.element) { idx, scope in
                    if idx > 0 { CinematicFormDivider() }
                    Toggle(
                      NativeChannelAuthorizationPage.scopeTitle(scope),
                      isOn: Binding(
                        get: { scopes.contains(scope) },
                        set: { if $0 { scopes.insert(scope) } else { scopes.remove(scope) } }
                      )
                    )
                    .font(.subheadline)
                    .tint(appearance.accentColor)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                  }
                }
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
      }
      .navigationTitle("新增渠道授权")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("授权") { Task { await submit() } }
            .fontWeight(.semibold)
            .tint(.primary)
            .disabled(
              isSubmitting || notificationID.isEmpty
                || senderID.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .onAppear {
        if notificationID.isEmpty, let first = channels.first { notificationID = first.id }
      }
    }
    .nativeGlassSheet()
  }

  private func inlineInputRow(_ label: String, placeholder: String, text: Binding<String>)
    -> some View
  {
    HStack(spacing: 12) {
      Text(label).font(.subheadline).frame(width: 84, alignment: .leading)
      TextField(placeholder, text: text)
        .font(.subheadline)
        .multilineTextAlignment(.trailing)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }
    .padding(.horizontal, 15).padding(.vertical, 11)
  }

  private func submit() async {
    isSubmitting = true
    errorMsg = nil
    defer { isSubmitting = false }
    let effectiveScopes =
      role == "admin" ? ["search", "subscribe", "download", "schedule"] : Array(scopes).sorted()
    let payload: [String: JSONValue] = [
      "notification_id": .string(notificationID),
      "sender_id": .string(senderID.trimmingCharacters(in: .whitespacesAndNewlines)),
      "display_name": .string(displayName.trimmingCharacters(in: .whitespacesAndNewlines)),
      "status": .string("approved"),
      "role": .string(role),
      "scopes": .array(effectiveScopes.map(JSONValue.string)),
    ]
    do {
      let body = try JSONEncoder().encode(payload)
      let ep = try APIEndpoint(
        path: ["authorization"], method: .post, body: body, trailingSlash: true)
      try await session.perform(ep, requiring: .init(category: .admin))
      onSaved("已添加渠道授权。")
      dismiss()
    } catch {
      errorMsg = "添加渠道授权失败，请检查发送者 ID。"
    }
  }
}

@MainActor
private struct NativeChannelAuthEditSheet: View {
  let session: NativeSession
  let member: NativeChannelMember
  let onSaved: (String) -> Void
  let onDeleted: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var status: String
  @State private var role: String
  @State private var scopes: Set<String>
  @State private var isSubmitting = false
  @State private var showsAdminConfirm = false
  @State private var showsDeleteConfirm = false
  @State private var errorMsg: String?

  init(
    session: NativeSession,
    member: NativeChannelMember,
    onSaved: @escaping (String) -> Void,
    onDeleted: @escaping (String) -> Void
  ) {
    self.session = session
    self.member = member
    self.onSaved = onSaved
    self.onDeleted = onDeleted
    _status = State(initialValue: member.status == "pending" ? "approved" : member.status)
    _role = State(initialValue: member.role)
    _scopes = State(initialValue: Set(member.scopes))
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let errorMsg {
              CinematicPanel(padding: 11) {
                Label(errorMsg, systemImage: "exclamationmark.triangle.fill")
                  .font(.caption)
                  .foregroundStyle(NativeTheme.danger)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                infoRow("成员昵称", value: member.displayName.isEmpty ? "-" : member.displayName)
                CinematicFormDivider()
                infoRow("通知渠道", value: member.source)
                CinematicFormDivider()
                infoRow("发送者 ID", value: member.senderID)
                if let linked = member.linkedUsername, !linked.isEmpty {
                  CinematicFormDivider()
                  infoRow("已绑定账号", value: linked)
                }
              }
            }
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                Menu {
                  Button {
                    status = "approved"
                  } label: {
                    if status == "approved" {
                      Label("批准/启用", systemImage: "checkmark")
                    } else {
                      Text("批准/启用")
                    }
                  }
                  Button {
                    status = "disabled"
                  } label: {
                    if status == "disabled" {
                      Label("停用", systemImage: "checkmark")
                    } else {
                      Text("停用")
                    }
                  }
                  Button {
                    status = "rejected"
                  } label: {
                    if status == "rejected" {
                      Label("拒绝", systemImage: "checkmark")
                    } else {
                      Text("拒绝")
                    }
                  }
                } label: {
                  HStack(spacing: 10) {
                    Text("审批状态").font(.body).foregroundStyle(.primary)
                    Spacer()
                    Text(
                      status == "approved"
                        ? "批准/启用" : (status == "disabled" ? "停用" : "拒绝")
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                      .font(.caption.weight(.medium))
                      .foregroundStyle(.secondary.opacity(0.65))
                  }
                  .padding(.horizontal, 16).padding(.vertical, 13)
                  .frame(minHeight: 52)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                CinematicFormDivider()
                HStack {
                  Text("角色").font(.subheadline)
                  Spacer()
                  Picker("角色", selection: $role) {
                    Text("普通成员").tag("member")
                    Text("管理员").tag("admin")
                  }
                  .pickerStyle(.segmented)
                  .frame(width: 170)
                }
                .padding(.horizontal, 15).padding(.vertical, 10)
              }
            }
            if role != "admin" {
              let editableScopes = ["subscribe", "download", "schedule"]
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  ForEach(Array(editableScopes.enumerated()), id: \.element) { idx, scope in
                    if idx > 0 { CinematicFormDivider() }
                    Toggle(
                      NativeChannelAuthorizationPage.scopeTitle(scope),
                      isOn: Binding(
                        get: { scopes.contains(scope) },
                        set: { if $0 { scopes.insert(scope) } else { scopes.remove(scope) } }
                      )
                    )
                    .font(.subheadline)
                    .tint(appearance.accentColor)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                  }
                }
              }
            }

            Button(role: .destructive) {
              showsDeleteConfirm = true
            } label: {
              Label("删除该授权记录", systemImage: "trash")
                .font(.body.weight(.semibold))
                .foregroundStyle(NativeTheme.danger)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                  NativeTheme.danger.opacity(0.12),
                  in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting)
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 14)
        }
      }
      .navigationTitle("审批与权限")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("保存") {
            if role == "admin" && member.role != "admin" {
              showsAdminConfirm = true
            } else {
              Task { await submit() }
            }
          }
          .fontWeight(.semibold)
          .tint(.primary)
          .disabled(isSubmitting)
        }
      }
      .alert("确认授予管理员权限", isPresented: $showsAdminConfirm) {
        Button("确认授权", role: .destructive) { Task { await submit() } }
        Button("取消", role: .cancel) {}
      } message: {
        Text("授予管理员角色后，该渠道成员将拥有订阅、下载与定时任务的全部权限。")
      }
      .alert(
        member.status == "approved" ? "再次确认删除已授权成员" : "删除授权记录",
        isPresented: $showsDeleteConfirm
      ) {
        Button("确认删除", role: .destructive) { Task { await deleteRecord() } }
        Button("取消", role: .cancel) {}
      } message: {
        Text(
          member.status == "approved"
            ? "该成员当前已授权，删除后将立即撤销渠道交互权限，确认永久删除吗？"
            : "确认永久删除该渠道申请或授权记录吗？"
        )
      }
    }
    .nativeGlassSheet()
  }

  private func infoRow(_ label: String, value: String) -> some View {
    HStack {
      Text(label).font(.subheadline).foregroundStyle(.secondary)
      Spacer()
      Text(value).font(.subheadline.monospaced()).foregroundStyle(.primary).lineLimit(1)
    }
    .padding(.horizontal, 15).padding(.vertical, 11)
  }

  private func submit() async {
    isSubmitting = true
    errorMsg = nil
    defer { isSubmitting = false }
    let effectiveScopes =
      role == "admin" ? ["search", "subscribe", "download", "schedule"] : Array(scopes).sorted()
    let payload: [String: JSONValue] = [
      "status": .string(status),
      "role": .string(role),
      "scopes": .array(effectiveScopes.map(JSONValue.string)),
    ]
    do {
      let body = try JSONEncoder().encode(payload)
      let ep = try APIEndpoint(path: ["authorization", member.id], method: .put, body: body)
      try await session.perform(ep, requiring: .init(category: .admin))
      onSaved("已更新渠道成员授权状态。")
      dismiss()
    } catch {
      errorMsg = "更新授权失败，请稍后重试。"
    }
  }

  private func deleteRecord() async {
    isSubmitting = true
    errorMsg = nil
    defer { isSubmitting = false }
    let payload = ChannelMemberDeletePayload(
      expectedUpdatedAt: member.updatedAt,
      confirmApproved: member.status == "approved"
    )
    do {
      let body = try JSONEncoder().encode(payload)
      let ep = try APIEndpoint(path: ["authorization", member.id], method: .delete, body: body)
      try await session.perform(ep, requiring: .init(category: .admin))
      onDeleted("已删除渠道授权记录。")
      dismiss()
    } catch {
      if (error as? APIError) == .httpStatus(409) {
        errorMsg = "该成员授权状态已在别处更新，请关闭刷新后重试。"
      } else {
        errorMsg = "删除授权记录失败，请稍后重试。"
      }
    }
  }
}

// MARK: - 4. 媒体服务器管理页（全量增删改，iOS 原生分组列表风格）

/// 媒体服务器管理页，按全局策略隐藏纯音乐服务配置。
/// 媒体服务器完整配置列表，包含策略隐藏项并保护全量写回。
@MainActor
struct NativeMediaServersManagePage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession

  @State private var items: [NativeMediaServerConf] = []
  @State private var isLoading = false
  @State private var hasLoaded = false
  @State private var isSaving = false
  @State private var editingIndex: Int?
  @State private var showsCreateSheet = false
  @State private var pendingDeleteIndex: Int?
  @State private var feedback: (isError: Bool, text: String)?

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let feedback {
            CinematicPanel(padding: 11) {
              HStack(spacing: 8) {
                Image(
                  systemName: feedback.isError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback.text).font(.caption.weight(.medium))
                Spacer()
              }
            }
          }
          if isLoading && items.isEmpty {
            NativeCardListSkeletonView(count: 3, style: .groupedIconList)
              .transition(.opacity)
          } else if !hasLoaded {
            CinematicPanel {
              Button("重试读取媒体服务器列表") { Task { await load() } }
                .frame(maxWidth: .infinity, minHeight: 60)
            }
          } else if !items.contains(where: { policyStore.isMusicEnabled || $0.type != "navidrome" })
          {
            CinematicPanel(padding: 16) {
              Text("暂无媒体服务器，点击右上角「+」新增 Emby、Jellyfin、Plex 或飞牛等服务。")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
            }
          } else {
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                ForEach(
                  Array(items.enumerated()).filter {
                    policyStore.isMusicEnabled || $0.element.type.lowercased() != "navidrome"
                  }, id: \.offset
                ) { idx, item in
                  if idx > 0 { CinematicFormDivider() }
                  Button {
                    editingIndex = idx
                  } label: {
                    HStack(spacing: 13) {
                      NativeBrandIcon(
                        kind: .mediaServer, type: item.type, size: 40, cornerRadius: 11)
                      VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.body.weight(.semibold)).foregroundStyle(
                          .primary)
                        Text("\(item.type) · \(item.hostSummary)")
                          .font(.caption.monospaced())
                          .foregroundStyle(.secondary)
                          .lineLimit(1)
                      }
                      Spacer()
                      NativeAdaptiveBadge(
                        item.enabled ? "已启用" : "停用",
                        tint: item.enabled ? NativeTheme.success : nil)
                      Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary.opacity(0.55))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-mediaserver-row-\(idx)")
                  .contextMenu {
                    Button(role: .destructive) {
                      pendingDeleteIndex = idx
                    } label: {
                      Label("删除媒体服务器", systemImage: "trash")
                    }
                  }
                }
              }
            }
          }
        }
        .disabled(isSaving || isLoading)
        .frame(maxWidth: 740, alignment: .leading)
        .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await load() }
      .modifier(NativeSoftTopScrollEdge())
    }
    .navigationTitle("媒体服务器")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          showsCreateSheet = true
        } label: {
          Image(systemName: "plus")
        }
        .tint(.primary)
        .accessibilityLabel("新增媒体服务器")
        .disabled(isLoading || isSaving || !hasLoaded)
      }
    }
    .sheet(isPresented: $showsCreateSheet) {
      NativeMediaServerEditorSheet(session: session, initial: nil) { created in
        await persist(original: nil, draft: created)
      }
    }
    .sheet(
      isPresented: Binding(
        get: { editingIndex != nil },
        set: { if !$0 { editingIndex = nil } })
    ) {
      if let idx = editingIndex, items.indices.contains(idx) {
        NativeMediaServerEditorSheet(
          session: session, initial: items[idx],
          onDelete: {
            editingIndex = nil
            pendingDeleteIndex = idx
          }
        ) { updated in
          await persist(original: items[idx], draft: updated)
        }
      }
    }
    .alert(
      "删除媒体服务器",
      isPresented: Binding(
        get: { pendingDeleteIndex != nil },
        set: { if !$0 { pendingDeleteIndex = nil } })
    ) {
      Button("删除", role: .destructive) {
        if let idx = pendingDeleteIndex, items.indices.contains(idx) {
          let target = items[idx]
          Task { _ = await persist(original: target, draft: nil) }
        }
      }
      Button("取消", role: .cancel) {}
    } message: {
      Text("确认删除该媒体服务器配置吗？")
    }
    .task { await load() }
  }

  /// 完整读取成功前禁止全量写回，刷新失败时保留列表并提供重试。
  private func load() async {
    guard !isLoading, !isSaving else { return }
    isLoading = true
    hasLoaded = false
    defer { isLoading = false }
    do {
      items = try await readServers()
      hasLoaded = true
      feedback = nil
    } catch {
      feedback = (true, "读取媒体服务器列表失败。")
    }
  }

  /// 写入前重新读取完整列表，保留隐藏实例和并发更新。
  private func readServers() async throws -> [NativeMediaServerConf] {
    let ep = try APIEndpoint(path: ["system", "setting", "MediaServers"])
    let rows =
      try await session.request(
        ep, as: NativeSettingValue<[NativeMediaServerConf]>.self,
        requiring: .init(category: .admin)
      ).value.value ?? []
    return try NativeMediaServerConf.updating(rows, original: nil, draft: nil)
  }

  /// 只更新原始快照仍匹配的服务器，失败留在编辑器中。
  private func persist(original: NativeMediaServerConf?, draft: NativeMediaServerConf?) async
    -> Bool
  {
    guard hasLoaded, !isLoading, !isSaving else { return false }
    isSaving = true
    defer { isSaving = false }
    do {
      let rows = try await readServers()
      guard
        policyStore.isMusicEnabled || (original?.type != "navidrome" && draft?.type != "navidrome")
      else { return false }
      let next = try NativeMediaServerConf.updating(rows, original: original, draft: draft)
      let ep = try APIEndpoint(
        path: ["system", "setting", "MediaServers"], method: .post,
        body: JSONEncoder().encode(next))
      _ = try await session.request(ep, as: JSONValue.self, requiring: .init(category: .admin))
      items = next
      NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
      feedback = (false, draft == nil ? "已删除媒体服务器。" : "已保存媒体服务器。")
      return true
    } catch {
      feedback = (true, "操作失败，请核对名称或刷新后重试。")
      return false
    }
  }
}

/// 媒体服务器编辑弹层，只提供当前策略允许的服务器类型。
@MainActor
private struct NativeMediaServerEditorSheet: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  private static let serverTypes: [NativeBrandChoiceItem] = [
    NativeBrandChoiceItem(id: "emby", title: "Emby"),
    NativeBrandChoiceItem(id: "jellyfin", title: "Jellyfin"),
    NativeBrandChoiceItem(id: "plex", title: "Plex"),
    NativeBrandChoiceItem(id: "trimemedia", title: "飞牛影视"),
    NativeBrandChoiceItem(id: "ugreen", title: "绿联影视"),
    NativeBrandChoiceItem(id: "zspace", title: "极空间"),
    NativeBrandChoiceItem(id: "navidrome", title: "Navidrome"),
    NativeBrandChoiceItem(id: "mediavault", title: "Vyo"),
  ]

  let session: NativeSession
  let initial: NativeMediaServerConf?
  var onDelete: (() -> Void)? = nil
  let onSave: (NativeMediaServerConf) async -> Bool

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var name: String
  @State private var type: String
  @State private var enabled: Bool
  @State private var host: String
  @State private var playHost: String
  @State private var apiKey: String
  @State private var username: String
  @State private var password: String
  @State private var token: String

  @State private var interval: String
  @State private var libraries: [String]
  @State private var available: [String: String] = [:]
  @State private var libraryNotice = ""
  @State private var error = ""
  @State private var saving = false
  @State private var accessCode: String
  @State private var mode: String
  @State private var scan: String
  @State private var verifySSL: Bool
  @State private var timeout: String

  /// 初始化服务端原值并保留未加载的库选择。
  init(
    session: NativeSession, initial: NativeMediaServerConf?,
    onDelete: (() -> Void)? = nil,
    onSave: @escaping (NativeMediaServerConf) async -> Bool
  ) {
    self.session = session
    self.initial = initial
    _interval = State(initialValue: initial?.interval ?? "")
    _libraries = State(initialValue: initial?.libraries ?? ["all"])
    _accessCode = State(initialValue: initial?.configString("access_code") ?? "")
    _mode = State(initialValue: Self.connectionMode(initial))
    _scan = State(initialValue: Self.scanMode(initial))
    _verifySSL = State(initialValue: initial?.config["verify_ssl"] != .bool(false))
    _timeout = State(
      initialValue: (try? NativeMediaServerConf.numericText(
        initial?.config["timeout"], fallback: "30")) ?? "30")
    self.onDelete = onDelete
    self.onSave = onSave
    _name = State(initialValue: initial?.name ?? "")
    _type = State(initialValue: initial?.type ?? "emby")
    _enabled = State(initialValue: initial?.enabled ?? true)
    _host = State(initialValue: initial?.configString("host") ?? "")
    _playHost = State(initialValue: initial?.configString("play_host") ?? "")
    _apiKey = State(initialValue: initial?.configString("apikey") ?? "")
    _username = State(initialValue: initial?.configString("username") ?? "")
    _password = State(initialValue: initial?.configString("password") ?? "")
    _token = State(initialValue: initial?.configString("token") ?? "")
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
              Text("媒体服务器类型")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
              NativeBrandOptionGrid(
                kind: .mediaServer,
                items: Self.serverTypes.filter {
                  policyStore.isMusicEnabled || $0.id != "navidrome"
                },
                selection: $type,
                columns: 3
              ).onChange(of: type) { changeType($0) }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                rowField("名称", placeholder: "例如：客厅 Emby", text: $name)
                CinematicFormDivider()
                Toggle("启用服务器", isOn: $enabled)
                  .font(.body).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                rowField("服务地址", placeholder: "http://192.168.1.2:8096", text: $host)
                CinematicFormDivider()
                rowField("外网地址", placeholder: "可选播放地址", text: $playHost)
                  .accessibilityIdentifier("native-mediaserver-play")
                connectionFields
              }
            }
            Text("媒体库同步").font(.subheadline).foregroundStyle(.secondary)
            syncFields

            if let onDelete {
              CinematicPanel(padding: 0) {
                Button(role: .destructive) {
                  onDelete()
                } label: {
                  Text("删除此媒体服务器")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NativeTheme.danger)
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.plain)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 14)
        }
        .accessibilityIdentifier("native-mediaserver-editor-scroll")
        .scrollDismissesKeyboard(.immediately)
      }
      .navigationTitle(initial == nil ? "新增媒体服务器" : "编辑媒体服务器")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }
            .tint(.primary)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("保存") { Task { await save() } }
            .accessibilityIdentifier("native-mediaserver-save")
            .fontWeight(.semibold).tint(.primary)
            .disabled(
              saving || name.trimmingCharacters(in: .whitespaces).isEmpty
                || host.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .disabled(saving)
      .task(id: type) { await loadLibraries() }
      .onChange(of: policyStore.isMusicEnabled) { enabled in
        if !enabled && (type == "navidrome" || initial?.type == "navidrome") { dismiss() }
      }
    }
    .alert("媒体服务器", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
      Button("好") { error = "" }
    } message: {
      Text(error)
    }
    .interactiveDismissDisabled(saving)
    .nativeGlassSheet()
  }

  /// 服务器类型变化时隔离凭据与库范围，切回原类型可恢复已保存内容。
  private func changeType(_ selected: String) {
    let source = initial?.type == selected ? initial : nil
    username = source?.configString("username") ?? ""
    password = source?.configString("password") ?? ""
    token = source?.configString("token") ?? ""
    apiKey = source?.configString("apikey") ?? ""
    accessCode = source?.configString("access_code") ?? ""
    timeout =
      (try? NativeMediaServerConf.numericText(source?.config["timeout"], fallback: "30")) ?? "30"
    mode = Self.connectionMode(source)
    scan = Self.scanMode(source)
    verifySSL = source?.config["verify_ssl"] != .bool(false)
    libraries = source?.libraries ?? ["all"]
    available = [:]
    error = ""
  }

  /// 兼容既有绿联连接别名，未配置的新实例使用内部接口。
  private static func connectionMode(_ source: NativeMediaServerConf?) -> String {
    switch source?.configString("mode").lowercased() {
    case "media-server", "media_server", "media_service", "emby": return "media_service"
    case "internal", "ugreen": return "internal"
    default: return source?.configString("host").isEmpty == false ? "auto" : "internal"
    }
  }

  /// 未指定扫描模式时使用 Web 的补充缺失默认值。
  private static func scanMode(_ source: NativeMediaServerConf?) -> String {
    source?.scanMode ?? "supplement_missing"
  }

  /// 按原始服务名读取库目录，加载失败不改变现有选择。
  private func loadLibraries() async {
    available = [:]
    guard let initial, initial.type == type else {
      libraryNotice = "保存后重新打开可选择媒体库"
      return
    }
    guard type != "navidrome" || policyStore.isMusicEnabled else { return }
    libraryNotice = ""
    do {
      let ep = try APIEndpoint(
        path: ["mediaserver", "library"],
        query: [URLQueryItem(name: "server", value: initial.name)]
      )
      let rows = try await session.request(
        ep, as: [[String: JSONValue]].self, requiring: .init(category: .admin)
      ).value
      guard !Task.isCancelled, type == initial.type else { return }
      for row in rows {
        let id: String
        switch row["id"] == .null ? row["item_id"] : row["id"] ?? row["item_id"] {
        case .string(let text): id = text
        case .number(let n):
          guard let number = Int(exactly: n) else { continue }
          id = String(number)
        default: continue
        }
        if case .string(let label) = row["name"], !id.isEmpty { available[id] = label }
      }
    } catch { if Task.isCancelled { return } }
    if available.isEmpty { libraryNotice = "未获取到媒体库，保留原选择" }
  }

  /// 按服务类型生成配置并等待业务成功，失败保留草稿。
  private func save() async {
    guard !saving else { return }
    saving = true
    defer { saving = false }
    let fields: [String: JSONValue] = [
      "host": .string(host.trimmingCharacters(in: .whitespacesAndNewlines)),
      "play_host": .string(playHost.trimmingCharacters(in: .whitespacesAndNewlines)),
      "username": .string(username.trimmingCharacters(in: .whitespacesAndNewlines)),
      "password": .string(password), "apikey": .string(apiKey), "token": .string(token),
      "timeout": .number(Double(Int(timeout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)),
      "mode": .string(mode), "scan_mode": .string(scan), "verify_ssl": .bool(verifySSL),
      "access_code": .string(accessCode),
    ]
    guard
      let draft = try? NativeMediaServerConf(
        original: initial, name: name, type: type, enabled: enabled,
        interval: interval, libraries: libraries, fields: fields)
    else {
      error = "请检查服务类型、地址、同步间隔和超时时间"
      return
    }
    if await onSave(draft) { dismiss() } else { error = "保存失败，请核对名称或刷新后重试" }
  }

  /// 账号型服务、密钥和专用连接参数分别展示。
  @ViewBuilder private var connectionFields: some View {
    if type == "emby" || NativeMediaServerConf.accounts.contains(type) {
      CinematicFormDivider()
      rowField("用户名", placeholder: "登录账号", text: $username)
    }
    if NativeMediaServerConf.accounts.contains(type) {
      CinematicFormDivider()
      rowSecureField("密码", placeholder: "登录密码", text: $password)
    }
    if NativeMediaServerConf.keys.contains(type) {
      CinematicFormDivider()
      rowSecureField("API Key", placeholder: "密钥", text: $apiKey)
    }
    if type == "trimemedia" {
      CinematicFormDivider()
      rowSecureField("访问码", placeholder: "可选", text: $accessCode)
    }
    if type == "plex" {
      CinematicFormDivider()
      rowSecureField("Token", placeholder: "X-Plex-Token", text: $token)
      CinematicFormDivider()
      rowField("超时（秒）", placeholder: "正整数", text: $timeout)
    }
    if type == "ugreen" {
      CinematicFormDivider()
      Picker("连接方式", selection: $mode) {
        Text("NAS 内部接口").tag("internal")
        Text("媒体库服务").tag("media_service")
        Text("自动识别").tag("auto")
      }.pickerStyle(.menu).padding(.horizontal, 16)
      if mode != "media_service" {
        Picker("扫描模式", selection: $scan) {
          Text("新增与修改").tag("new_and_modified")
          Text("补充缺失").tag("supplement_missing")
          Text("全部覆盖").tag("full_override")
        }.pickerStyle(.menu).padding(.horizontal, 16)
      }
      Toggle("验证 SSL 证书", isOn: $verifySSL).padding(.horizontal, 16).padding(.vertical, 10)
    }
  }

  /// 库列表不可用时仍可显示并保留已有的库标识。
  private var syncFields: some View {
    CinematicPanel(padding: 0) {
      VStack(alignment: .leading, spacing: 0) {
        rowField("间隔（小时）", placeholder: "留空继承，0 关闭", text: $interval)
        ForEach(
          ["all"] + Set(available.keys).union(libraries).subtracting(["all"]).sorted(), id: \.self
        ) { id in
          CinematicFormDivider()
          Toggle(
            id == "all" ? "全部媒体库" : available[id] ?? id,
            isOn: Binding(
              get: { libraries.contains(id) },
              set: { _ in libraries = NativeMediaServerConf.toggled(libraries, id: id) }
            )
          ).accessibilityIdentifier("native-mediaserver-library-\(id)")
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        if !libraryNotice.isEmpty {
          Text(libraryNotice).font(.caption).foregroundStyle(.secondary).padding(14)
        }
      }
    }
  }

  /// 普通设置使用与下载器一致的输入行。
  private func rowField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
    HStack(spacing: 12) {
      Text(label).font(.subheadline).frame(width: 82, alignment: .leading)
      TextField(placeholder, text: text)
        .font(.subheadline).multilineTextAlignment(.trailing)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
    }
    .padding(.horizontal, 15).padding(.vertical, 11)
  }

  /// 认证信息使用安全输入。
  private func rowSecureField(_ label: String, placeholder: String, text: Binding<String>)
    -> some View
  {
    HStack(spacing: 12) {
      Text(label).font(.subheadline).frame(width: 82, alignment: .leading)
      SecureField(placeholder, text: text)
        .font(.subheadline).multilineTextAlignment(.trailing)
    }
    .padding(.horizontal, 15).padding(.vertical, 11)
  }
}

// MARK: - 5. 播放偏好设置页（本机高频偏好 + 媒体服务器进度同步账号绑定）

/// 原生播放偏好页，音乐专属设置随全局策略显隐。
@MainActor
struct NativePlaybackPreferencesPage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession

  @AppStorage("nativeV2.playback.aspectFill") private var aspectFill = false
  @AppStorage("nativeV2.playback.defaultRate") private var defaultRate = 1.0
  @AppStorage("nativeV2.playback.preferChineseSub") private var preferChineseSub = true
  @AppStorage("nativeV2.playback.strmDirectPlay") private var strmDirectPlay = true
  @AppStorage("nativeV2.playback.directPlay") private var directPlay = true
  @AppStorage("nativeV2.playback.cellularWarn") private var cellularWarn = false
  @AppStorage("nativeV2.playback.keepMusicMiniBar") private var keepMusicMiniBar = true
  @AppStorage("nativeV2.playback.decodeMode") private var decodeMode = "hw_auto"
  @AppStorage("nativeV2.playback.bufferProfile") private var bufferProfile = "standard"
  #if !AETHER_ENGINE_LEGACY
    @AppStorage("nativeV2.playback.audioNightMode") private var audioNightMode = false
  #endif
  @AppStorage("nativeV2.playback.ignoreAssStyle") private var ignoreAssStyle = false
  @AppStorage("nativeV2.playback.subtitleScale") private var subtitleScale = 1.0
  @AppStorage("nativeV2.playback.externalPlayerTemplate") private var externalPlayerTemplate = ""
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var showsSubtitleFonts = false

  private var decodeModeLabel: String {
    decodeMode == "sw_force" ? "强制软件解码" : "硬件解码优先"
  }

  private var bufferProfileLabel: String {
    bufferProfile == "large" ? "大缓冲（4K / STRM）" : "标准缓冲"
  }

  private var subtitleScaleLabel: String {
    switch subtitleScale {
    case ..<0.92: return "小 (0.85x)"
    case 1.08..<1.22: return "大 (1.15x)"
    case 1.22...: return "特大 (1.3x)"
    default: return "标准 (1.0x)"
    }
  }

  private var defaultRateLabel: String {
    String(format: "%.2gx", defaultRate) == "1x" ? "1.0x" : String(format: "%.2gx", defaultRate)
  }

  /// 显示当前值和菜单展开提示。
  private func menuOptionLabel(_ value: String) -> some View {
    HStack(spacing: 5) {
      Text(value)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      Image(systemName: "chevron.up.chevron.down")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary.opacity(0.55))
    }
  }

  /// 原生播放偏好中的短选项和操作均在行尾显示。
  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          VStack(alignment: .leading, spacing: 10) {
            Text("解码与缓冲").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
              .padding(.horizontal, 8)
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                  HStack(spacing: 12) {
                    Text("解码模式").font(.body).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Menu {
                      ForEach(
                        [("hw_auto", "硬件解码优先"), ("sw_force", "强制软件解码")], id: \.0
                      ) { key, title in
                        Button {
                          decodeMode = key
                        } label: {
                          if decodeMode == key {
                            Label(title, systemImage: "checkmark")
                          } else {
                            Text(title)
                          }
                        }
                      }
                    } label: {
                      menuOptionLabel(decodeModeLabel)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("native-playback-decode-mode")
                  }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 54)
                CinematicFormDivider()
                HStack(spacing: 12) {
                  Text("网络缓冲").font(.body).foregroundStyle(.primary)
                  Spacer(minLength: 8)
                  Menu {
                    ForEach(
                      [("standard", "标准缓冲"), ("large", "大缓冲（4K / STRM）")], id: \.0
                    ) { key, title in
                      Button {
                        bufferProfile = key
                      } label: {
                        if bufferProfile == key {
                          Label(title, systemImage: "checkmark")
                        } else {
                          Text(title)
                        }
                      }
                    }
                  } label: {
                    menuOptionLabel(bufferProfileLabel)
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-playback-buffer-profile")
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 54)
                CinematicFormDivider()
                #if !AETHER_ENGINE_LEGACY
                  Toggle("夜间模式 / 人声增强", isOn: $audioNightMode)
                    .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(minHeight: 54)
                    .accessibilityIdentifier("native-playback-audio-night-mode")
                  CinematicFormDivider()
                #endif
                Toggle("忽略 ASS 字幕特效样式", isOn: $ignoreAssStyle)
                  .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
                  .frame(minHeight: 54)
                  .accessibilityIdentifier("native-playback-ignore-ass-style")
                CinematicFormDivider()
                HStack(spacing: 12) {
                  Text("字幕字号").font(.body).foregroundStyle(.primary)
                  Spacer(minLength: 8)
                  Menu {
                    ForEach(
                      [
                        (0.85, "小 (0.85x)"),
                        (1.0, "标准 (1.0x)"),
                        (1.15, "大 (1.15x)"),
                        (1.3, "特大 (1.3x)"),
                      ], id: \.0
                    ) { scale, title in
                      Button {
                        subtitleScale = scale
                      } label: {
                        if abs(subtitleScale - scale) < 0.03 {
                          Label(title, systemImage: "checkmark")
                        } else {
                          Text(title)
                        }
                      }
                    }
                  } label: {
                    menuOptionLabel(subtitleScaleLabel)
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-playback-subtitle-scale")
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 54)
                CinematicFormDivider()
                Button {
                  showsSubtitleFonts = true
                } label: {
                  HStack(spacing: 12) {
                    Text(L10n.text("字幕字体")).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                      .foregroundStyle(.secondary)
                  }
                  .padding(.horizontal, 16).frame(minHeight: 54).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("native-playback-subtitle-fonts")
                CinematicFormDivider()
                VStack(alignment: .leading, spacing: 6) {
                  Text("外部播放器 URL 模板").font(.body).foregroundStyle(.primary)
                  TextField("scheme://play?url={url}&title={title}", text: $externalPlayerTemplate)
                    .font(.footnote.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("native-playback-external-template")
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 54)
              }
            }
          }

          VStack(alignment: .leading, spacing: 10) {
            Text("视频播放").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
              .padding(.horizontal, 8)
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                HStack(spacing: 12) {
                  Text("默认画面模式").font(.body).foregroundStyle(.primary)
                  Spacer(minLength: 8)
                  Menu {
                    Button {
                      aspectFill = false
                    } label: {
                      if !aspectFill { Label("自适应", systemImage: "checkmark") } else { Text("自适应") }
                    }
                    Button {
                      aspectFill = true
                    } label: {
                      if aspectFill {
                        Label("铺满屏幕", systemImage: "checkmark")
                      } else {
                        Text("铺满屏幕")
                      }
                    }
                  } label: {
                    menuOptionLabel(aspectFill ? "铺满屏幕" : "自适应")
                  }
                  .buttonStyle(.plain)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 54)
                CinematicFormDivider()
                HStack(spacing: 12) {
                  Text("默认播放倍速").font(.body).foregroundStyle(.primary)
                  Spacer(minLength: 8)
                  Menu {
                    ForEach(
                      [(1.0, "1.0x"), (1.25, "1.25x"), (1.5, "1.5x"), (2.0, "2.0x")], id: \.0
                    ) {
                      rate, title in
                      Button {
                        defaultRate = rate
                      } label: {
                        if abs(defaultRate - rate) < 0.01 {
                          Label(title, systemImage: "checkmark")
                        } else {
                          Text(title)
                        }
                      }
                    }
                  } label: {
                    menuOptionLabel(defaultRateLabel)
                  }
                  .buttonStyle(.plain)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 54)
                CinematicFormDivider()
                Toggle("STRM 直链播放", isOn: $strmDirectPlay)
                  .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
                  .frame(minHeight: 54)
                  .accessibilityIdentifier("native-playback-strm-direct")
                CinematicFormDivider()
                VStack(alignment: .leading, spacing: 4) {
                  Toggle("媒体服务器直连优先", isOn: $directPlay)
                    .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                    .accessibilityIdentifier("native-playback-server-direct")
                  Text("已绑定个人账号的 Emby / Jellyfin / Plex 在直连可达时优先直连播放，不可达或失败时自动回退后台中转")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 54)
                CinematicFormDivider()
                Toggle("优先选择中文字幕", isOn: $preferChineseSub)
                  .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
                  .frame(minHeight: 54)
                CinematicFormDivider()
                Toggle("移动网络播放前提醒", isOn: $cellularWarn)
                  .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
                  .frame(minHeight: 54)
              }
            }
          }

          CinematicPanel(padding: 0) {
            NavigationLink {
              PlaybackInfoPreferencesPage()
            } label: {
              HStack {
                Label("播放信息面板", systemImage: "info.circle")
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                  .foregroundStyle(.secondary)
              }.padding(.horizontal, 16).frame(minHeight: 54).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("native-playback-info")
          }

          if policyStore.isMusicEnabled {
            VStack(alignment: .leading, spacing: 10) {
              Text("音乐播放").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                Toggle("返回时收起为悬浮迷你播放条", isOn: $keepMusicMiniBar)
                  .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
                  .frame(minHeight: 54)
              }
            }
          }

          if session.user.isSuperuser {
            VStack(alignment: .leading, spacing: 10) {
              Text("弹幕服务").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                NavigationLink {
                  NativeDanmakuAdminConfigPage(session: session)
                } label: {
                  HStack(spacing: 14) {
                    Image(systemName: "text.bubble")
                      .font(.system(size: 18, weight: .medium))
                      .foregroundStyle(.primary)
                      .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 3) {
                      Text(L10n.text("弹幕服务配置"))
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                      Text("管理员配置自定义弹弹play 兼容 API、鉴权与服务端弹幕缓存")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                      .font(.footnote.weight(.semibold))
                      .foregroundStyle(.secondary.opacity(0.55))
                  }
                  .padding(.horizontal, 16)
                  .padding(.vertical, 14)
                  .frame(minHeight: 56)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("native-playback-danmaku-config")
              }
            }
          }

          NativeMediaServerAccountBindingsSection(session: session, showSectionHeader: true)
        }
        .frame(maxWidth: 740, alignment: .leading)
        .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 16)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .modifier(NativeSoftTopScrollEdge())
    }
    .navigationTitle("播放偏好")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .sheet(isPresented: $showsSubtitleFonts) { NativeSubtitleFontsSheet() }
  }
}

/// 管理设备本地字幕字体，播放偏好弹窗沿用全局渐变和原生表单材质。
@MainActor
private struct NativeSubtitleFontsSheet: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var contents: SubtitleFontLibrary.State?
  @State private var busy = false
  @StateObject private var systemPicker = NativeSystemPickerPresenter()
  @State private var errorMessage: String?
  @State private var pendingRemoval: SubtitleFontLibrary.Font?

  /// 设置、默认字体、导入入口和文件操作按存量表单的右侧布局排列。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        Form {
          if let contents {
            preferences(contents)
            if !contents.fonts.isEmpty { library(contents.fonts) }
          } else {
            CinematicFormSection {
              CinematicFormRow {
                if busy || errorMessage == nil {
                  ProgressView()
                } else {
                  Text(L10n.text("暂时无法读取")).foregroundStyle(.secondary)
                  Spacer()
                  Button(L10n.text("重试")) { update { try SubtitleFontLibrary.shared.state() } }
                }
              }
            }
          }
          if let errorMessage, contents != nil {
            CinematicFormSection {
              CinematicFormRow {
                Text(errorMessage).foregroundStyle(.secondary)
              }
            }
          }
        }
        .scrollContentBackground(.hidden)
      }
      .navigationTitle(L10n.text("字幕字体"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button(L10n.text("完成")) { dismiss() }.tint(.primary)
        }
      }
      .onAppear {
        if contents == nil && errorMessage == nil { update { try SubtitleFontLibrary.shared.state() } }
      }
      .onDisappear {
        systemPicker.cancelPendingPresentation()
      }
      .confirmationDialog(
        L10n.text("删除字幕字体？"),
        isPresented: Binding(
          get: { pendingRemoval != nil },
          set: { if !$0 { pendingRemoval = nil } }
        ),
        titleVisibility: .visible,
        presenting: pendingRemoval
      ) { font in
        Button(L10n.text("删除"), role: .destructive) {
          update { try SubtitleFontLibrary.shared.remove(font.id) }
        }
      } message: { font in
        Text(verbatim: font.name)
      }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  /// 仅已导入的字体可启用。设置在下次启动增强内核时生效。
  private func preferences(_ state: SubtitleFontLibrary.State) -> some View {
    CinematicFormSection(footer: L10n.text("适用于全能增强内核，下次播放生效。")) {
      CinematicFormRow {
        Toggle(
          L10n.text("使用自定义字体"),
          isOn: Binding(
            get: { state.isEnabled },
            set: { enabled in update { try SubtitleFontLibrary.shared.setEnabled(enabled) } }
          )
        )
        .tint(appearance.accentColor)
        .disabled(busy || state.fonts.isEmpty)
        .accessibilityIdentifier("native-subtitle-fonts-enabled")
      }
      CinematicFormDivider()
      CinematicFormRow {
        Text(L10n.text("默认字体"))
        Spacer(minLength: 8)
        let family = state.isEnabled ? state.fonts.first?.family : nil
        Text(verbatim: family ?? L10n.text("内置字体"))
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.trailing)
          .accessibilityIdentifier("native-subtitle-fonts-default")
      }
      CinematicFormDivider()
      CinematicFormRow {
        Text(L10n.text("导入字体"))
        Spacer()
        if busy {
          ProgressView()
        } else {
          Button {
            systemPicker.presentFilePicker(
              contentTypes: SubtitleFontLibrary.formats.sorted().compactMap {
                UTType(filenameExtension: $0)
              },
              allowsMultipleSelection: false,
              asCopy: true,
              waitForMenuDismissal: false
            ) { urls in
              guard let url = urls.first else { return }
              update {
                let tempRoot = FileManager.default.temporaryDirectory.standardizedFileURL.path
                let isTemporaryCopy = url.standardizedFileURL.path.hasPrefix(tempRoot)
                defer {
                  if isTemporaryCopy {
                    try? FileManager.default.removeItem(at: url)
                  }
                }
                return try SubtitleFontLibrary.shared.importFont(from: url)
              }
            }
          } label: {
            Image(systemName: "plus")
          }
          .accessibilityLabel(L10n.text("导入字体"))
          .accessibilityIdentifier("native-subtitle-fonts-import")
        }
      }
    }
  }

  /// 保留实际字体名称。在右侧菜单执行重排和移除。
  private func library(_ fonts: [SubtitleFontLibrary.Font]) -> some View {
    CinematicFormSection(L10n.text("已导入字体")) {
      ForEach(Array(fonts.enumerated()), id: \.element.id) { index, font in
        if index > 0 { CinematicFormDivider() }
        CinematicFormRow {
          Text(verbatim: font.name).lineLimit(2)
          Spacer(minLength: 10)
          Menu {
            Button {
              update { try SubtitleFontLibrary.shared.move(font.id, offset: -1) }
            } label: {
              Label(L10n.text("上移"), systemImage: "arrow.up")
            }
            .disabled(index == 0)
            Button {
              update { try SubtitleFontLibrary.shared.move(font.id, offset: 1) }
            } label: {
              Label(L10n.text("下移"), systemImage: "arrow.down")
            }
            .disabled(index == fonts.count - 1)
            Button(role: .destructive) {
              pendingRemoval = font
            } label: {
              Label(L10n.text("删除"), systemImage: "trash")
            }
          } label: {
            Image(systemName: "ellipsis.circle")
          }
          .accessibilityLabel(Text(verbatim: font.name))
          .accessibilityIdentifier("native-subtitle-font-options-\(index)")
          .disabled(busy)
        }
      }
    }
  }

  /// 字体协调读取、校验与落盘交给后台串行存储，主线程仅应用成功状态。
  private func update(_ work: @escaping @Sendable () throws -> SubtitleFontLibrary.State) {
    guard !busy else { return }
    busy = true
    errorMessage = nil
    Task { @MainActor in
      defer { busy = false }
      do {
        contents = try await Task.detached(priority: .userInitiated, operation: work).value
      } catch SubtitleFontLibrary.ImportError.invalidFont {
        errorMessage = L10n.text("无法读取所选字体。")
      } catch SubtitleFontLibrary.ImportError.storageLimit {
        errorMessage = L10n.text("字体文件或字库超过容量上限。")
      } catch {
        errorMessage = L10n.text("字体设置暂不可用，请重试。")
      }
    }
  }
}

/// 个人媒体服务器账号绑定列表与绑定/解绑交互区块（供独立「绑定媒体服务器账号」页与「播放偏好」页共同复用）。
/// 媒体服务器个人账号绑定区，只投影当前可用的媒体服务。
@MainActor
private struct NativeMediaServerAccountBindingsSection: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession
  let showSectionHeader: Bool
  var externalReloadToken: Int = 0

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var accountBindings: [MediaServerAccountBindingDTO] = []
  @State private var isLoadingBindings = true
  @State private var bindingsError: String?
  @State private var feedbackText: String?
  @State private var bindingSheetTarget: MediaServerAccountBindingDTO?
  @State private var unbindConfirmTarget: MediaServerAccountBindingDTO?
  @State private var isUnbinding = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if showSectionHeader {
        HStack {
          Text("媒体服务器进度同步")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
          Spacer()
          if !isLoadingBindings {
            Button {
              Task { await loadBindings() }
            } label: {
              Image(systemName: "arrow.clockwise")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刷新媒体服务器绑定状态")
          }
        }
        .padding(.horizontal, 8)
      }

      if let feedbackText, !feedbackText.isEmpty {
        CinematicPanel(padding: 11) {
          HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(NativeTheme.success)
            Text(feedbackText)
              .font(.caption.weight(.medium))
            Spacer()
          }
        }
        .accessibilityIdentifier("native-mediaserver-bindings-feedback")
      }

      CinematicPanel(padding: 0) {
        if isLoadingBindings && accountBindings.isEmpty {
          HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在加载媒体服务器同步状态…")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
          .padding(.vertical, 16)
        } else if let bindingsError, accountBindings.isEmpty {
          VStack(alignment: .leading, spacing: 10) {
            Text(bindingsError)
              .font(.subheadline)
              .foregroundStyle(NativeTheme.danger)
            Button("重试") {
              Task { await loadBindings() }
            }
            .font(.subheadline.weight(.semibold))
            .tint(appearance.accentColor)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
        } else if accountBindings.isEmpty {
          Text("暂无已启用的媒体服务器")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        } else {
          VStack(spacing: 0) {
            ForEach(
              Array(
                accountBindings.filter {
                  policyStore.isMusicEnabled || $0.serverType.lowercased() != "navidrome"
                }.enumerated()), id: \.element.id
            ) { index, item in
              if index > 0 {
                CinematicFormDivider()
              }
              bindingRow(item)
            }
          }
        }
      }

      Text("绑定 Emby、Jellyfin 或 Plex 个人账号后，播放进度将实时显示在媒体服务器「正在播放」仪表盘中；密码仅用于一次性换取令牌，绝不保存在本地。")
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
    }
    .task(id: externalReloadToken) {
      await loadBindings()
    }
    .sheet(item: $bindingSheetTarget) { target in
      NativeMediaServerAccountBindSheet(session: session, target: target) { updated in
        if let idx = accountBindings.firstIndex(where: { $0.server == updated.server }) {
          accountBindings[idx] = updated
        } else {
          Task { await loadBindings() }
        }
        feedbackText = "已绑定 \(updated.server)，实时会话同步已启用。"
      }
    }
    .confirmationDialog(
      "解除账号绑定？",
      isPresented: Binding(
        get: { unbindConfirmTarget != nil },
        set: { if !$0 { unbindConfirmTarget = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let target = unbindConfirmTarget {
        Button("解绑 \(target.server)", role: .destructive) {
          unbindConfirmTarget = nil
          Task { await performUnbind(target) }
        }
      }
      Button("取消", role: .cancel) { unbindConfirmTarget = nil }
    } message: {
      if let target = unbindConfirmTarget {
        Text("解绑后将清除 \(target.server) 的个人同步令牌，恢复为服务器默认进度同步模式。")
      }
    }
  }

  @ViewBuilder
  private func bindingRow(_ item: MediaServerAccountBindingDTO) -> some View {
    let badge = syncBadge(for: item)
    HStack(alignment: .center, spacing: 12) {
      NativeBrandIcon(
        kind: .mediaServer,
        type: item.serverType.isEmpty ? item.server : item.serverType,
        size: 38,
        cornerRadius: 10
      )
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
          Text(item.server)
            .font(.body.weight(.medium))
            .lineLimit(1)
          Text(badge.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(badge.tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(badge.tint.opacity(0.14), in: Capsule())
        }
        Text(bindingSubtitle(for: item))
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }
      Spacer(minLength: 8)
      if item.supportsBinding {
        HStack(spacing: 8) {
          if item.bound {
            Button("解绑") {
              unbindConfirmTarget = item
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(NativeTheme.danger)
            .buttonStyle(.plain)
            .disabled(isUnbinding)
            .accessibilityIdentifier("native-mediaserver-unbind-\(item.server)")
          }
          Button(item.bound || item.status == "invalid" ? "重绑" : "绑定") {
            bindingSheetTarget = item
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(appearance.accentColor)
          .padding(.horizontal, 11)
          .padding(.vertical, 6)
          .background(appearance.accentColor.opacity(0.14), in: Capsule())
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-mediaserver-bind-\(item.server)")
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 13)
  }

  private func syncBadge(for item: MediaServerAccountBindingDTO) -> (label: String, tint: Color) {
    if item.status == "invalid" {
      return ("凭据已失效", NativeTheme.danger)
    }
    switch item.syncMode {
    case "session":
      return ("实时会话同步", Color.green)
    case "userdata":
      return ("仅进度同步", Color.orange)
    case "scrobble":
      return ("音乐记录", Color.blue)
    default:
      return ("暂不支持", Color.secondary)
    }
  }

  private func bindingSubtitle(for item: MediaServerAccountBindingDTO) -> String {
    let typeName = item.serverType.uppercased()
    if item.status == "invalid" {
      return "\(typeName) · 已保存的令牌失效，请重新绑定以恢复实时播放会话"
    }
    if item.bound, let remote = item.remoteUsername, !remote.isEmpty {
      return "\(typeName) · 已绑定账号 \(remote)"
    }
    if item.status == "builtin" {
      return "\(typeName) · 已内置启用同步，无需单独绑定"
    }
    if item.supportsBinding {
      return item.syncMode == "session"
        ? "\(typeName) · 当前走服务端共享身份，绑定个人账号可归属到本人"
        : "\(typeName) · 绑定个人账号后可升级为实时「正在播放」会话"
    }
    return "\(typeName) · 当前媒体服务器不支持播放进度回写"
  }

  private func loadBindings() async {
    isLoadingBindings = true
    bindingsError = nil
    defer { isLoadingBindings = false }
    do {
      accountBindings = try await MediaServerAccountBindingClient.listBindings(session: session)
    } catch {
      bindingsError = error.localizedDescription
    }
  }

  private func performUnbind(_ target: MediaServerAccountBindingDTO) async {
    isUnbinding = true
    defer { isUnbinding = false }
    do {
      try await MediaServerAccountBindingClient.unbind(session: session, server: target.server)
      feedbackText = "已解除 \(target.server) 的个人账号绑定。"
      await loadBindings()
    } catch {
      bindingsError = error.localizedDescription
    }
  }
}

/// 媒体服务器个人账号一次性绑定弹窗（密码仅用于向媒体服务器换取个人令牌，绝不保存在本地）。
@MainActor
private struct NativeMediaServerAccountBindSheet: View {
  let session: NativeSession
  let target: MediaServerAccountBindingDTO
  let onBound: (MediaServerAccountBindingDTO) -> Void

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  @State private var usePlexToken = false
  @State private var username: String
  @State private var password = ""
  @State private var plexToken = ""
  @State private var isSubmitting = false
  @State private var errorMessage: String?

  init(
    session: NativeSession,
    target: MediaServerAccountBindingDTO,
    onBound: @escaping (MediaServerAccountBindingDTO) -> Void
  ) {
    self.session = session
    self.target = target
    self.onBound = onBound
    _username = State(initialValue: target.remoteUsername ?? session.user.name)
  }

  private var isPlex: Bool {
    target.serverType.lowercased() == "plex"
  }

  private var canSubmit: Bool {
    guard !isSubmitting else { return false }
    if isPlex && usePlexToken {
      return !plexToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    let hasUsername = !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return isPlex ? (hasUsername && !password.isEmpty) : hasUsername
  }

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if isPlex {
              Picker("认证方式", selection: $usePlexToken) {
                Text("账号密码").tag(false)
                Text("Plex Token").tag(true)
              }
              .pickerStyle(.segmented)
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                if isPlex && usePlexToken {
                  HStack(spacing: 12) {
                    Text("Token").font(.subheadline).frame(width: 72, alignment: .leading)
                    SecureField("粘贴 X-Plex-Token", text: $plexToken)
                      .font(.subheadline)
                      .multilineTextAlignment(.trailing)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .accessibilityIdentifier("native-mediaserver-bind-token")
                  }
                  .padding(.horizontal, 15).padding(.vertical, 12)
                } else {
                  HStack(spacing: 12) {
                    Text("用户名").font(.subheadline).frame(width: 72, alignment: .leading)
                    TextField("媒体服务器登录用户名", text: $username)
                      .font(.subheadline)
                      .multilineTextAlignment(.trailing)
                      .textInputAutocapitalization(.never)
                      .autocorrectionDisabled()
                      .accessibilityIdentifier("native-mediaserver-bind-username")
                  }
                  .padding(.horizontal, 15).padding(.vertical, 12)
                  CinematicFormDivider()
                  HStack(spacing: 12) {
                    Text("密码").font(.subheadline).frame(width: 72, alignment: .leading)
                    SecureField("媒体服务器登录密码", text: $password)
                      .font(.subheadline)
                      .multilineTextAlignment(.trailing)
                      .accessibilityIdentifier("native-mediaserver-bind-password")
                  }
                  .padding(.horizontal, 15).padding(.vertical, 12)
                }
              }
            }

            if let errorMessage, !errorMessage.isEmpty {
              Text(errorMessage)
                .font(.caption)
                .foregroundStyle(NativeTheme.danger)
                .padding(.horizontal, 6)
            }

            Text(
              isPlex && usePlexToken
                ? "开启两步验证（2FA）的 Plex 账号请直接粘贴个人 X-Plex-Token 完成绑定。"
                : "账号密码仅提交给 MoviePilot 后台向 \(target.server) 一次性换取加密个人令牌，不会在设备或服务端明文保留密码。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
        }
      }
      .navigationTitle("绑定 \(target.server)")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }
            .tint(.primary)
            .disabled(isSubmitting)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await submit() }
          } label: {
            if isSubmitting {
              ProgressView().controlSize(.small)
            } else {
              Text("绑定").fontWeight(.semibold)
            }
          }
          .tint(appearance.accentColor)
          .disabled(!canSubmit)
          .accessibilityIdentifier("native-mediaserver-bind-submit")
        }
      }
    }
    .nativeGlassSheet()
  }

  private func submit() async {
    isSubmitting = true
    errorMessage = nil
    defer {
      isSubmitting = false
      password = ""
      plexToken = ""
    }
    do {
      let updated = try await MediaServerAccountBindingClient.bind(
        session: session,
        server: target.server,
        username: usePlexToken ? nil : username,
        password: usePlexToken ? nil : password,
        token: usePlexToken ? plexToken : nil
      )
      onBound(updated)
      dismiss()
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

// MARK: - 解码模型

struct NativeSettingsHubOverviewCache {
  static let cacheKey = "settingsHub|overview.v2"
  let storage: NativeSettingsStorageBrief?
  let userCount: Int?
  let pendingAuthCount: Int
  let approvedAuthCount: Int
  let mediaServerCount: Int?
}

struct NativeSettingsStorageBrief: Decodable, Sendable {
  let total: Double
  let used: Double

  var usedRatio: Double {
    guard total > 0 else { return 0 }
    return min(max(used / total, 0), 1)
  }

  enum CodingKeys: String, CodingKey {
    case total = "total_storage"
    case used = "used_storage"
  }
}

private struct NativeSettingsIDBrief: Decodable, Sendable {
  let id: Int
}

private struct NativeSettingBox<Value: Decodable & Sendable>: Decodable, Sendable {
  let value: Value?
}

private struct NativeChannelAuthListData: Decodable, Sendable {
  let members: [NativeChannelMember]
  let channels: [NativeAuthChannel]

  private enum CodingKeys: String, CodingKey {
    case members, channels
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    members = (try? c.decodeIfPresent([NativeChannelMember].self, forKey: .members)) ?? []
    channels = (try? c.decodeIfPresent([NativeAuthChannel].self, forKey: .channels)) ?? []
  }
}

struct NativeChannelMember: Decodable, Sendable, Identifiable {
  let id: String
  let notificationID: String
  let channel: String
  let source: String
  let senderID: String
  let displayName: String
  let status: String
  let role: String
  let scopes: [String]
  let linkedUsername: String?
  let origin: String
  let updatedAt: Double
  let channelEnabled: Bool

  private enum CodingKeys: String, CodingKey {
    case id, channel, source, status, role, scopes, origin
    case notificationID = "notification_id"
    case senderID = "sender_id"
    case displayName = "display_name"
    case linkedUsername = "linked_username"
    case updatedAt = "updated_at"
    case channelEnabled = "channel_enabled"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
    notificationID = (try? c.decodeIfPresent(String.self, forKey: .notificationID)) ?? ""
    channel = (try? c.decodeIfPresent(String.self, forKey: .channel)) ?? ""
    source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? channel
    senderID = (try? c.decodeIfPresent(String.self, forKey: .senderID)) ?? ""
    displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? ""
    status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "pending"
    role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? "member"
    scopes = (try? c.decodeIfPresent([String].self, forKey: .scopes)) ?? []
    linkedUsername = try? c.decodeIfPresent(String.self, forKey: .linkedUsername)
    origin = (try? c.decodeIfPresent(String.self, forKey: .origin)) ?? "manual"
    updatedAt = (try? c.decodeIfPresent(Double.self, forKey: .updatedAt)) ?? 0
    channelEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .channelEnabled)) ?? true
  }
}

struct NativeAuthChannel: Decodable, Sendable, Identifiable {
  let id: String
  let name: String
  let channel: String
  let enabled: Bool

  var type: String { channel }

  private enum CodingKeys: String, CodingKey {
    case id, name, channel, type, enabled
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
    name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    channel =
      (try? c.decodeIfPresent(String.self, forKey: .channel))
      ?? (try? c.decodeIfPresent(String.self, forKey: .type))
      ?? ""
    enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
  }
}

private struct NativeBindingCodeData: Decodable, Sendable {
  let code: String
  let expiresAt: Double?
  private enum CodingKeys: String, CodingKey {
    case code
    case expiresAt = "expires_at"
  }
}

