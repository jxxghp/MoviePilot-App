import Foundation
import ImageIO
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import PhotosUI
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
  let onSelectLanguage: (AppLanguage) -> Void
  let onSwitchServer: () -> Void
  let onLogout: () -> Void

  @State private var downloaderCount: Int?
  @State private var mediaServerCount: Int?
  @State private var cacheBytes: Int64 = 0
  @State private var showsNotificationSettings = false
  @State private var showsWidgetSettings = false
  @State private var showsPasskeySettings = false
  @State private var showsTVPairing = false
  @State private var showsGitHubAuthorization = false
  @State private var showsServerUpdate = false
  @State private var showsClientUpdate = false
  @State private var serverUpdateStatus: NativeSystemUpdateStatus?
  @State private var showsClearCacheConfirm = false
  @State private var showsLogoutConfirm = false
  @State private var cacheClearedNotice = false
  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @AppStorage("nativeV2.showFloatingAssistant") private var showFloatingAssistant = true
  @AppStorage("nativeV2.playback.aspectFill") private var playbackAspectFill = false
  @AppStorage("nativeV2.playback.defaultRate") private var playbackDefaultRate = 1.0
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @ObservedObject private var petStore: NativeAgentPetStore

  /// 初始化设置中心，并在当前管理员会话内复用设置摘要。
  init(
    session: NativeSession,
    snapshot: NativeSessionSnapshot,
    currentLanguage: AppLanguage,
    onNavigate: @escaping (NativeWorkspaceDestination) -> Void,
    onSelectLanguage: @escaping (AppLanguage) -> Void,
    onSwitchServer: @escaping () -> Void,
    onLogout: @escaping () -> Void
  ) {
    self.session = session
    self.snapshot = snapshot
    self.currentLanguage = currentLanguage
    self.onNavigate = onNavigate
    self.onSelectLanguage = onSelectLanguage
    self.onSwitchServer = onSwitchServer
    self.onLogout = onLogout
    _petStore = ObservedObject(wrappedValue: NativeAgentPetStore.shared(for: session))
    if snapshot.user.isSuperuser,
      let cached: NativeSettingsHubOverviewCache = NativePageDataCache.shared.get(
        NativeSettingsHubOverviewCache.cacheKey, session: session)
    {
      _downloaderCount = State(initialValue: cached.downloaderCount)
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
            mediaPipelineSection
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
        _ = await policyStore.fetchLatestPolicy()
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
    .sheet(isPresented: $showsTVPairing) {
      NativeTVPairingSheet(session: session, snapshot: snapshot).nativeAdaptiveSheetSizing()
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

  private var mediaPipelineSection: some View {
    settingsGroup(t("媒体链路")) {
      if policyStore.isResourceSearchEnabled {
        navRow(
          title: t("订阅与搜索"), subtitle: t("站点范围 · 规则组"), symbol: "magnifyingglass.circle",
          id: "native-settings-subscribe-search"
        ) { onNavigate(.subscribeSearchSettings) }
        settingsRowDivider
        navRow(
          title: t("媒体数据源"), subtitle: t("搜索与元数据来源"), symbol: "globe.asia.australia",
          id: "native-settings-media-sources"
        ) { onNavigate(.mediaSourceSettings) }
        settingsRowDivider
        navRow(
          title: t("下载器"), subtitle: downloaderCount.map { t("%d 个", $0) } ?? t("新增与管理"),
          symbol: "arrow.down.circle",
          id: "native-settings-downloaders"
        ) { onNavigate(.downloadersManage) }
        settingsRowDivider
      }
      navRow(
        title: t("媒体服务器"), subtitle: mediaServerCount.map { t("%d 个", $0) } ?? t("新增与管理"),
        symbol: "server.rack",
        id: "native-settings-mediaservers"
      ) { onNavigate(.mediaServersManage) }
      settingsRowDivider
      navRow(
        title: t("整理与目录"), subtitle: t("目录与存储"), symbol: "folder.badge.gearshape",
        id: "native-settings-hub-directories"
      ) { onNavigate(.systemModule(.directories)) }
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

  // MARK: - 3. 分组三：通用偏好

  private var preferencesSection: some View {
    settingsGroup(t("通用偏好")) {
      if snapshot.user.allows(.init(category: .library)) {
        navRow(
          title: t("播放偏好"), subtitle: playbackSummaryText, symbol: "play.rectangle",
          id: "native-settings-playback"
        ) { onNavigate(.playbackSettings) }
        settingsRowDivider
      }
      navRow(
        title: t("主题与外观"), subtitle: appearance.summaryText(language: currentLanguage),
        symbol: "paintpalette",
        id: "native-settings-hub-appearance"
      ) { onNavigate(.appearance) }
      if snapshot.user.allows(.init(category: .agent)),
        petStore.canShowFloatingAssistant
      {
        settingsRowDivider
        HStack(spacing: 14) {
          iconBadge("text.bubble")
          Toggle(
            isOn: Binding(
              get: { petStore.canShowFloatingAssistant && showFloatingAssistant },
              set: { next in
                guard petStore.canShowFloatingAssistant else { return }
                showFloatingAssistant = next
              }
            )
          ) {
            Text(t("悬浮智能助手"))
              .font(.body)
              .foregroundStyle(.primary)
          }
          .tint(appearance.accentColor)
          .accessibilityIdentifier("native-settings-hub-floating-assistant")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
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
          title: t("服务器更新"),
          subtitle: serverUpdateStatus?.entrySummary(
            resourceSearchEnabled: policyStore.isResourceSearchEnabled, language: currentLanguage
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
      navRow(
        title: t("连接电视端"), subtitle: t("扫一扫免密授权电视端"), symbol: "tv",
        id: "native-settings-tv-pairing"
      ) { showsTVPairing = true }
      settingsRowDivider
      navRow(
        title: t("渠道授权"),
        subtitle: snapshot.user.isSuperuser ? t("审批与个人绑定码") : t("个人渠道绑定码"),
        symbol: "person.badge.key",
        id: "native-settings-channel-auth"
      ) { onNavigate(.membersAndAuth(.channelAuth)) }
      settingsRowDivider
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
    guard snapshot.user.isSuperuser else { return }
    let cacheKey = NativeSettingsHubOverviewCache.cacheKey
    let cached: NativeSettingsHubOverviewCache? = NativePageDataCache.shared.get(
      cacheKey, session: session)
    if !forceRefresh, let cached, cached.downloaderCount != nil || cached.mediaServerCount != nil {
      downloaderCount = cached.downloaderCount
      mediaServerCount = cached.mediaServerCount
      return
    }
    let allowResourceSearchFetch = policyStore.isResourceSearchEnabled
    async let dlTask: [NativeDownloaderConf]? = {
      guard allowResourceSearchFetch else { return nil }
      guard let ep = try? APIEndpoint(path: ["system", "setting", "Downloaders"]) else {
        return nil
      }
      return try? await session.request(
        ep, as: NativeSettingBox<[NativeDownloaderConf]>.self, requiring: .init(category: .admin)
      ).value.value
    }()
    async let msTask: [NativeMediaServerConf]? = {
      guard let ep = try? APIEndpoint(path: ["system", "setting", "MediaServers"]) else {
        return nil
      }
      return try? await session.request(
        ep, as: NativeSettingBox<[NativeMediaServerConf]>.self, requiring: .init(category: .admin)
      ).value.value
    }()

    let (dls, mss) = await (dlTask, msTask)
    guard !Task.isCancelled else { return }
    if let dls { downloaderCount = dls.count }
    if let mss { mediaServerCount = mss.count }

    NativePageDataCache.shared.set(
      NativeSettingsHubOverviewCache(
        storage: cached?.storage,
        siteCount: cached?.siteCount,
        userCount: cached?.userCount,
        pendingAuthCount: cached?.pendingAuthCount ?? 0,
        approvedAuthCount: cached?.approvedAuthCount ?? 0,
        downloaderCount: downloaderCount,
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
  var showsNavigationTitle: Bool = true

  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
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
    .navigationTitle(showsNavigationTitle ? L10n.text("渠道授权") : "")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      if isSuperuser {
        ToolbarItem(placement: .topBarTrailing) {
          HStack(spacing: 14) {
            if !members.isEmpty {
              Button {
                isBatchMode.toggle()
                if !isBatchMode { selectedMemberIDs.removeAll() }
              } label: {
                Image(systemName: isBatchMode ? "checkmark" : "checklist")
              }
              .tint(isBatchMode ? appearance.accentColor : .primary)
              .accessibilityLabel(isBatchMode ? L10n.text("退出批量管理") : L10n.text("批量管理"))
              .accessibilityIdentifier("native-auth-batch-toggle")
            }
            Button {
              showsCreateSheet = true
            } label: {
              Image(systemName: "plus")
            }
            .tint(.primary)
            .disabled(channels.isEmpty)
            .accessibilityLabel(L10n.text("新增渠道授权"))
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
                    let visibleScopes =
                      policyStore.isResourceSearchEnabled
                      ? member.scopes : member.scopes.filter { $0 != "search" }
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
      policyStore.isResourceSearchEnabled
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
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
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
              let editableScopes =
                policyStore.isResourceSearchEnabled
                ? ["search", "subscribe", "download", "schedule"]
                : ["subscribe", "download", "schedule"]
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
      .navigationTitle(L10n.text("新增渠道授权"))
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
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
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
              let editableScopes =
                policyStore.isResourceSearchEnabled
                ? ["search", "subscribe", "download", "schedule"]
                : ["subscribe", "download", "schedule"]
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
      .navigationTitle(L10n.text("审批与权限"))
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
        Text(
          policyStore.isResourceSearchEnabled
            ? "授予管理员角色后，该渠道成员将拥有搜索、订阅、下载与定时任务的全部权限。"
            : "授予管理员角色后，该渠道成员将拥有订阅、下载与定时任务的全部权限。"
        )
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

// MARK: - 2. 订阅与搜索设置页（站点范围 + 规则组 + 订阅模式）

/// 两个设置入口共用同一音乐范围，旧服务端或读取失败时不产生可写草稿。
struct NativeMusicSiteScope: Sendable {
  let available: Set<Int>
  let search: Set<Int>?
  let subscribe: Set<Int>?

  /// 分别读取两类音乐站点，旧版本缺少订阅配置时仍可维护搜索范围。
  @MainActor private static func selection(_ key: String, session: NativeSession) async -> Set<Int>?
  {
    do {
      let endpoint = try APIEndpoint(path: ["system", "setting", key])
      let value = try await session.request(
        endpoint, as: NativeSettingValue<[Int]>.self, requiring: .init(category: .admin)
      ).value.value
      return Set(value ?? [])
    } catch {
      return nil
    }
  }

  /// 两种范围共享同一份音乐站点目录，读取失败时不开放写入。
  @MainActor static func load(session: NativeSession, enabled: Bool) async -> Self? {
    guard enabled else { return nil }
    do {
      let catalog = try APIEndpoint(path: ["site", "media", "music"])
      async let search = selection("MusicIndexerSites", session: session)
      async let subscribe = selection("MusicRssSites", session: session)
      let sites = try await session.request(
        catalog, as: [NativeSimpleSiteOption].self, requiring: .init(category: .admin)
      ).value
      return await Self(
        available: Set(sites.filter(\.isActive).map(\.id)), search: search, subscribe: subscribe)
    } catch {
      return nil
    }
  }
}

/// 订阅与搜索配置页，音乐规则入口随服务端全局策略显隐。
@MainActor
struct NativeSubscribeSearchSettingsPage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var allSites: [NativeSimpleSiteOption] = []
  @State private var allRuleGroups: [String] = []
  @State private var rssSites: Set<Int> = []
  @State private var indexerSites: Set<Int> = []
  @State private var musicSiteIDs: Set<Int>?
  @State private var musicIndexerSites: Set<Int> = []
  @State private var musicRssSites: Set<Int> = []
  @State private var musicRssLoaded = false
  @State private var musicSearchLoaded = false
  @State private var subscribeRuleGroups: Set<String> = []
  @State private var bestVersionRuleGroups: Set<String> = []
  @State private var searchRuleGroups: Set<String> = []
  @State private var policy = NativeSubscriptionPolicy()
  @State private var strategy = "smart"
  @State private var editingDefaultRuleType: String?
  @State private var isLoading = false
  @State private var writeState = NativeSettingsWriteState()
  @State private var isSaving = false
  @State private var feedback: (isError: Bool, text: String)?

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          if let feedback {
            CinematicPanel(padding: 12) {
              HStack(spacing: 8) {
                Image(
                  systemName: feedback.isError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback.text).font(.subheadline.weight(.medium))
                Spacer()
                if feedback.isError && !hasChanges {
                  Button("重试") { Task { await loadAll(force: true) } }
                    .disabled(isLoading || isSaving)
                    .accessibilityIdentifier("native-settings-subscribe-retry")
                }
              }
            }
          }

          if isLoading || (!writeState.isLoaded && feedback == nil) {
            NativeCardListSkeletonView(count: 3, style: .formPanel)
              .transition(.opacity)
          } else if writeState.isLoaded {
            // 站点范围
            VStack(alignment: .leading, spacing: 10) {
              Text("站点范围").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  NavigationLink {
                    NativeSiteScopePickerView(
                      session: session, title: "订阅站点范围", sites: allSites, selection: $rssSites)
                  } label: {
                    pickerRow(
                      "订阅站点", value: rssSites.isEmpty ? "全部启用站点" : "已选 \(rssSites.count) 站")
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-settings-rss-sites")
                  CinematicFormDivider()
                  NavigationLink {
                    NativeSiteScopePickerView(
                      session: session, title: "搜索站点范围", sites: allSites,
                      selection: $indexerSites)
                  } label: {
                    pickerRow(
                      "搜索站点",
                      value: indexerSites.isEmpty ? "全部启用站点" : "已选 \(indexerSites.count) 站")
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-settings-indexer-sites")
                  if policyStore.isMusicEnabled, musicSearchLoaded, let musicSiteIDs {
                    CinematicFormDivider()
                    NavigationLink {
                      NativeSiteScopePickerView(
                        session: session, title: "音乐搜索站点",
                        sites: allSites.filter { musicSiteIDs.contains($0.id) },
                        selection: $musicIndexerSites)
                    } label: {
                      pickerRow(
                        "音乐搜索站点",
                        value: musicIndexerSites.isEmpty
                          ? "全部音乐站点" : "已选 \(musicIndexerSites.count) 站")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("native-settings-music-indexer-sites")
                  }
                  if policyStore.isMusicEnabled, musicRssLoaded, let musicSiteIDs {
                    CinematicFormDivider()
                    NavigationLink {
                      NativeSiteScopePickerView(
                        session: session, title: "音乐订阅站点",
                        sites: allSites.filter { musicSiteIDs.contains($0.id) },
                        selection: $musicRssSites)
                    } label: {
                      pickerRow(
                        "音乐订阅站点",
                        value: musicRssSites.isEmpty
                          ? "全部音乐站点" : "已选 \(musicRssSites.count) 站")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("native-settings-music-rss-sites")
                  }
                }
              }
            }

            // 优先级规则组
            VStack(alignment: .leading, spacing: 10) {
              Text("优先级规则组").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  NavigationLink {
                    NativeStringMultiPickerView(
                      title: "订阅规则组", options: allRuleGroups, selection: $subscribeRuleGroups)
                  } label: {
                    pickerRow(
                      "订阅优先级规则",
                      value: subscribeRuleGroups.isEmpty ? "默认" : "\(subscribeRuleGroups.count) 组")
                  }
                  .buttonStyle(.plain)
                  CinematicFormDivider()
                  NavigationLink {
                    NativeStringMultiPickerView(
                      title: "洗版规则组", options: allRuleGroups, selection: $bestVersionRuleGroups)
                  } label: {
                    pickerRow(
                      "洗版优先级规则",
                      value: bestVersionRuleGroups.isEmpty
                        ? "默认" : "\(bestVersionRuleGroups.count) 组")
                  }
                  .buttonStyle(.plain)
                  CinematicFormDivider()
                  NavigationLink {
                    NativeStringMultiPickerView(
                      title: "搜索规则组", options: allRuleGroups, selection: $searchRuleGroups)
                  } label: {
                    pickerRow(
                      "搜索优先级规则",
                      value: searchRuleGroups.isEmpty ? "默认" : "\(searchRuleGroups.count) 组")
                  }
                  .buttonStyle(.plain)
                }
              }
            }

            // 默认订阅规则（电影 / 电视剧 / 音乐）
            VStack(alignment: .leading, spacing: 10) {
              Text("默认订阅规则").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  Button {
                    editingDefaultRuleType = "电影"
                  } label: {
                    pickerRow("电影默认订阅规则", value: "画质与过滤预设")
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-settings-default-rule-movie")
                  CinematicFormDivider()
                  Button {
                    editingDefaultRuleType = "电视剧"
                  } label: {
                    pickerRow("电视剧默认订阅规则", value: "画质与洗版预设")
                  }
                  .buttonStyle(.plain)
                  .accessibilityIdentifier("native-settings-default-rule-tv")
                  if policyStore.isMusicEnabled {
                    CinematicFormDivider()
                    Button {
                      editingDefaultRuleType = "音乐"
                    } label: {
                      pickerRow("音乐默认订阅规则", value: "音质与码率预设")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("native-settings-default-rule-music")
                  }
                }
              }
            }

            subscriptionPolicyPanel
            searchPolicyPanel
          }
        }
        .disabled(isSaving)
        .frame(maxWidth: 740, alignment: .leading)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .refreshable { await loadAll(force: true) }
      .modifier(NativeSoftTopScrollEdge())
    }
    .navigationTitle(L10n.text("订阅与搜索"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          Task { await saveAll() }
        } label: {
          if isSaving {
            ProgressView().controlSize(.small).tint(.primary)
          } else {
            Text("保存").fontWeight(.semibold)
          }
        }
        .tint(.primary)
        .disabled(isSaving || isLoading || !hasChanges)
        .accessibilityIdentifier("native-settings-subscribe-save")
      }
    }
    .sheet(
      isPresented: Binding(
        get: {
          editingDefaultRuleType != nil
            && (policyStore.isMusicEnabled || editingDefaultRuleType != "音乐")
        },
        set: { if !$0 { editingDefaultRuleType = nil } }
      )
    ) {
      if let ruleType = editingDefaultRuleType {
        NativeSubscribeEditorSheet(session: session, defaultMediaType: ruleType) {
          feedback = (false, "\(ruleType)默认订阅规则已保存。")
        }
        .nativeAdaptiveSheetSizing()
      }
    }
    .task { await loadAll(force: false) }
  }

  /// 定时搜索关闭时隐藏周期，用户仍可直接修改普通订阅的补全策略。
  private var subscriptionPolicyPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("订阅与刷新").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        .padding(.horizontal, 8)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          policyMenu("订阅模式", selection: $policy.mode, options: ["spider", "rss"], id: "mode") {
            ["spider": "自动", "rss": "RSS 订阅"][$0] ?? $0
          }
          CinematicFormDivider()
          policyMenu(
            "刷新周期", selection: $policy.refreshMinutes,
            options: [5, 10, 20, 30, 60, 720, 1440], id: "refresh"
          ) { "\($0) 分钟" }
          CinematicFormDivider()
          policyMenu(
            "补全搜索策略", selection: $strategy,
            options: ["smart", "full", "single_page"], id: "strategy"
          ) {
            ["smart": "智能", "full": "全量", "single_page": "单页"][$0] ?? $0
          }
          CinematicFormDivider()
          policyToggle("定时搜索", selection: $policy.timedSearch, id: "timed")
          if policy.timedSearch {
            CinematicFormDivider()
            policyMenu("搜索周期", selection: $policy.searchHours, options: [24, 72, 168], id: "hours")
            {
              "\($0) 小时"
            }
          }
          CinematicFormDivider()
          policyToggle("检查本地媒体库", selection: $policy.checkLibrary, id: "library")
        }
      }
      Text("洗版订阅始终使用全量搜索").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
    }
  }

  /// 搜索和下载项与订阅页其它分组采用相同的外边距和行高。
  private var searchPolicyPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("搜索与下载").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        .padding(.horizontal, 8)
      CinematicPanel(padding: 0) {
        VStack(spacing: 0) {
          HStack {
            Text("下载标签").fixedSize()
            TextField("MOVIEPILOT", text: $policy.torrentTag)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .multilineTextAlignment(.trailing)
              .accessibilityIdentifier("native-policy-tag")
          }.padding(.horizontal, 16).frame(minHeight: 56)
          CinematicFormDivider()
          policyToggle("多名称搜索", selection: $policy.multipleNames, id: "names")
          CinematicFormDivider()
          policyToggle("下载站点字幕", selection: $policy.downloadSubtitle, id: "subtitle")
        }
      }
    }
  }

  /// 选项绑定原始标识，已有自定义值可以保留到用户明确改选。
  private func policyMenu<Value: Hashable>(
    _ title: String, selection: Binding<Value>,
    options: [Value], id: String, label: @escaping (Value) -> String
  ) -> some View {
    Menu {
      ForEach(options, id: \.self) { option in
        Button {
          selection.wrappedValue = option
        } label: {
          if selection.wrappedValue == option {
            Label(label(option), systemImage: "checkmark")
          } else {
            Text(label(option))
          }
        }
      }
    } label: {
      pickerRow(title, value: label(selection.wrappedValue))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("native-policy-\(id)")
  }

  /// 为可独立保存的环境开关提供统一的点击区域和可访问性标识。
  private func policyToggle(_ title: String, selection: Binding<Bool>, id: String) -> some View {
    Toggle(title, isOn: selection).tint(appearance.accentColor)
      .padding(.horizontal, 16).frame(minHeight: 56)
      .accessibilityIdentifier("native-policy-\(id)")
  }

  /// 显示当前草稿的选择摘要，具体编辑在子选择页中完成。
  private func pickerRow(_ title: String, value: String) -> some View {
    HStack {
      Text(title).font(.body).foregroundStyle(.primary)
      Spacer()
      Text(value).font(.subheadline).foregroundStyle(.secondary)
      Image(systemName: "chevron.right")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary.opacity(0.55))
    }
    .padding(.horizontal, 16).padding(.vertical, 14)
    .frame(minHeight: 56)
    .contentShape(Rectangle())
  }

  /// 将表单草稿转换为稳定排序的值，仅用于与成功读取的基线比较。
  private var draftValues: [String: JSONValue] {
    var values: [String: JSONValue] = [
      "RssSites": .array(rssSites.sorted().map { .number(Double($0)) }),
      "IndexerSites": .array(indexerSites.sorted().map { .number(Double($0)) }),
      "SubscribeFilterRuleGroups": .array(subscribeRuleGroups.sorted().map(JSONValue.string)),
      "BestVersionFilterRuleGroups": .array(bestVersionRuleGroups.sorted().map(JSONValue.string)),
      "SearchFilterRuleGroups": .array(searchRuleGroups.sorted().map(JSONValue.string)),
      "SubscribeSearchStrategy": .string(strategy),
    ]
    values.merge(policy.values) { _, latest in latest }
    if policyStore.isMusicEnabled, musicRssLoaded {
      values["MusicRssSites"] = .array(musicRssSites.sorted().map { .number(Double($0)) })
    }
    if policyStore.isMusicEnabled, musicSearchLoaded {
      values["MusicIndexerSites"] = .array(musicIndexerSites.sorted().map { .number(Double($0)) })
    }
    return values
  }

  /// 未读取到基线或用户未改动字段时，不开放保存。
  private var pendingChanges: [String: JSONValue] {
    writeState.pendingChanges(in: draftValues).filter { key, _ in
      key != "SUBSCRIBE_SEARCH_INTERVAL" || policy.timedSearch
    }
  }

  /// 隐藏的周期不触发保存。
  private var hasChanges: Bool { !pendingChanges.isEmpty }

  /// 全部必需请求成功后才同步表单；返回子页及读取失败均不覆盖尚未保存的草稿。
  private func loadAll(force: Bool) async {
    guard !isLoading, !isSaving, force || !writeState.isLoaded else { return }
    guard !hasChanges else {
      feedback = (true, "请先保存当前修改，再刷新设置。")
      return
    }
    isLoading = true
    defer { isLoading = false }
    do {
      let sitesEndpoint = try APIEndpoint(path: ["site"], trailingSlash: true)
      let groupsEndpoint = try APIEndpoint(
        path: ["rule", "groups"], query: [URLQueryItem(name: "include_usage", value: "false")])
      let envEndpoint = try APIEndpoint(path: ["system", "env"])
      async let sitesTask = session.request(
        sitesEndpoint, as: [NativeSimpleSiteOption].self, requiring: .init(category: .admin)
      ).value
      async let groupsTask = session.request(
        groupsEndpoint, as: NativeRuleGroupNamesBox.self, requiring: .init(category: .discovery)
      ).value.names
      async let rssTask = readSetting("RssSites", as: [Int].self)
      async let idxTask = readSetting("IndexerSites", as: [Int].self)
      async let musicTask = NativeMusicSiteScope.load(
        session: session, enabled: policyStore.isMusicEnabled)
      async let subGrpTask = readSetting("SubscribeFilterRuleGroups", as: [String].self)
      async let bestGrpTask = readSetting("BestVersionFilterRuleGroups", as: [String].self)
      async let schGrpTask = readSetting("SearchFilterRuleGroups", as: [String].self)
      async let strategyTask = readSetting("SubscribeSearchStrategy", as: String.self)
      async let envTask = session.request(
        envEndpoint, as: NativeSubscriptionPolicy.self, requiring: .init(category: .admin)
      ).value
      let (sites, groups, rss, idx, sg, bg, scg, env) = try await (
        sitesTask, groupsTask, rssTask, idxTask, subGrpTask, bestGrpTask, schGrpTask, envTask
      )
      let loadedStrategy = try await strategyTask ?? "smart"
      guard !loadedStrategy.isEmpty, !env.mode.isEmpty, env.refreshMinutes > 0, env.searchHours > 0
      else {
        throw CocoaError(.coderInvalidValue)
      }
      let music = await musicTask
      try Task.checkCancellation()
      musicSiteIDs = music?.available
      musicSearchLoaded = music?.search != nil
      musicRssLoaded = music?.subscribe != nil
      musicIndexerSites = music?.search ?? []
      musicRssSites = music?.subscribe ?? []
      allSites = sites.filter(\.isActive)
      allRuleGroups = groups
      rssSites = Set(rss ?? [])
      indexerSites = Set(idx ?? [])
      subscribeRuleGroups = Set(sg ?? [])
      bestVersionRuleGroups = Set(bg ?? [])
      searchRuleGroups = Set(scg ?? [])
      policy = env
      strategy = loadedStrategy
      writeState.load(draftValues)
      feedback = nil
    } catch is CancellationError {
      return
    } catch {
      feedback = (true, "读取订阅与搜索设置失败，当前修改已保留，请重试。")
    }
  }

  /// 显式 null 代表未配置；网络、权限、缺键及类型错误继续抛出，不能降级为空配置。
  private func readSetting<T: Decodable & Sendable>(_ key: String, as type: T.Type) async throws
    -> T?
  {
    let endpoint = try APIEndpoint(path: ["system", "setting", key])
    return try await session.request(
      endpoint, as: NativeSettingValue<T>.self, requiring: .init(category: .admin)
    ).value.value
  }

  /// 只保存有基线的修改项，每项成功即推进基线；失败项保留原草稿供重试。
  private func saveAll() async {
    guard !isSaving, !isLoading, hasChanges else { return }
    let changes = pendingChanges
    let environment = policy.values
    let fields =
      [
        "RssSites", "IndexerSites", "MusicIndexerSites", "MusicRssSites",
        "SubscribeFilterRuleGroups", "BestVersionFilterRuleGroups",
        "SearchFilterRuleGroups", "SubscribeSearchStrategy",
      ] + environment.keys.sorted()
    let state = writeState
    isSaving = true
    defer { isSaving = false }
    var savedCount = 0
    do {
      try await state.save(draft: changes, fields: fields) { key, value in
        if environment[key] != nil {
          let body = try JSONEncoder().encode([key: value])
          let endpoint = try APIEndpoint(path: ["system", "env"], method: .post, body: body)
          try await session.perform(endpoint, requiring: .init(category: .admin))
        } else {
          try await postSetting(key, value: value)
        }
      } confirm: { key, value in
        writeState.confirmSaved(key: key, value: value)
        savedCount += 1
      }
      feedback = (false, "已保存订阅与搜索设置。")
    } catch {
      feedback = (
        true,
        savedCount > 0
          ? "已保存 \(savedCount) 项，其余设置保存失败，修改已保留，请再次保存。"
          : "保存失败，修改已保留，请再次保存。"
      )
    }
  }

  /// 提交单项变更并保留后端失败语义，不能将业务失败响应当作成功。
  private func postSetting(_ key: String, value: JSONValue) async throws {
    let body = try JSONEncoder().encode(value)
    let endpoint = try APIEndpoint(path: ["system", "setting", key], method: .post, body: body)
    try await session.perform(endpoint, requiring: .init(category: .admin))
  }
}

// MARK: - 2.5 独立媒体数据源设置页（动态读取后端已启用数据源 + 优先级排序）

/// 媒体来源选择与排序页，隐藏音乐时保留完整来源偏好。
@MainActor
struct NativeMediaSourceSettingsPage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession

  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var availableChoices: [NativeBrandChoiceItem] = []
  @State private var orderedSelection: [String] = []
  @State private var isLoading = false
  @State private var writeState = NativeSettingsWriteState()
  @State private var isSaving = false
  @State private var feedback: (isError: Bool, text: String)?

  /// 后端实际启用的媒体数据源目录记录。
  struct BackendMediaSourceRecord: Decodable, Sendable {
    let name: String?
    let mediaSource: String
    let mediaTypes: [String]?
    private enum CodingKeys: String, CodingKey {
      case name
      case mediaSource = "media_source"
      case mediaTypes = "media_types"
    }
  }

  private static let builtInPresets: [String: NativeBrandChoiceItem] = Dictionary(
    uniqueKeysWithValues: [
      NativeBrandChoiceItem(id: "themoviedb", title: "TheMovieDb", subtitle: "全球影视元数据"),
      NativeBrandChoiceItem(id: "douban", title: "豆瓣", subtitle: "中文影评与榜单"),
      NativeBrandChoiceItem(id: "bangumi", title: "Bangumi", subtitle: "番剧与动画索引"),
      NativeBrandChoiceItem(id: "anilist", title: "AniList", subtitle: "全球番剧与动画数据"),
      NativeBrandChoiceItem(id: "imdb", title: "IMDb", subtitle: "全球影视评分与资料"),
      NativeBrandChoiceItem(id: "tvdb", title: "TVDB", subtitle: "剧集分集与元数据"),
      NativeBrandChoiceItem(id: "musicbrainz", title: "MusicBrainz", subtitle: "音乐专辑与曲目"),
      NativeBrandChoiceItem(id: "theaudiodb", title: "TheAudioDB", subtitle: "音乐艺人、专辑与封面"),
      NativeBrandChoiceItem(id: "doubanmusic", title: "豆瓣音乐", subtitle: "中文音乐专辑与评分"),
    ].map { ($0.id, $0) })

  /// 展示源目录仅包含当前策略允许的来源，隐藏设置仍保留在草稿中。
  private var visibleChoices: [NativeBrandChoiceItem] {
    availableChoices.filter { policyStore.policy.allowsMediaSource($0.id) }
  }

  /// 使用可见来源计算数量和排序，避免空白行及隐藏来源计数。
  private var visibleSelection: [String] {
    orderedSelection.filter { id in visibleChoices.contains { $0.id == id } }
  }

  /// 修改可见勾选项时保留音乐关闭期间隐藏的数据源配置。
  private var selectionSetBinding: Binding<Set<String>> {
    Binding(
      get: { Set(visibleSelection) },
      set: { nextSet in
        var updated = orderedSelection.filter { id in
          nextSet.contains(id) || !visibleChoices.contains(where: { $0.id == id })
        }
        for choice in availableChoices
        where nextSet.contains(choice.id) && !updated.contains(choice.id) {
          updated.append(choice.id)
        }
        orderedSelection = updated
      }
    )
  }

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let feedback {
            CinematicPanel(padding: 12) {
              HStack(spacing: 8) {
                Image(
                  systemName: feedback.isError
                    ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(feedback.isError ? NativeTheme.warning : NativeTheme.success)
                Text(feedback.text).font(.subheadline.weight(.medium))
                Spacer()
                if feedback.isError && !hasChanges {
                  Button("重试") { Task { await load(force: true) } }
                    .disabled(isLoading || isSaving)
                    .accessibilityIdentifier("native-settings-media-source-retry")
                }
              }
            }
          }

          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text("媒体搜索数据源")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
              Spacer()
              if isLoading {
                NativeSkeletonBlock(width: 52, height: 12, cornerRadius: 5)
                  .nativeSkeletonShimmer()
              } else {
                Text(visibleSelection.isEmpty ? "未选择" : "已选 \(visibleSelection.count) 个")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
            .padding(.horizontal, 8)

            if isLoading {
              NativeCardListSkeletonView(count: 4, style: .iconRow, spacing: 10)
                .transition(.opacity)
            } else if writeState.isLoaded {
              NativeBrandMultiOptionGrid(
                kind: .mediaSource,
                items: visibleChoices,
                selection: selectionSetBinding,
                columns: 1
              )
            }

            Text("仅展示后端已启用的媒体数据源模块；关闭或启用内置模块请在高级设置中调整。")
              .font(.caption)
              .foregroundStyle(.secondary)
              .padding(.horizontal, 8)
          }

          if !isLoading && visibleSelection.count > 1 {
            VStack(alignment: .leading, spacing: 10) {
              Text("搜索优先级顺序")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  ForEach(Array(visibleSelection.enumerated()), id: \.element) { idx, sourceID in
                    if idx > 0 { CinematicFormDivider() }
                    let title =
                      availableChoices.first(where: { $0.id == sourceID })?.title ?? sourceID
                    HStack(spacing: 12) {
                      Text("\(idx + 1)")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(appearance.accentColor)
                        .frame(width: 22, height: 22)
                        .background(appearance.accentColor.opacity(0.14), in: Circle())
                      NativeBrandIcon(
                        kind: .mediaSource, type: sourceID, size: 28, cornerRadius: 8)
                      Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                      Spacer()
                      HStack(spacing: 4) {
                        Button {
                          guard idx > 0 else { return }
                          moveVisibleSource(sourceID, offset: -1)
                        } label: {
                          Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(idx > 0 ? Color.primary : Color.secondary.opacity(0.3))
                        .disabled(idx == 0)

                        Button {
                          guard idx < visibleSelection.count - 1 else { return }
                          moveVisibleSource(sourceID, offset: 1)
                        } label: {
                          Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(
                          idx < visibleSelection.count - 1
                            ? Color.primary : Color.secondary.opacity(0.3)
                        )
                        .disabled(idx >= visibleSelection.count - 1)
                      }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                  }
                }
              }
            }
          }
        }
        .disabled(isSaving || isLoading)
        .frame(maxWidth: 740, alignment: .leading)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .modifier(NativeSoftTopScrollEdge())
    }
    .navigationTitle(L10n.text("媒体数据源"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          Task { await save() }
        } label: {
          if isSaving {
            ProgressView().controlSize(.small).tint(.primary)
          } else {
            Text("保存").fontWeight(.semibold)
          }
        }
        .tint(.primary)
        .disabled(isSaving || isLoading || !hasChanges)
        .accessibilityIdentifier("native-settings-media-source-save")
      }
    }
    .task { await load(force: false) }
  }

  /// 调整可见来源的相邻优先级，隐藏来源位置及配置保持不变。
  private func moveVisibleSource(_ id: String, offset: Int) {
    guard let visibleIndex = visibleSelection.firstIndex(of: id),
      visibleSelection.indices.contains(visibleIndex + offset),
      let first = orderedSelection.firstIndex(of: id),
      let second = orderedSelection.firstIndex(of: visibleSelection[visibleIndex + offset])
    else { return }
    orderedSelection.swapAt(first, second)
  }

  /// 保留完整来源顺序作为草稿基线，关闭音乐不会把隐藏来源识别为删除。
  private var draftValues: [String: JSONValue] {
    ["SEARCH_SOURCE": .string(orderedSelection.joined(separator: ","))]
  }

  /// 未成功读取目录和设置时，不开放编辑或写回。
  private var hasChanges: Bool { !writeState.pendingChanges(in: draftValues).isEmpty }

  /// 目录和完整持久设置必须同时成功；读取失败保留原草稿并提供显式重试。
  private func load(force: Bool) async {
    guard !isLoading, !isSaving, force || !writeState.isLoaded else { return }
    guard !hasChanges else {
      feedback = (true, "请先保存当前修改，再刷新设置。")
      return
    }
    isLoading = true
    defer { isLoading = false }
    do {
      let sourceEndpoint = try APIEndpoint(path: ["media", "source"])
      let settingEndpoint = try APIEndpoint(path: ["system", "setting", "SEARCH_SOURCE"])
      async let activeTask = session.request(
        sourceEndpoint, as: [BackendMediaSourceRecord].self
      ).value
      async let settingTask = session.request(
        settingEndpoint, as: NativeSettingValue<String>.self, requiring: .init(category: .admin)
      ).value.value
      let (activeSources, rawSetting) = try await (activeTask, settingTask)
      try Task.checkCancellation()
      var seen: Set<String> = []
      var resolved: [NativeBrandChoiceItem] = []
      for record in activeSources {
        let id = record.mediaSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !id.isEmpty, seen.insert(id).inserted else { continue }
        let preset = Self.builtInPresets[id]
        let backendName = record.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = !backendName.isEmpty ? backendName : (preset?.title ?? id)
        let types = (record.mediaTypes ?? []).filter { !$0.isEmpty }.joined(separator: " · ")
        let subtitle = preset?.subtitle ?? (types.isEmpty ? "扩展数据源" : types)
        resolved.append(NativeBrandChoiceItem(id: id, title: title, subtitle: subtitle))
      }
      let parsed = (rawSetting ?? "")
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty }
      var unique: [String] = []
      for item in parsed where !unique.contains(item) { unique.append(item) }
      availableChoices = resolved
      orderedSelection = unique
      writeState.load(draftValues)
      feedback = nil
    } catch is CancellationError {
      return
    } catch {
      feedback = (true, "读取媒体数据源失败，当前修改已保留，请重试。")
    }
  }

  /// 后端确认成功后才更新基线和缓存；失败保留选择、顺序及保存入口。
  private func save() async {
    guard !isSaving, !isLoading, hasChanges,
      let value = writeState.pendingChanges(in: draftValues)["SEARCH_SOURCE"]
    else { return }
    isSaving = true
    defer { isSaving = false }
    do {
      let body = try JSONEncoder().encode(value)
      let endpoint = try APIEndpoint(
        path: ["system", "setting", "SEARCH_SOURCE"], method: .post, body: body)
      try await session.perform(endpoint, requiring: .init(category: .admin))
      writeState.confirmSaved(key: "SEARCH_SOURCE", value: value)
      NativePageDataCache.shared.clearAll()
      feedback = (false, "已保存媒体数据源设置。")
    } catch {
      feedback = (true, "保存媒体数据源失败，修改已保留，请再次保存。")
    }
  }
}

/// 使用已加载的启用站点编辑范围，不自行读取或保存未知设置。
@MainActor
private struct NativeSiteScopePickerView: View {
  let session: NativeSession
  let title: String
  let sites: [NativeSimpleSiteOption]
  @Binding var selection: Set<Int>
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          CinematicPanel(padding: 0) {
            VStack(spacing: 0) {
              ForEach(Array(sites.enumerated()), id: \.element.id) { idx, site in
                if idx > 0 { CinematicFormDivider() }
                Button {
                  if selection.contains(site.id) {
                    selection.remove(site.id)
                  } else {
                    selection.insert(site.id)
                  }
                } label: {
                  HStack(spacing: 12) {
                    NativeSiteIconView(session: session, siteID: site.id, size: 28, active: true)
                    Text(site.name).font(.subheadline).foregroundStyle(.primary)
                    Spacer()
                    if selection.contains(site.id) {
                      Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.accentColor)
                    }
                  }
                  .padding(.horizontal, 15).padding(.vertical, 11)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("native-settings-site-\(site.id)")
              }
            }
          }
        }
        .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 14)
      }
      .scrollIndicators(.hidden)
    }
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(selection.isEmpty ? "全选" : "清空") {
          if selection.isEmpty { selection = Set(sites.map(\.id)) } else { selection.removeAll() }
        }
        .tint(.primary)
      }
    }
  }
}

@MainActor
private struct NativeStringMultiPickerView: View {
  let title: String
  let options: [String]
  @Binding var selection: Set<String>
  @ObservedObject private var appearance = NativeAppearanceStore.shared

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if options.isEmpty {
            CinematicPanel(padding: 16) {
              Text("暂无可选项").font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 70)
            }
          } else {
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element) { idx, item in
                  if idx > 0 { CinematicFormDivider() }
                  Button {
                    if selection.contains(item) {
                      selection.remove(item)
                    } else {
                      selection.insert(item)
                    }
                  } label: {
                    HStack {
                      Text(item).font(.subheadline).foregroundStyle(.primary)
                      Spacer()
                      if selection.contains(item) {
                        Image(systemName: "checkmark")
                          .font(.subheadline.weight(.semibold))
                          .foregroundStyle(appearance.accentColor)
                      }
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }
        }
        .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 14)
      }
      .scrollIndicators(.hidden)
    }
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
  }
}

// MARK: - 3. 下载器管理页（全量增删改，iOS 原生分组列表风格）

/// 下载器完整配置列表，读取成功后才开放增删改。
@MainActor
struct NativeDownloadersManagePage: View {
  let session: NativeSession

  @State private var items: [NativeDownloaderConf] = []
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
              Button("重试读取下载器列表") { Task { await load() } }
                .frame(maxWidth: .infinity, minHeight: 60)
            }
          } else if items.isEmpty {
            CinematicPanel(padding: 16) {
              Text("暂无下载器，点击右上角「+」新增 qBittorrent 或 Transmission。")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
            }
          } else {
            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                  if idx > 0 { CinematicFormDivider() }
                  Button {
                    editingIndex = idx
                  } label: {
                    HStack(spacing: 13) {
                      NativeBrandIcon(
                        kind: .downloader, type: item.type, size: 40, cornerRadius: 11)
                      VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                          Text(item.name).font(.body.weight(.semibold)).foregroundStyle(
                            .primary)
                          if item.isDefault {
                            NativeAdaptiveBadge("默认", tint: NativeTheme.brand)
                          }
                        }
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
                  .accessibilityIdentifier("native-downloader-row-\(idx)")
                  .contextMenu {
                    Button(role: .destructive) {
                      pendingDeleteIndex = idx
                    } label: {
                      Label("删除下载器", systemImage: "trash")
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
    .navigationTitle(L10n.text("下载器"))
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
        .accessibilityLabel(L10n.text("新增下载器"))
        .disabled(isLoading || isSaving || !hasLoaded)
      }
    }
    .sheet(isPresented: $showsCreateSheet) {
      NativeDownloaderEditorSheet(session: session, initial: nil) { created in
        await persist(original: nil, draft: created)
      }
    }
    .sheet(
      isPresented: Binding(
        get: { editingIndex != nil },
        set: { if !$0 { editingIndex = nil } })
    ) {
      if let idx = editingIndex, items.indices.contains(idx) {
        NativeDownloaderEditorSheet(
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
      "删除下载器",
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
      Text("确认删除该下载器配置吗？")
    }
    .task { await load() }
  }

  /// 完整读取成功前禁止全量写回，刷新失败时保留列表并提供重试。
  private func load() async {
    guard !isLoading, !isSaving, editingIndex == nil, !showsCreateSheet else { return }
    isLoading = true
    hasLoaded = false
    defer { isLoading = false }
    do {
      items = try await readDownloaders()
      hasLoaded = true
      feedback = nil
    } catch {
      feedback = (true, "读取下载器列表失败。")
    }
  }

  /// 写前重读完整列表，拒绝身份重复或未知的响应。
  private func readDownloaders() async throws -> [NativeDownloaderConf] {
    let ep = try APIEndpoint(path: ["system", "setting", "Downloaders"])
    let values =
      try await session.request(
        ep, as: NativeSettingValue<[NativeDownloaderConf]>.self,
        requiring: .init(category: .admin)
      ).value.value ?? []
    guard NativeDownloaderConf.unique(values) else { throw NativeDownloaderConf.Failure.conflict }
    return values
  }

  /// 仅在目标行与初始快照一致时保存，业务失败保留可重试草稿。
  private func persist(original: NativeDownloaderConf?, draft: NativeDownloaderConf?) async -> Bool
  {
    guard hasLoaded, !isLoading, !isSaving else { return false }
    isSaving = true
    defer { isSaving = false }
    do {
      let rows = try await readDownloaders()
      let next = try NativeDownloaderConf.updating(rows, original: original, draft: draft)
      let body = try JSONEncoder().encode(next)
      let ep = try APIEndpoint(
        path: ["system", "setting", "Downloaders"], method: .post, body: body)
      _ = try await session.request(ep, as: JSONValue.self, requiring: .init(category: .admin))
      items = next
      NativePageDataCache.shared.remove("settingsHub|overview.v2", session: session)
      feedback = (false, draft == nil ? "已删除下载器。" : "已保存下载器。")
      return true
    } catch {
      feedback = (true, "保存下载器失败，请检查名称或刷新后重试。")
      return false
    }
  }
}

/// 下载器类型、连接、专属选项与双向路径映射共用同一份可重试草稿。
@MainActor
private struct NativeDownloaderEditorSheet: View {
  let session: NativeSession
  let initial: NativeDownloaderConf?
  var onDelete: (() -> Void)? = nil
  let onSave: (NativeDownloaderConf) async -> Bool

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @State private var name: String
  @State private var type: String
  @State private var enabled: Bool
  @State private var isDefault: Bool
  @State private var host: String
  @State private var username: String
  @State private var password: String
  @State private var category: Bool
  @State private var sequentail: Bool
  @State private var forceResume: Bool
  @State private var firstLastPiece: Bool
  @State private var apiKey: String
  @State private var qbSuffix: Bool
  @State private var trSuffix: Bool
  @State private var mappings: [DownloaderMapping]
  @State private var storages: [NativeStorageOption] = []
  @State private var saving = false
  @State private var failed = false
  private var usingKey: Bool {
    type == "qbittorrent" && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// 依据已读取的原始配置初始化草稿，保留明确关闭的后缀开关。
  init(
    session: NativeSession, initial: NativeDownloaderConf?,
    onDelete: (() -> Void)? = nil,
    onSave: @escaping (NativeDownloaderConf) async -> Bool
  ) {
    self.session = session
    self.initial = initial
    self.onDelete = onDelete
    self.onSave = onSave
    _name = State(initialValue: initial?.name ?? "")
    _type = State(initialValue: initial?.type ?? "qbittorrent")
    _enabled = State(initialValue: initial?.enabled ?? true)
    _isDefault = State(initialValue: initial?.isDefault ?? false)
    _host = State(initialValue: initial?.configString("host") ?? "")
    _username = State(initialValue: initial?.configString("username") ?? "")
    _password = State(initialValue: initial?.configString("password") ?? "")
    _category = State(initialValue: initial?.configBool("category") ?? false)
    _sequentail = State(initialValue: initial?.configBool("sequentail") ?? false)
    _forceResume = State(initialValue: initial?.configBool("force_resume") ?? false)
    _firstLastPiece = State(initialValue: initial?.configBool("first_last_piece") ?? false)
    _apiKey = State(initialValue: initial?.configString("apikey") ?? "")
    _qbSuffix = State(initialValue: initial?.configBool("incomplete_files_ext") ?? true)
    _trSuffix = State(initialValue: initial?.configBool("rename_partial_files") ?? true)
    _mappings = State(initialValue: initial?.mappings ?? [])
  }

  private static let downloaderChoices: [NativeBrandChoiceItem] = [
    NativeBrandChoiceItem(id: "qbittorrent", title: "qBittorrent"),
    NativeBrandChoiceItem(id: "transmission", title: "Transmission"),
    NativeBrandChoiceItem(id: "rtorrent", title: "rTorrent"),
  ]

  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
              Text("下载器类型")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
              NativeBrandOptionGrid(
                kind: .downloader,
                items: Self.downloaderChoices,
                selection: $type,
                columns: 3
              )
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                rowField("名称", placeholder: "例如：qBittorrent", text: $name)
                CinematicFormDivider()
                Toggle("启用下载器", isOn: $enabled)
                  .font(.body).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
                CinematicFormDivider()
                Toggle("设为默认下载器", isOn: $isDefault)
                  .disabled(!enabled)
                  .onChange(of: enabled) { if !$0 { isDefault = false } }
                  .font(.body).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
              }
            }

            CinematicPanel(padding: 0) {
              VStack(spacing: 0) {
                rowField("服务地址", placeholder: "http://192.168.1.2:8080", text: $host)
                CinematicFormDivider()
                if type == "qbittorrent" {
                  HStack(spacing: 12) {
                    Text("API Key").font(.subheadline)
                    SecureField("可选", text: $apiKey).font(.subheadline).multilineTextAlignment(
                      .trailing
                    )
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                  }.padding(.horizontal, 15).padding(.vertical, 11)
                  CinematicFormDivider()
                }
                rowField("用户名", placeholder: "可选", text: $username).disabled(usingKey)
                CinematicFormDivider()
                HStack(spacing: 12) {
                  Text("密码").font(.subheadline).frame(width: 82, alignment: .leading)
                  SecureField("可选", text: $password)
                    .font(.subheadline).multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 15).padding(.vertical, 11).disabled(usingKey)
              }
            }

            if type == "qbittorrent" {
              CinematicPanel(padding: 0) {
                VStack(spacing: 0) {
                  Toggle("自动分类管理", isOn: $category)
                    .font(.subheadline).tint(appearance.accentColor)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                  CinematicFormDivider()
                  Toggle("顺序下载", isOn: $sequentail)
                    .accessibilityIdentifier("native-downloader-sequentail")
                    .font(.subheadline).tint(appearance.accentColor)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                  CinematicFormDivider()
                  Toggle("强制启动", isOn: $forceResume)
                    .font(.subheadline).tint(appearance.accentColor)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                  CinematicFormDivider()
                  Toggle("优先首尾分块", isOn: $firstLastPiece)
                    .font(.subheadline).tint(appearance.accentColor)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                }
              }
            }

            if type == "qbittorrent" || type == "transmission" {
              CinematicPanel(padding: 14) {
                Toggle(isOn: type == "qbittorrent" ? $qbSuffix : $trSuffix) {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(type == "qbittorrent" ? "未完成文件添加 .!qB" : "未完成文件添加 .part").font(
                      .subheadline)
                    Text("同步到下载器全局设置").font(.caption).foregroundStyle(.secondary)
                  }
                }.tint(appearance.accentColor).accessibilityIdentifier("native-downloader-suffix")
              }
            }
            mappingSection
            if let onDelete {
              CinematicPanel(padding: 0) {
                Button(role: .destructive) {
                  onDelete()
                } label: {
                  Text("删除此下载器")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NativeTheme.danger)
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.plain)
              }
            }
          }
          .padding(.horizontal, CinematicStyle.margin).padding(.vertical, 14)
          .disabled(saving)
        }
        .accessibilityIdentifier("native-downloader-editor-scroll")
        .scrollDismissesKeyboard(.immediately)
      }
      .interactiveDismissDisabled(saving)
      .task { await loadStorageOptions() }
      .alert("保存失败，请检查名称或刷新后重试", isPresented: $failed) {
        Button("好", role: .cancel) {}
      }
      .navigationTitle(initial == nil ? "新增下载器" : "编辑下载器")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("取消") { dismiss() }.disabled(saving)
            .tint(.primary)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("保存") { Task { await save() } }
            .accessibilityIdentifier("native-downloader-save")
            .fontWeight(.semibold).tint(.primary)
            .disabled(
              saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !mappings.allSatisfy(\.valid))
        }
      }
    }
    .nativeGlassSheet()
  }

  /// 保留旧类型和未知实例的前缀，只有显式选择时切换实例。
  private var mappingSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("路径映射").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 6)
      ForEach(mappings.indices, id: \.self) { index in
        mappingPanel(index)
      }
      Button("添加路径映射") { mappings.append(DownloaderMapping()) }.padding(.horizontal, 8)
    }
  }

  /// 路径主体与实例引用分开编辑，允许本地和下载器使用盘符绝对路径。
  private func mappingPanel(_ index: Int) -> some View {
    let row = mappings[index]
    let selected = NativeStorageOption.resolve(row.reference, in: storages)
    return CinematicPanel(padding: 0) {
      VStack(spacing: 0) {
        Menu {
          ForEach(storages) { storage in
            Button(storage.title) {
              mappings[index].prefix = storage.value == "local" ? "" : storage.value + ":"
            }
          }
        } label: {
          HStack {
            Text("存储")
            Spacer()
            Text(storages.first(where: { $0.value == selected })?.title ?? selected)
            Image(systemName: "chevron.up.chevron.down")
          }.font(.subheadline).padding(14)
        }.accessibilityIdentifier("native-downloader-storage-\(index)")
        CinematicFormDivider()
        rowField("存储路径", placeholder: "绝对路径", text: $mappings[index].path)
        CinematicFormDivider()
        rowField("下载器路径", placeholder: "绝对路径", text: $mappings[index].destination)
        if !row.valid { Text("请填写两侧绝对路径").font(.caption).foregroundStyle(.secondary) }
        Button("移除映射", role: .destructive) { mappings.remove(at: index) }.padding(10)
      }
    }
  }

  /// 优先展示已配置实例，目录补足未配置类型，加载失败保留原路径。
  private func loadStorageOptions() async {
    var options: [NativeStorageOption] = []
    if let ep = try? APIEndpoint(path: ["storage", "options"]),
      let values = try? await session.request(ep, as: [NativeStorageOption].self).value
    {
      options = values
    }
    let catalog = await NativeStorageManageAPI.fetchCatalog(session: session)
    for item in catalog where !options.contains(where: { $0.type == item.type }) {
      options.append(NativeStorageOption(value: item.type, title: item.displayName))
    }
    if !Task.isCancelled { storages = options }
  }

  /// 构建类型专属字段，保存未确认时不退出编辑器。
  private func save() async {
    guard !saving else { return }
    saving = true
    defer { saving = false }
    let fields: [String: JSONValue] = [
      "host": .string(host.trimmingCharacters(in: .whitespacesAndNewlines)),
      "username": .string(username.trimmingCharacters(in: .whitespacesAndNewlines)),
      "password": .string(password),
      "apikey": .string(apiKey.trimmingCharacters(in: .whitespacesAndNewlines)),
      "category": .bool(category), "sequentail": .bool(sequentail),
      "force_resume": .bool(forceResume),
      "first_last_piece": .bool(firstLastPiece), "incomplete_files_ext": .bool(qbSuffix),
      "rename_partial_files": .bool(trSuffix),
    ]
    guard
      let updated = try? NativeDownloaderConf(
        original: initial, name: name, type: type, enabled: enabled,
        isDefault: isDefault, fields: fields, mappings: mappings), await onSave(updated)
    else {
      failed = true
      return
    }
    dismiss()
  }

  /// 行内文本输入与其他设置页统一右对齐。
  private func rowField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
    HStack(spacing: 12) {
      Text(label).font(.subheadline).frame(width: 82, alignment: .leading)
      TextField(placeholder, text: text)
        .font(.subheadline)
        .multilineTextAlignment(.trailing)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }
    .padding(.horizontal, 15).padding(.vertical, 11)
  }
}

// MARK: - 4. 媒体服务器管理页（全量增删改，iOS 原生分组列表风格）

/// 媒体服务器管理页，按全局策略隐藏纯音乐服务配置。
/// 媒体服务器完整配置列表，包含策略隐藏项并保护全量写回。
@MainActor
struct NativeMediaServersManagePage: View {
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  let session: NativeSession

  @State private var localSettings = false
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
          Button {
            localSettings = true
          } label: {
            CinematicPanel(padding: 0) {
              HStack(spacing: 13) {
                NativeBrandIcon(kind: .mediaServer, type: "local", size: 40, cornerRadius: 11)
                VStack(alignment: .leading, spacing: 4) {
                  Text(L10n.text("本地媒体库"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                  Text("直接浏览和播放已授权的服务器影视目录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                  .font(.footnote.weight(.semibold))
                  .foregroundStyle(.secondary.opacity(0.55))
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 14)
              .contentShape(Rectangle())
            }
          }
          .buttonStyle(.plain)
          .sheet(isPresented: $localSettings) { NativeLocalLibraries(session: session) }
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
    .navigationTitle(L10n.text("媒体服务器"))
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
        .accessibilityLabel(L10n.text("新增媒体服务器"))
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
      NativePageDataCache.shared.remove("mediaserver|clients", session: session)
      NativePageDataCache.shared.removeAll(withPrefix: "mediaDetail|", session: session)
      NativePageDataCache.shared.removeAll(withPrefix: "mediaserver|", session: session)
      NativeMediaLibraryStatusStore.shared.clearAll()
      NotificationCenter.default.post(name: .moviePilotLocalLibrariesDidChange, object: nil)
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
  @AppStorage("nativeV2.playback.preferCompatibleSDR") private var preferCompatibleSDR = false
  #if !AETHER_ENGINE_LEGACY
    @AppStorage("nativeV2.playback.objectAudio") private var objectAudio = false
    @AppStorage("nativeV2.playback.dualLayer") private var dualLayer = false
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
                Toggle("多版本优先兼容 SDR（最高 1080p）", isOn: $preferCompatibleSDR)
                  .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                  .padding(.horizontal, 16).padding(.vertical, 12)
                  .frame(minHeight: 54)
                CinematicFormDivider()
                #if !AETHER_ENGINE_LEGACY
                  Toggle("杜比视界双层合成（高负载）", isOn: $dualLayer)
                    .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(minHeight: 54)
                  CinematicFormDivider()
                  Toggle("对象音频渲染为多声道", isOn: $objectAudio)
                    .font(.body).foregroundStyle(.primary).tint(appearance.accentColor)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(minHeight: 54)
                  CinematicFormDivider()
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
    .navigationTitle(L10n.text("播放偏好"))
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
        if contents == nil && errorMessage == nil {
          update { try SubtitleFontLibrary.shared.state() }
        }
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
            .accessibilityLabel(L10n.text("刷新媒体服务器绑定状态"))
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
  let siteCount: Int?
  let userCount: Int?
  let pendingAuthCount: Int
  let approvedAuthCount: Int
  let downloaderCount: Int?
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

struct NativeSettingsSiteBrief: Decodable, Sendable {
  let isActive: Bool
  enum CodingKeys: String, CodingKey { case isActive = "is_active" }
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    isActive = (try? c.decode(Bool.self, forKey: .isActive)) ?? true
  }
}

struct NativeSettingsIDBrief: Decodable, Sendable {
  let id: Int
}

private struct NativeSettingBox<Value: Decodable & Sendable>: Decodable, Sendable {
  let value: Value?
}

/// 设置选站列表只保留标识、显示名称和启用状态。
private struct NativeSimpleSiteOption: Decodable, Sendable, Identifiable {
  let id: Int
  let name: String
  let isActive: Bool

  private enum CodingKeys: String, CodingKey {
    case id, name
    case isActive = "is_active"
  }

  /// 未提供名称时仍能按站点编号识别。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(Int.self, forKey: .id)
    name = (try? c.decode(String.self, forKey: .name)) ?? "站点 #\(id)"
    isActive = (try? c.decode(Bool.self, forKey: .isActive)) ?? true
  }
}

/// 严格读取订阅和搜索用到的环境字段，缺失或损坏时不允许把初始值保存到服务端。
private struct NativeSubscriptionPolicy: Decodable, Sendable {
  var mode = "spider"
  var refreshMinutes = 30
  var timedSearch = false
  var searchHours = 24
  var checkLibrary = true
  var multipleNames = false
  var downloadSubtitle = true
  var torrentTag = ""

  /// 与 Web 的环境键保持一致，策略枚举单独通过系统设置保存。
  private enum CodingKeys: String, CodingKey {
    case mode = "SUBSCRIBE_MODE"
    case refreshMinutes = "SUBSCRIBE_RSS_INTERVAL"
    case timedSearch = "SUBSCRIBE_SEARCH"
    case searchHours = "SUBSCRIBE_SEARCH_INTERVAL"
    case checkLibrary = "LOCAL_EXISTS_SEARCH"
    case multipleNames = "SEARCH_MULTIPLE_NAME"
    case downloadSubtitle = "DOWNLOAD_SUBTITLE"
    case torrentTag = "TORRENT_TAG"
  }

  /// 只比较允许编辑的字段，保留数字和布尔类型。
  var values: [String: JSONValue] {
    [
      CodingKeys.mode.rawValue: .string(mode),
      CodingKeys.refreshMinutes.rawValue: .number(Double(refreshMinutes)),
      CodingKeys.timedSearch.rawValue: .bool(timedSearch),
      CodingKeys.searchHours.rawValue: .number(Double(searchHours)),
      CodingKeys.checkLibrary.rawValue: .bool(checkLibrary),
      CodingKeys.multipleNames.rawValue: .bool(multipleNames),
      CodingKeys.downloadSubtitle.rawValue: .bool(downloadSubtitle),
      CodingKeys.torrentTag.rawValue: .string(torrentTag),
    ]
  }
}

/// 规则目录必须包含完整的规则名列表，不能将损坏响应当成空目录。
private struct NativeRuleGroupNamesBox: Decodable, Sendable {
  /// 可选规则组的服务端名称。
  struct GroupItem: Decodable, Sendable { let name: String }
  let ruleGroups: [GroupItem]
  var names: [String] { ruleGroups.map(\.name).filter { !$0.isEmpty } }
  private enum CodingKeys: String, CodingKey { case ruleGroups = "rule_groups" }
}

struct NativeChannelAuthListData: Decodable, Sendable {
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

/// 目录授权或本地库开关发生变化后，通知已加载的发现页重新核对当前会话。
extension Notification.Name {
  static let moviePilotLocalLibrariesDidChange = Notification.Name(
    "MoviePilot.LocalLibrariesDidChange")
}

/// 本地库管理的单库载荷，新建目录时使用空编号。
struct LocalFolderDraft: Codable, Identifiable, Sendable {
  var id = ""
  var name = ""
  var root = ""
  var storage: String?
  var users: [Int] = []
  var coverURL: String?
  var coverData: String?
  var mergeGroup = ""
  var convert = false
  var allowedRatings: [String: [String]] = [:]
  var revision: String?
  var action: String?

  /// 服务器沿用原有目录文件的下划线字段名。
  private enum CodingKeys: String, CodingKey {
    case id, name, root, storage, users, convert, revision, action
    case coverURL = "cover_url"
    case coverData = "cover_data"
    case mergeGroup = "merge_group"
    case allowedRatings = "allowed_ratings"
  }
}

/// 服务器返回的成员和目录快照，仅在管理员打开弹窗时驻留内存。
struct LocalFolderSnapshot: Decodable, Sendable {
  let revision: String
  let members: [String: String]
  let enabled: Bool?
  let folders: [LocalFolderDraft]
  let storages: [String: String]?

  /// 旧服务未返回开关时，只要存在目录就允许刷新。
  var active: Bool { enabled != false && !folders.isEmpty }

  /// 开关操作只发送目标值和配置版本，不传输目录、路径或成员名单。
  func switchBody(enabled: Bool) throws -> Data {
    /// 服务端按修订号校验的一次开关操作。
    struct Command: Encodable {
      let action = "set_enabled"
      let revision: String
      let enabled: Bool
    }
    return try JSONEncoder().encode(Command(revision: revision, enabled: enabled))
  }

  /// 仅在目录来自远端存储时显示账号，避免把不同实例的相同路径混淆。
  func folderLabel(_ row: LocalFolderDraft) -> String {
    guard let key = row.storage, key != "local" else { return row.root }
    return (storages?[key] ?? "存储不可用") + " · " + row.root
  }
}

/// 复用管理会话访问本地媒体库，不在手机上选择或删除服务器文件。
@MainActor
private struct NativeLocalLibraries: View {
  let session: NativeSession
  @Environment(\.dismiss) private var dismiss
  @State private var snapshot: LocalFolderSnapshot?
  @State private var pendingEnabled: Bool?
  @State private var draft = LocalFolderDraft()
  @State private var coverSelection: PhotosPickerItem?
  @State private var coverPreview: UIImage?
  @State private var editing = false
  @State private var busy = false
  @State private var confirm = false
  @State private var message: String?
  @State private var notice: String?
  @State private var ratings: [String: String] = [:]

  /// 库目录绑定精确实例。切换存储后不沿用上个实例的路径和转码设置。
  private var storageSelection: Binding<String> {
    Binding(
      get: { draft.storage ?? "local" },
      set: { key in
        guard key != (draft.storage ?? "local") else { return }
        draft.storage = key
        draft.root = ""
        draft.convert = false
      })
  }

  /// 旧版快照没有存储字段，继续按服务器本机路径编辑。
  private var isLocal: Bool { (draft.storage ?? "local") == "local" }

  /// 移除的实例仍可从媒体库中删除，禁止误存到另一个同类型账号。
  private var storageAvailable: Bool { isLocal || snapshot?.storages?[draft.storage ?? ""] != nil }

  /// 按成员编号稳定排序，避免编辑过程中输入框错位。
  private var sortedMemberKeys: [String] {
    (snapshot?.members.keys ?? [:].keys).sorted { (Int($0) ?? Int.max) < (Int($1) ?? Int.max) }
  }

  /// 保存前确保存储、名称和目录都已选择。
  private var canSaveDraft: Bool {
    !busy && coverSelection == nil && storageAvailable
      && !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !draft.root.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationStack {
      Form {
        if let message {
          Section {
            Label(message, systemImage: "exclamationmark.triangle.fill")
              .foregroundStyle(.red)
              .font(.subheadline)
            Button("重新读取") { Task { await perform(preserveDraft: editing) } }
          }
        }
        if let notice, !editing {
          Section {
            Label(notice, systemImage: "checkmark.circle.fill")
              .foregroundStyle(NativeTheme.success)
              .font(.subheadline)
          }
        }
        if busy {
          Section {
            HStack(spacing: 10) {
              ProgressView()
              Text("正在同步配置…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
          }
        }
        if let snapshot {
          if editing {
            Section {
              TextField("库名称", text: $draft.name)
              coverEditor
              if !isLocal || snapshot.storages?.isEmpty == false {
                Picker("媒体库存储", selection: storageSelection) {
                  Text("本地").tag("local")
                  ForEach((snapshot.storages ?? [:]).keys.sorted(), id: \.self) { key in
                    Text(snapshot.storages?[key] ?? key).tag(key)
                  }
                  if !storageAvailable { Text("存储不可用").tag(draft.storage ?? "") }
                }
              }
              TextField(isLocal ? "服务器绝对路径（如 /media/movies）" : "存储目录（如 /Movies）", text: $draft.root)
                .disabled(!storageAvailable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            } header: {
              Text("基本信息")
            } footer: {
              Text(isLocal ? "填写服务器可读的绝对路径，建议只读挂载。" : "填写存储内的子目录，播放时通过 MP 读取原文件。")
            }

            Section {
              TextField("合并组（可选）", text: $draft.mergeGroup)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              if isLocal { Toggle("允许按需转码", isOn: $draft.convert) }
            } header: {
              Text(isLocal ? "版本合并与转码" : "版本合并")
            } footer: {
              Text("合并组仅支持字母、数字、下划线和短横线。")
              if isLocal { Text("开启转码后，在设备不支持原画时提供兼容流。") }
            }

            if !sortedMemberKeys.isEmpty {
              Section {
                ForEach(sortedMemberKeys, id: \.self) { key in
                  if let id = Int(key) {
                    Toggle(snapshot.members[key] ?? key, isOn: member(id))
                    if draft.users.contains(id) {
                      Toggle("限制观看分级", isOn: restriction(key))
                        .padding(.leading, 16)
                      if ratings[key] != nil {
                        TextField(
                          "允许的分级，例如 G, PG, PG-13",
                          text: Binding(get: { ratings[key] ?? "" }, set: { ratings[key] = $0 })
                        )
                        .autocorrectionDisabled()
                        .padding(.leading, 16)
                      }
                    }
                  }
                }
              } header: {
                Text("授权成员")
              } footer: {
                Text("默认仅管理员可见。限制分级时，空名单会隐藏全部影片。")
              }
            }

            if !draft.id.isEmpty {
              Section {
                Button("移除媒体库", role: .destructive) { confirm = true }
                  .confirmationDialog(
                    "只移除配置，保留视频和观看记录。", isPresented: $confirm, titleVisibility: .visible
                  ) {
                    Button("移除", role: .destructive) { Task { await perform("remove") } }
                  }
              }
            }
          } else {
            if let enabled = snapshot.enabled {
              Section {
                Toggle(
                  "启用本地媒体库",
                  isOn: Binding(
                    get: { pendingEnabled ?? enabled },
                    set: { value in
                      guard !busy, pendingEnabled == nil, value != enabled else { return }
                      pendingEnabled = value
                      Task { await perform("set_enabled") }
                    }))
              } footer: {
                Text("开启并添加目录后，授权成员可见媒体库菜单。关闭后保留目录和观看记录。")
              }
            }
            if snapshot.folders.isEmpty {
              Section {
                VStack(alignment: .leading, spacing: 6) {
                  Label("尚未配置本地媒体库", systemImage: "folder.badge.plus")
                    .font(.headline)
                  Text("添加本机或已接入存储中的影视目录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
              }
            } else {
              Section("已配置的媒体库 (\(snapshot.folders.count))") {
                ForEach(snapshot.folders) { row in
                  Button {
                    edit(row)
                  } label: {
                    HStack(spacing: 12) {
                      Image(systemName: "folder.fill.badge.play")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 28)
                      VStack(alignment: .leading, spacing: 4) {
                        Text(row.name)
                          .font(.body.weight(.semibold))
                          .foregroundStyle(.primary)
                        Text(snapshot.folderLabel(row))
                          .font(.caption.monospaced())
                          .foregroundStyle(.secondary)
                          .lineLimit(1)
                        HStack(spacing: 6) {
                          Text(row.users.isEmpty ? "仅管理员" : "\(row.users.count) 位成员")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                          if row.convert {
                            Text("· 允许转码")
                              .font(.caption2.weight(.medium))
                              .foregroundStyle(NativeTheme.success)
                          }
                          if !row.mergeGroup.isEmpty {
                            Text("· 组 \(row.mergeGroup)")
                              .font(.caption2.weight(.medium))
                              .foregroundStyle(.secondary)
                          }
                        }
                      }
                      Spacer()
                      Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary.opacity(0.6))
                    }
                    .padding(.vertical, 2)
                  }
                }
              }
            }

            Section {
              Button {
                edit(LocalFolderDraft())
              } label: {
                Label("添加媒体库", systemImage: "plus.circle.fill")
              }
              if snapshot.active {
                Button {
                  Task { await perform("refresh") }
                } label: {
                  Label("刷新索引", systemImage: "arrow.clockwise")
                }
              }
            }
          }
        }
      }
      .disabled(busy)
      .navigationTitle(editing ? (draft.id.isEmpty ? "添加媒体库" : "编辑媒体库") : "本地媒体库")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(editing ? "取消" : "关闭") {
            if editing {
              editing = false
              message = nil
            } else {
              dismiss()
            }
          }.disabled(busy)
        }
        if editing {
          ToolbarItem(placement: .confirmationAction) {
            Button("保存") { Task { await perform("save") } }
              .disabled(!canSaveDraft)
          }
        }
      }
    }
    .interactiveDismissDisabled(busy || editing)
    .task { await perform() }
  }

  /// 仅修改草稿。选图任务随编辑表单一起销毁，取消时不影响原封面。
  private var coverEditor: some View {
    let hasCover = coverPreview != nil || (draft.coverData == nil && draft.coverURL != nil)
    return HStack {
      if let coverPreview {
        Image(uiImage: coverPreview).resizable().scaledToFill()
          .frame(width: 84, height: 56).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
      } else if hasCover, snapshot?.enabled != false {
        NativeMediaArtwork(
          session: session, reference: draft.coverURL, role: .provider, maximumWidth: 320
        )
        .frame(width: 84, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
      }
      PhotosPicker(selection: $coverSelection, matching: .images) {
        Label(hasCover ? "更换封面" : "上传封面", systemImage: "photo.badge.plus")
      }
      Spacer()
      if coverSelection != nil {
        ProgressView()
      } else if hasCover {
        Button("移除封面", systemImage: "xmark.circle", role: .destructive) {
          coverPreview = nil
          draft.coverData = ""
        }.labelStyle(.iconOnly)
      }
    }
    .buttonStyle(.borderless)
    .task(id: coverSelection) {
      guard let selection = coverSelection else { return }
      let source = try? await selection.loadTransferable(type: Data.self)
      let jpeg = await Task.detached(priority: .userInitiated) {
        guard let source, let input = CGImageSourceCreateWithData(source as CFData, nil),
          let thumb = CGImageSourceCreateThumbnailAtIndex(
            input, 0,
            [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: 1600,
            ] as CFDictionary)
        else { return Data?.none }
        return UIImage(cgImage: thumb).jpegData(compressionQuality: 0.9)
      }.value
      guard !Task.isCancelled, selection == coverSelection else { return }
      coverSelection = nil
      guard let jpeg, jpeg.count <= 5 * 1024 * 1024, let preview = UIImage(data: jpeg) else {
        message = "无法读取封面，请选择其他图片。"
        return
      }
      message = nil
      coverPreview = preview
      draft.coverData = jpeg.base64EncodedString()
    }
  }

  /// 复制原始名单，保留“启用但无允许分级”的限制。
  private func edit(_ row: LocalFolderDraft) {
    coverPreview = nil
    coverSelection = nil
    draft = row
    ratings = row.allowedRatings.mapValues { $0.joined(separator: ", ") }
    message = nil
    notice = nil
    editing = true
  }

  /// 取消成员勾选时保留草稿，提交时只发送仍被选中的成员。
  private func member(_ id: Int) -> Binding<Bool> {
    Binding(
      get: { draft.users.contains(id) },
      set: { enabled in
        draft.users.removeAll { $0 == id }
        if enabled { draft.users.append(id) }
      })
  }

  /// 分级开关与允许值列表独立，避免清空输入框后意外放开访问。
  private func restriction(_ key: String) -> Binding<Bool> {
    Binding(get: { ratings[key] != nil }, set: { ratings[key] = $0 ? "" : nil })
  }

  /// 携带原始配置版本，冲突或写入失败后保留正在编辑的内容。
  private func perform(_ action: String? = nil, preserveDraft: Bool = false) async {
    guard !busy, action == nil || snapshot != nil else { return }
    busy = true
    notice = nil
    defer {
      pendingEnabled = nil
      busy = false
    }
    do {
      var body: Data?
      if action == "set_enabled" {
        guard let pendingEnabled, let snapshot else { return }
        body = try snapshot.switchBody(enabled: pendingEnabled)
      } else if let action, let snapshot {
        var row = action == "refresh" ? LocalFolderDraft() : draft
        row.name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
        row.root = row.root.trimmingCharacters(in: .whitespacesAndNewlines)
        row.coverURL = nil
        if action != "save" { row.coverData = nil }
        row.mergeGroup = row.mergeGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        row.action = action
        row.revision = snapshot.revision
        row.users = row.users.filter { snapshot.members[String($0)] != nil }
        row.allowedRatings = ratings.filter { row.users.contains(Int($0.key) ?? -1) }
          .mapValues {
            $0.components(separatedBy: CharacterSet(charactersIn: ",，")).map {
              $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
          }
        body = try JSONEncoder().encode(row)
      }
      let ep = try APIEndpoint(
        path: ["mediaserver", "local-libraries"], method: body == nil ? .get : .post, body: body)
      snapshot = try await session.request(
        ep, as: LocalFolderSnapshot.self, requiring: .init(category: .admin)
      ).value
      NativePageDataCache.shared.remove("mediaserver|clients", session: session)
      NativePageDataCache.shared.remove(
        "mediaserver|sync-libraries|\(LocalPlaybackOutbox.server)", session: session)
      if action != nil && action != "refresh" {
        NativePageDataCache.shared.removeAll(withPrefix: "mediaDetail|", session: session)
        NativePageDataCache.shared.removeAll(withPrefix: "mediaserver|", session: session)
        NativeMediaLibraryStatusStore.shared.clearAll()
        NotificationCenter.default.post(name: .moviePilotLocalLibrariesDidChange, object: nil)
      }
      if !preserveDraft {
        editing = false
      }
      message = nil
      if action == "refresh" {
        notice = "已提交索引刷新请求。"
      } else if action == "save" {
        notice = "媒体库配置已保存。"
      } else if action == "remove" {
        notice = "已移除媒体库配置。"
      }
    } catch APIError.httpStatus(409) {
      message = "配置已更改，请重新读取。"
    } catch {
      message = action == nil ? "无法读取本地媒体库，请检查管理员权限和后端版本。" : "操作失败，请检查目录、成员和合并组。"
    }
  }
}

// MARK: - 服务端更新

/// 服务端单类更新状态（主程序或站点资源），由服务端后台检查维护。
struct NativeSystemUpdateItem: Decodable, Sendable {
  let type: String
  let state: String
  let currentVersion: String?
  let version: String?
  let frontendVersion: String?
  let currentAuthVersion: String?
  let authVersion: String?
  let currentIndexerVersion: String?
  let indexerVersion: String?
  let releaseName: String?
  let releaseNotes: String?
  let publishedAt: String?
  let checkedAt: String?
  let downloadedBytes: Int?
  let totalBytes: Int?
  let progress: Int?
  let error: String?
  let canUpdate: Bool?
  let canInstall: Bool?

  enum CodingKeys: String, CodingKey {
    case type, state, version, progress, error
    case currentVersion = "current_version"
    case frontendVersion = "frontend_version"
    case currentAuthVersion = "current_auth_version"
    case authVersion = "auth_version"
    case currentIndexerVersion = "current_indexer_version"
    case indexerVersion = "indexer_version"
    case releaseName = "release_name"
    case releaseNotes = "release_notes"
    case publishedAt = "published_at"
    case checkedAt = "checked_at"
    case downloadedBytes = "downloaded_bytes"
    case totalBytes = "total_bytes"
    case canUpdate = "can_update"
    case canInstall = "can_install"
  }
}

/// 服务器后台更新聚合状态，App 只读取服务端状态，不自行判断版本。
struct NativeSystemUpdateStatus: Decodable, Sendable {
  let supportsBatchUpdate: Bool?
  let autoUpdate: Bool?
  let autoUpdateResource: Bool?
  let state: String
  let currentVersion: String
  let version: String?
  let frontendVersion: String?
  let releaseName: String?
  let releaseNotes: String?
  let publishedAt: String?
  let checkedAt: String?
  let downloadedBytes: Int?
  let totalBytes: Int?
  let progress: Int?
  let error: String?
  let canUpdate: Bool?
  let canInstall: Bool?
  let updates: [NativeSystemUpdateItem]?

  enum CodingKeys: String, CodingKey {
    case state, version, progress, error, updates
    case supportsBatchUpdate = "supports_batch_update"
    case autoUpdate = "auto_update"
    case autoUpdateResource = "auto_update_resource"
    case currentVersion = "current_version"
    case frontendVersion = "frontend_version"
    case releaseName = "release_name"
    case releaseNotes = "release_notes"
    case publishedAt = "published_at"
    case checkedAt = "checked_at"
    case downloadedBytes = "downloaded_bytes"
    case totalBytes = "total_bytes"
    case canUpdate = "can_update"
    case canInstall = "can_install"
  }

  /// 主程序更新项。
  var applicationUpdate: NativeSystemUpdateItem? {
    (updates ?? []).first { $0.type == "application" }
  }

  /// 站点资源更新项。
  var resourcesUpdate: NativeSystemUpdateItem? {
    (updates ?? []).first { $0.type == "resources" }
  }

  /// 规范化服务端版本号前缀：已带 `v`/`V` 时不再重复拼接，空值返回 `--`。
  static func formattedVersion(_ raw: String?) -> String {
    let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "--" }
    if trimmed.hasPrefix("v") { return trimmed }
    if trimmed.hasPrefix("V") { return "v" + trimmed.dropFirst() }
    return "v\(trimmed)"
  }

  /// 设置入口统一展示的状态摘要，完全依据服务端返回的聚合状态生成。
  var entrySummary: String {
    entrySummary(resourceSearchEnabled: true)
  }

  /// 按站点资源策略过滤后的设置入口状态摘要，避免关闭资源搜索时泄露站点资源状态。
  func entrySummary(resourceSearchEnabled: Bool, language: AppLanguage = .current) -> String {
    let plan = NativeServerUpdatePlan.resolve(
      status: self,
      resourceSearchEnabled: resourceSearchEnabled
    )
    let ver = Self.formattedVersion(plan.currentVersion)
    switch plan.state {
    case "available":
      return "\(ver) · \(L10n.text("有可用更新", language: language))"
    case "downloading":
      return "\(L10n.text("正在下载更新", language: language)) \(plan.progress)%"
    case "ready":
      if let targetVersion = plan.targetVersion, !targetVersion.isEmpty {
        return "\(L10n.text("待安装", language: language)) · \(Self.formattedVersion(targetVersion))"
      }
      return L10n.text("更新包已就绪 · 待安装", language: language)
    case "installing":
      return L10n.text("正在安装更新…", language: language)
    case "failed":
      return L10n.text("更新失败 · 点击查看", language: language)
    default:
      return "\(ver) · \(L10n.text("已是最新", language: language))"
    }
  }
}

/// 单卡片服务器更新聚合视图模型：合并主程序与站点资源状态，并在多类均有更新时走合并目标同时更新。
struct NativeServerUpdatePlan: Sendable {
  let state: String
  let currentVersion: String
  let targetVersion: String?
  let progress: Int
  let downloadedBytes: Int
  let totalBytes: Int
  let downloadSizeBytes: Int
  let downloadTarget: String?
  let installTarget: String?
  let updatesBoth: Bool
  let error: String?
  let releaseNotes: String?

  /// 根据服务端状态快照与资源搜索策略计算单卡片的统一展示与操作目标。
  static func resolve(
    status: NativeSystemUpdateStatus,
    resourceSearchEnabled: Bool
  ) -> NativeServerUpdatePlan {
    let app = status.applicationUpdate
    let resources = resourceSearchEnabled ? status.resourcesUpdate : nil
    let visibleItems: [NativeSystemUpdateItem] = [app, resources].compactMap { $0 }
    let supportsBatch = status.supportsBatchUpdate == true
    let currentVersion =
      !(app?.currentVersion ?? "").isEmpty
      ? (app?.currentVersion ?? status.currentVersion)
      : status.currentVersion

    let state: String
    if visibleItems.isEmpty {
      state = status.state
    } else if visibleItems.contains(where: { $0.state == "installing" }) {
      state = "installing"
    } else if visibleItems.contains(where: { $0.state == "downloading" }) {
      state = "downloading"
    } else if visibleItems.contains(where: { $0.state == "failed" }) {
      state = "failed"
    } else if visibleItems.contains(where: { $0.state == "available" }) {
      state = "available"
    } else if visibleItems.contains(where: { $0.state == "ready" }) {
      state = "ready"
    } else {
      state = "idle"
    }

    let needsDownload = visibleItems.filter { $0.state == "available" || $0.state == "failed" }
    let readyItems = visibleItems.filter { $0.state == "ready" }

    let downloadTarget: String?
    if visibleItems.isEmpty {
      downloadTarget = (state == "available" || state == "failed") ? "application" : nil
    } else if needsDownload.count >= 2 {
      downloadTarget = supportsBatch ? "all" : "application"
    } else {
      downloadTarget = needsDownload.first?.type
    }

    let installTarget: String?
    if visibleItems.isEmpty {
      installTarget = state == "ready" ? "application" : nil
    } else if !needsDownload.isEmpty {
      installTarget = nil
    } else if readyItems.count >= 2 {
      installTarget = supportsBatch ? "all" : "application"
    } else {
      installTarget = readyItems.first?.type
    }

    let activeCount = visibleItems.filter { $0.state != "idle" }.count
    let updatesBoth = resourceSearchEnabled && supportsBatch && activeCount >= 2

    let downloadedBytes: Int
    let totalBytes: Int
    let progress: Int
    if !resourceSearchEnabled, let app {
      downloadedBytes = app.downloadedBytes ?? status.downloadedBytes ?? 0
      totalBytes = app.totalBytes ?? status.totalBytes ?? 0
      progress = app.progress ?? status.progress ?? 0
    } else {
      downloadedBytes = status.downloadedBytes ?? 0
      totalBytes = status.totalBytes ?? 0
      progress = status.progress ?? 0
    }

    let downloadSizeBytes: Int
    if visibleItems.isEmpty {
      downloadSizeBytes = max(0, status.totalBytes ?? 0)
    } else {
      downloadSizeBytes = needsDownload.reduce(0) { $0 + max(0, $1.totalBytes ?? 0) }
    }

    let error: String?
    if !resourceSearchEnabled {
      error =
        (app?.error?.isEmpty == false ? app?.error : nil)
        ?? (visibleItems.isEmpty && status.error?.isEmpty == false ? status.error : nil)
    } else {
      error =
        visibleItems.first(where: { $0.error?.isEmpty == false })?.error
        ?? (status.error?.isEmpty == false ? status.error : nil)
    }

    let appNotes = (app?.releaseNotes ?? status.releaseNotes ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let resNotes = (resources?.releaseNotes ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let releaseNotes: String?
    if !appNotes.isEmpty && !resNotes.isEmpty {
      releaseNotes = "【主程序】\n\(appNotes)\n\n【站点资源】\n\(resNotes)"
    } else if !appNotes.isEmpty {
      releaseNotes = appNotes
    } else if !resNotes.isEmpty {
      releaseNotes = resNotes
    } else {
      releaseNotes = nil
    }

    let targetVersion: String?
    if let appVer = app?.version, !appVer.isEmpty {
      targetVersion = appVer
    } else if let topVer = status.version, !topVer.isEmpty,
      !resourceSearchEnabled || resources?.state != "ready"
    {
      targetVersion = topVer
    } else {
      targetVersion = nil
    }

    return NativeServerUpdatePlan(
      state: state,
      currentVersion: currentVersion,
      targetVersion: targetVersion,
      progress: progress,
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      downloadSizeBytes: downloadSizeBytes,
      downloadTarget: downloadTarget,
      installTarget: installTarget,
      updatesBoth: updatesBoth,
      error: error,
      releaseNotes: releaseNotes
    )
  }
}

/// 服务端统一响应包装，更新动作需要保留顶层 message。
private struct NativeSystemUpdateEnvelope: Decodable, Sendable {
  let success: Bool
  let message: String?
  let data: NativeSystemUpdateStatus?
}

/// 更新接口错误，直接展示服务端返回的提示。
private enum NativeSystemUpdateError: LocalizedError {
  case failed(String)

  var errorDescription: String? {
    switch self {
    case .failed(let message):
      return message
    }
  }
}

/// 服务器更新接口：检查、下载与安装全部由服务端执行，客户端不直接访问 GitHub。
enum NativeSystemUpdateAPI {
  static func status(session: NativeSession) async throws -> NativeSystemUpdateStatus {
    try await request(
      session: session,
      path: ["system", "update", "status"],
      method: .get,
      target: nil
    )
  }

  static func check(session: NativeSession) async throws -> NativeSystemUpdateStatus {
    try await request(
      session: session,
      path: ["system", "update", "check"],
      method: .post,
      target: nil
    )
  }

  static func download(target: String, session: NativeSession) async throws
    -> NativeSystemUpdateStatus
  {
    try await request(
      session: session,
      path: ["system", "update", "download"],
      method: .post,
      target: target
    )
  }

  static func install(target: String, session: NativeSession) async throws -> String {
    let body = try JSONSerialization.data(withJSONObject: ["target": target])
    let endpoint = try APIEndpoint(
      path: ["system", "update", "install"],
      method: .post,
      body: body,
      responseContract: .payload
    )
    let envelope = try await session.request(endpoint, as: NativeSystemUpdateEnvelope.self).value
    guard envelope.success else {
      throw NativeSystemUpdateError.failed(envelope.message ?? "安装失败")
    }
    if let message = envelope.message, !message.isEmpty {
      return message
    }
    return "已触发重启安装"
  }

  private static func request(
    session: NativeSession,
    path: [String],
    method: APIMethod,
    target: String?
  ) async throws -> NativeSystemUpdateStatus {
    let body: Data?
    if let target {
      body = try JSONSerialization.data(withJSONObject: ["target": target])
    } else if method == .post {
      body = try JSONSerialization.data(withJSONObject: [String: Any]())
    } else {
      body = nil
    }
    let endpoint = try APIEndpoint(
      path: path,
      method: method,
      body: body,
      responseContract: .payload
    )
    let envelope = try await session.request(endpoint, as: NativeSystemUpdateEnvelope.self).value
    guard envelope.success, let status = envelope.data else {
      throw NativeSystemUpdateError.failed(envelope.message ?? "服务器更新操作失败")
    }
    return status
  }
}

/// 服务器更新半屏面板：单卡片聚合展示主程序与站点资源版本，统一检测与同时更新，所有操作转交服务端。
@MainActor
struct NativeServerUpdateSheet: View {
  let session: NativeSession

  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @State private var status: NativeSystemUpdateStatus?
  @State private var isLoading = true
  @State private var errorMessage: String?
  @State private var busyLabel: String?
  @State private var toast: String?
  @State private var confirmTarget: String?
  @State private var pollTask: Task<Void, Never>?
  @State private var notesExpanded = false

  /// 复用全局流光玻璃弹窗底面与透明导航栏，与设置中心其余原生弹窗视觉一致。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if let toast {
              banner(toast, isError: false)
            }
            unifiedCard
            Text("状态来自服务端检查结果；下载与安装均由服务端执行，安装会重启服务并短暂断连。")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .padding(.horizontal, 4)
          }
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.vertical, 16)
          .frame(maxWidth: 820)
          .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
      }
      .navigationTitle(L10n.text("服务器更新"))
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("完成") { dismiss() }
            .tint(.primary)
        }
      }
      .task { await reload(showLoading: true) }
      .onChange(of: policyStore.isResourceSearchEnabled) { enabled in
        if !enabled && (confirmTarget == "resources" || confirmTarget == "all") {
          confirmTarget = nil
        }
      }
      .onDisappear { pollTask?.cancel() }
      .alert("确认安装更新？", isPresented: installAlertBinding) {
        Button("取消", role: .cancel) { confirmTarget = nil }
        Button("重启并安装", role: .destructive) {
          if let target = confirmTarget {
            Task { await install(target) }
          }
        }
      } message: {
        Text(installConfirmMessage)
      }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  private var installAlertBinding: Binding<Bool> {
    Binding(
      get: { confirmTarget != nil },
      set: { if !$0 { confirmTarget = nil } }
    )
  }

  private var installConfirmMessage: String {
    if confirmTarget == "all" && policyStore.isResourceSearchEnabled {
      return "将重启服务并一次性安装主程序与站点资源更新，重启期间会短暂断连。"
    }
    if confirmTarget == "resources" {
      return "将重启服务并安装站点资源更新，重启期间会短暂断连。"
    }
    return "将重启服务并安装主程序更新，重启期间会短暂断连。"
  }

  /// 唯一聚合更新卡片：顶部状态、版本号、各组件明细、更新日志、进度条与统一主操作按钮。
  @ViewBuilder
  private var unifiedCard: some View {
    CinematicPanel {
      if isLoading && status == nil {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Circle().fill(NativeTheme.success).frame(width: 8, height: 8)
            Text("MoviePilot 服务器").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
          }
          HStack(spacing: 8) {
            ProgressView()
            Text("正在读取服务端更新状态…").font(.footnote).foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else if let status {
        let plan = NativeServerUpdatePlan.resolve(
          status: status,
          resourceSearchEnabled: policyStore.isResourceSearchEnabled
        )
        let app = status.applicationUpdate
        let resources = policyStore.isResourceSearchEnabled ? status.resourcesUpdate : nil
        VStack(alignment: .leading, spacing: 14) {
          HStack(spacing: 8) {
            Circle().fill(stateColor(plan.state)).frame(width: 8, height: 8)
            Text("MoviePilot 服务器").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            statusBadge(plan.state)
          }

          VStack(alignment: .leading, spacing: 6) {
            Text(NativeSystemUpdateStatus.formattedVersion(plan.currentVersion))
              .font(.title2.weight(.bold))
              .monospacedDigit()
            HStack(spacing: 8) {
              Text("上次检查：\(formatTime(status.checkedAt))")
                .font(.caption)
                .foregroundStyle(.secondary)
              Spacer(minLength: 0)
              Text(status.autoUpdate == true ? "自动检查已开启" : "自动检查未开启")
                .font(.caption)
                .foregroundStyle(status.autoUpdate == true ? Color.accentColor : .secondary)
            }
          }

          Divider().opacity(0.45)

          VStack(spacing: 8) {
            let appCurrent =
              (app?.currentVersion?.isEmpty == false)
              ? app?.currentVersion : status.currentVersion
            versionRow(
              "主程序后端",
              versionText(current: appCurrent, target: app?.version),
              highlighted: hasVersionUpgrade(current: appCurrent, target: app?.version)
            )
            versionRow(
              "配套前端",
              frontendText(app),
              highlighted: !(app?.frontendVersion ?? "").isEmpty
            )
            if policyStore.isResourceSearchEnabled {
              versionRow(
                "认证资源",
                versionText(current: resources?.currentAuthVersion, target: resources?.authVersion),
                highlighted: hasVersionUpgrade(
                  current: resources?.currentAuthVersion, target: resources?.authVersion
                )
              )
              versionRow(
                "索引资源",
                versionText(
                  current: resources?.currentIndexerVersion, target: resources?.indexerVersion
                ),
                highlighted: hasVersionUpgrade(
                  current: resources?.currentIndexerVersion, target: resources?.indexerVersion
                )
              )
            }
          }

          if let notes = plan.releaseNotes, !notes.isEmpty {
            Divider().opacity(0.45)
            Button {
              notesExpanded.toggle()
            } label: {
              HStack {
                Text("更新内容").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: notesExpanded ? "chevron.up" : "chevron.down")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(.secondary)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-server-update-notes")
            if notesExpanded {
              ScrollView {
                Text(notes)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(10)
              }
              .frame(maxHeight: 200)
              .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }
          }

          if plan.state == "downloading" {
            VStack(alignment: .leading, spacing: 6) {
              ProgressView(value: Double(plan.progress), total: 100)
              HStack {
                Text("\(byteText(plan.downloadedBytes)) / \(byteText(plan.totalBytes))")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("\(plan.progress)%")
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(Color.accentColor)
              }
            }
          }

          if let displayError = errorMessage ?? plan.error, !displayError.isEmpty {
            Text(displayError).font(.caption).foregroundStyle(NativeTheme.danger)
          }

          actionSection(plan)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else if let errorMessage {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Circle().fill(NativeTheme.danger).frame(width: 8, height: 8)
            Text("MoviePilot 服务器").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            statusBadge("failed")
          }
          Text(errorMessage).font(.caption).foregroundStyle(NativeTheme.danger)
          Button {
            Task { await reload(showLoading: true) }
          } label: {
            Text("检测更新").frame(maxWidth: .infinity)
          }
          .buttonStyle(.bordered)
          .disabled(busyLabel != nil)
          .accessibilityIdentifier("native-server-update-check")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// 卡片底部唯一操作区：无更新时仅展示检测按钮；有更新时一键同时下载/安装并保留轻量重新检测。
  @ViewBuilder
  private func actionSection(_ plan: NativeServerUpdatePlan) -> some View {
    VStack(spacing: 8) {
      if plan.state == "available", let target = plan.downloadTarget {
        Button {
          Task { await download(target: target, label: downloadLabel(plan)) }
        } label: {
          Text(downloadLabel(plan)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-action")
        secondaryRecheckButton
      } else if plan.state == "downloading" {
        Button("下载中 \(plan.progress)%") {}
          .buttonStyle(.bordered)
          .disabled(true)
          .frame(maxWidth: .infinity)
      } else if plan.state == "ready", let target = plan.installTarget {
        Button {
          confirmTarget = target
        } label: {
          Text("立即重启安装").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-action")
        Text("重启期间服务会短暂中断，完成后自动恢复新版本。")
          .font(.caption2)
          .foregroundStyle(NativeTheme.warning)
          .frame(maxWidth: .infinity, alignment: .leading)
        secondaryRecheckButton
      } else if plan.state == "installing" {
        Button("正在安装…") {}
          .buttonStyle(.bordered)
          .disabled(true)
          .frame(maxWidth: .infinity)
      } else if plan.state == "failed", let target = plan.downloadTarget {
        Button {
          Task { await download(target: target, label: "重试下载") }
        } label: {
          Text("重试下载").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-action")
        secondaryRecheckButton
      } else {
        Button {
          Task { await check() }
        } label: {
          Text(busyLabel == "检测更新" ? "正在检测…" : "检测更新")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(busyLabel != nil)
        .accessibilityIdentifier("native-server-update-check")
      }
    }
  }

  private var secondaryRecheckButton: some View {
    Button {
      Task { await check() }
    } label: {
      Text(busyLabel == "检测更新" ? "正在检测…" : "重新检测")
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }
    .buttonStyle(.plain)
    .disabled(busyLabel != nil)
    .accessibilityIdentifier("native-server-update-check")
  }

  private func statusBadge(_ state: String) -> some View {
    Text(stateLabel(state))
      .font(.caption.weight(.medium))
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(stateColor(state).opacity(0.16), in: Capsule())
      .foregroundStyle(stateColor(state))
  }

  private func versionRow(
    _ label: String, _ value: String, highlighted: Bool = false
  ) -> some View {
    HStack {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Spacer(minLength: 0)
      Text(value)
        .font(.caption.monospacedDigit().weight(highlighted ? .medium : .regular))
        .foregroundStyle(highlighted ? Color.accentColor : .primary)
    }
  }

  private func banner(_ message: String, isError: Bool) -> some View {
    HStack(spacing: 8) {
      Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
        .foregroundStyle(isError ? NativeTheme.danger : NativeTheme.success)
      Text(message).font(.caption).foregroundStyle(.primary.opacity(0.9))
      Spacer(minLength: 0)
    }
    .padding(10)
    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
  }

  private func reload(showLoading: Bool) async {
    if showLoading { isLoading = true }
    do {
      status = try await NativeSystemUpdateAPI.status(session: session)
      errorMessage = nil
    } catch is CancellationError {
      return
    } catch {
      if status == nil { errorMessage = error.localizedDescription }
    }
    isLoading = false
    startPollingIfNeeded()
  }

  private func check() async {
    await run("检测更新") { try await NativeSystemUpdateAPI.check(session: session) }
  }

  private func download(target: String, label: String) async {
    await run(label) {
      try await NativeSystemUpdateAPI.download(target: target, session: session)
    }
  }

  private func install(_ target: String) async {
    guard busyLabel == nil else { return }
    busyLabel = "安装更新"
    defer { busyLabel = nil }
    do {
      toast = try await NativeSystemUpdateAPI.install(target: target, session: session)
      errorMessage = nil
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func run(
    _ label: String,
    _ operation: @escaping () async throws -> NativeSystemUpdateStatus
  ) async {
    guard busyLabel == nil else { return }
    busyLabel = label
    defer { busyLabel = nil }
    do {
      status = try await operation()
      errorMessage = nil
      startPollingIfNeeded()
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// 下载中每 2 秒刷新一次服务端状态，结束或离开页面即停止。
  private func startPollingIfNeeded() {
    pollTask?.cancel()
    guard let status, isDownloading(status) else { return }
    pollTask = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(2))
        if Task.isCancelled { return }
        guard let next = try? await NativeSystemUpdateAPI.status(session: session) else { continue }
        self.status = next
        if !isDownloading(next) { return }
      }
    }
  }

  private func isDownloading(_ status: NativeSystemUpdateStatus) -> Bool {
    NativeServerUpdatePlan.resolve(
      status: status,
      resourceSearchEnabled: policyStore.isResourceSearchEnabled
    ).state == "downloading"
  }

  private func downloadLabel(_ plan: NativeServerUpdatePlan) -> String {
    let base = plan.updatesBoth ? "同时下载更新" : "下载更新"
    if plan.downloadSizeBytes > 0 {
      return "\(base) · \(byteText(plan.downloadSizeBytes))"
    }
    return base
  }

  private func frontendText(_ item: NativeSystemUpdateItem?) -> String {
    let frontend = item?.frontendVersion ?? ""
    return frontend.isEmpty ? "随主程序" : frontend
  }

  private func hasVersionUpgrade(current: String?, target: String?) -> Bool {
    let targetText = (target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !targetText.isEmpty else { return false }
    let currentText = (current ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return targetText != currentText
  }

  private func versionText(current: String?, target: String?) -> String {
    let currentValue = current ?? ""
    let currentText = currentValue.isEmpty ? "--" : currentValue
    let targetText = target ?? ""
    return targetText.isEmpty || targetText == currentText
      ? currentText : "\(currentText) → \(targetText)"
  }

  private func formatTime(_ raw: String?) -> String {
    guard let raw, !raw.isEmpty else { return "--" }
    return String(raw.replacingOccurrences(of: "T", with: " ").prefix(16))
  }

  private func byteText(_ bytes: Int?) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(max(0, bytes ?? 0)), countStyle: .file)
  }

  private func stateLabel(_ state: String) -> String {
    switch state {
    case "available": return "有可用更新"
    case "downloading": return "正在下载"
    case "ready": return "待安装"
    case "installing": return "正在安装"
    case "failed": return "更新失败"
    default: return "已是最新"
    }
  }

  private func stateColor(_ state: String) -> Color {
    switch state {
    case "available", "ready": return NativeTheme.warning
    case "downloading", "installing": return Color.accentColor
    case "failed": return NativeTheme.danger
    default: return NativeTheme.success
    }
  }
}
