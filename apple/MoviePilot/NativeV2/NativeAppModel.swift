import Combine
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import Security
import UIKit

/// 原生入口的非身份表单状态；账号和权限始终来自 NativeSessionManager。
@MainActor
final class NativeAppModel: ObservableObject {
  /// 网络失败仍保留当前表单，不能把初始化错误变成普通登录。
  enum Form: Equatable { case connection, login, initialization }

  let manager: NativeSessionManager
  @Published private(set) var saved: [SavedInstance] = []
  @Published private(set) var selected: SavedInstance?
  @Published private(set) var form: Form = .connection
  @Published private(set) var busy = false
  @Published private(set) var messageKey: String?
  @Published private(set) var fixedUsername = false
  @Published private(set) var isSwitchingServer = false
  @Published private(set) var language = AppLanguage.current
  @Published private(set) var cloudflareChallengeDetected = false
  @Published private(set) var cloudflareAuthenticating = false
  @Published private(set) var cloudflareSessionRevision = 0
  @Published private(set) var passkeySupported = false
  @Published private(set) var passkeyAuthenticating = false
  @Published var address = ""
  @Published var username = ""
  @Published var password = ""
  @Published var otp = ""
  @Published var confirmation = ""
  @Published var apiKey = ""
  @Published var rememberSession = true
  @Published var rememberCredentials = false
  @Published var needsOTP = false
  private let instances: InstanceStore
  private let credentials = LoginCredentialStore()
  private var previousAuthenticatedInstance: SavedInstance?
  private var task: Task<Void, Never>?
  private var passkeyProbeTask: Task<Void, Never>?
  private var usageReportTask: Task<Void, Never>?
  private var reportedUsageScope: NativeSessionScope?
  private var lastUsageLookupAt: Date = .distantPast
  private var operationID = UUID()
  private var lastSessionValidationAt: Date = .distantPast
  private var stateCancellable: AnyCancellable?

  /// 依赖仍是既有地址簿/Keychain；原生模式不创建独立迁移副本；直接观察会话状态变迁避免全屏弹窗遮挡时漏接过期事件。
  init() {
    let instances = InstanceStore()
    self.instances = instances
    selected = instances.selected
    saved = instances.instances
    let sessionManager = NativeSessionManager(tokens: TokenStore())
    manager = sessionManager
    stateCancellable = sessionManager.$state
      .dropFirst()
      .removeDuplicates()
      .sink { [weak self] state in
        self?.received(state)
      }
  }

  /// 冷启动先尝试恢复上次实例令牌；仍需登录时，若已回填本机保存的密码且“保持登录”开启，则自动提交一次登录，同时保留冷启动携带的系统深链与快捷项意图。
  func start() {
    if let selected {
      connect(selected, preserveSystemLaunchIntent: true, submitsSavedLogin: true)
    }
  }

  /// 当前输入或已选服务地址是否已完成 Cloudflare Access 认证。
  var hasActiveCloudflareSession: Bool {
    _ = cloudflareSessionRevision
    guard let targetAddress = resolvedCloudflareTargetAddress else { return false }
    return CloudflareAccessAuthManager.shared.hasSession(for: targetAddress)
  }

  /// 当前表单对应的规范化服务地址（优先已选实例，其次地址框输入）。
  var resolvedCloudflareTargetAddress: ServerAddress? {
    if let selected { return selected.address }
    return try? ServerAddress(address)
  }

  /// 通过 Cloudflare Access Managed OAuth（`ASWebAuthenticationSession` + PKCE）完成网关授权，成功后自动重试连接。
  func authenticateCloudflareAccess() {
    guard let targetAddress = resolvedCloudflareTargetAddress else {
      messageKey = "请输入包含 http:// 或 https:// 的完整服务地址。"
      return
    }
    guard !cloudflareAuthenticating else { return }
    cloudflareAuthenticating = true
    messageKey = nil
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.cloudflareAuthenticating = false }
      do {
        _ = try await CloudflareAccessAuthManager.shared.authenticate(address: targetAddress)
        self.cloudflareChallengeDetected = false
        self.cloudflareSessionRevision &+= 1
        self.messageKey = "Cloudflare Access 认证成功，正在连接服务…"
        if let savedInstance = try? self.instances.select(targetAddress) {
          self.connect(savedInstance)
        }
      } catch let error as CloudflareAccessAuthManager.AuthError {
        if case .cancelled = error { return }
        self.messageKey = error.errorDescription ?? "Cloudflare Access 认证失败，请重试。"
      } catch {
        self.messageKey = "Cloudflare Access 认证失败，请确认服务已开启 Cloudflare Access OAuth。"
      }
    }
  }

  /// 清除当前服务器的 Cloudflare Access 授权令牌。
  func clearCloudflareAccess() {
    guard let targetAddress = resolvedCloudflareTargetAddress else { return }
    CloudflareAccessAuthManager.shared.clearSession(for: targetAddress)
    cloudflareSessionRevision &+= 1
    messageKey = "已清除当前服务的 Cloudflare Access 授权。"
  }

  /// 地址校验失败保留原输入，成功则沿用相同标准地址的 UUID。
  func connectAddress() {
    do {
      let instance = try instances.select(ServerAddress(address))
      connect(instance)
    } catch {
      messageKey = "请输入包含 http:// 或 https:// 的完整服务地址。"
    }
  }

  /// 当前切换服务页是否可返回原已登录会话。
  var canCancelSwitchServer: Bool {
    isSwitchingServer && (manager.currentSession != nil || previousAuthenticatedInstance != nil)
  }

  /// 新实例先取消旧尝试和草稿，只有本次返回可以更新界面与回填凭据；冷启动/小组件发起的连接保留系统跳转意图。
  /// 仅冷启动开启 `submitsSavedLogin`：手动选择实例或小组件深链进入登录页时仍等待用户确认。
  func connect(
    _ instance: SavedInstance, preserveSystemLaunchIntent: Bool = false,
    submitsSavedLogin: Bool = false
  ) {
    let preferences = LanguagePreferences(defaults: .standard)
    if isSwitchingServer,
      let active = manager.currentSession,
      active.instance.id == instance.id,
      active.instance.address == instance.address
    {
      preferences.activate(instance.id)
      cancelSwitchServer()
      return
    }
    if manager.currentSession != nil && manager.currentSession?.instance.id != instance.id {
      NativePageDataCache.shared.clearAll()
      NativeMediaArtworkCache.shared.clearMemory()
      NativeMediaLibraryStatusStore.shared.clearAll()
    }
    resetSessionState(clearSystemIntents: !preserveSystemLaunchIntent)
    do {
      selected = try instances.select(instance.address)
      saved = instances.instances
      preferences.activate(instance.id, consumeNext: !preserveSystemLaunchIntent)
      language = .current
      LanguageSettings.refreshShortcuts()
      address = instance.address.url.absoluteString
      form = .login
      cloudflareChallengeDetected = false
      // 仅在真正落入登录页时探测 Passkey，避免冷启动自动恢复已有令牌时发出多余探测请求。
      execute { [self] id in
        await CloudflareAccessAuthManager.shared.refreshIfNeeded(for: instance.address)
        do {
          _ = try await manager.connect(instance.nativeInstance)
        } catch {
          if case APIError.cloudflareAccessRequired = error {
            cloudflareChallengeDetected = true
          }
          // 已保存令牌过期：过期回调已回填本机保存的密码与开关，这里代替用户点一次登录。
          guard submitsSavedLogin, operationID == id, !Task.isCancelled,
            case .loginRequired(_, .expired) = manager.state, canSubmitSavedLogin
          else {
            if operationID == id, !Task.isCancelled, form == .login {
              refreshPasskeySupport(for: selected)
            }
            throw error
          }
          messageKey = nil
          try await submitLogin(id)
          return
        }
        try check(id)
        switch manager.state {
        case .initializationRequired(_, let configured):
          form = .initialization
          passkeySupported = false
          username = configured ?? ""
          fixedUsername = configured != nil
          regenerateKey()
        case .loginRequired:
          loadCredentials(instance)
          refreshPasskeySupport(for: selected)
          // 没有可恢复的令牌：同样只代替用户点一次，失败后停在登录页由用户处理。
          if submitsSavedLogin, canSubmitSavedLogin { try await submitLogin(id) }
        default: break
        }
      }
    } catch { messageKey = Self.errorKey(error) }
  }

  /// 从已登录设置页进入切换服务面板：保留当前内存会话与页面滚动栈，支持随时返回原服务。
  func beginSwitchServer() {
    operationID = UUID()
    task?.cancel()
    task = nil
    passkeyProbeTask?.cancel()
    passkeyProbeTask = nil
    passkeySupported = false
    passkeyAuthenticating = false
    busy = false
    if previousAuthenticatedInstance == nil {
      previousAuthenticatedInstance =
        selected
        ?? saved.first(where: { $0.id == manager.currentSession?.instance.id })
    }
    clearSecrets()
    address = ""
    username = ""
    rememberSession = true
    rememberCredentials = false
    needsOTP = false
    fixedUsername = false
    messageKey = nil
    form = .connection
    saved = instances.instances
    isSwitchingServer = true
  }

  /// 取消切换服务：若原会话仍在内存则零耗时恢复，否则按已保存实例重新连接恢复。
  func cancelSwitchServer() {
    operationID = UUID()
    task?.cancel()
    task = nil
    busy = false
    clearSecrets()
    messageKey = nil
    let previous = previousAuthenticatedInstance
    previousAuthenticatedInstance = nil
    isSwitchingServer = false
    let preferences = LanguagePreferences(defaults: .standard)
    preferences.cancelNext()
    if let active = manager.currentSession {
      if let previous {
        selected = (try? instances.select(previous.address)) ?? previous
        saved = instances.instances
        address = previous.address.url.absoluteString
      }
      preferences.activate(active.instance.id, consumeNext: false)
      applyLanguage(.current)
      return
    }
    if let previous {
      connect(previous)
    }
  }

  /// 退出连接页不注销已保存令牌；旧网络、通知绑定、快捷项与临时 Widget 代次必须先停止。
  func changeServer() {
    resetSessionState(clearSystemIntents: true)
  }

  /// 清理旧实例网络任务与界面草稿；独立本地文件与外部直链播放不随服务会话重置而中断。
  private func resetSessionState(clearSystemIntents: Bool) {
    operationID = UUID()
    task?.cancel()
    task = nil
    passkeyProbeTask?.cancel()
    passkeyProbeTask = nil
    passkeySupported = false
    passkeyAuthenticating = false
    usageReportTask?.cancel()
    usageReportTask = nil
    reportedUsageScope = nil
    lastUsageLookupAt = .distantPast
    busy = false
    if let selected { WidgetService.shared.endSession(instanceId: selected.id, clear: false) }
    if clearSystemIntents {
      WidgetService.shared.cancelOpen()
      NativeSystemRouteHub.shared.clearPending()
    }
    manager.disconnect()
    NativeAgentChatStore.resetAll()
    NativeAgentPetStore.resetAll()
    NativeGlobalUserPolicyStore.resetAll()
    MediaServerAccountBindingClient.invalidateCache()
    NativeMediaPlaybackLauncher.shared.dismissSessionBoundPlayer(animated: false)
    NotificationService.shared.attachNative(nil)
    clearSecrets()
    username = ""
    rememberSession = true
    rememberCredentials = false
    needsOTP = false
    fixedUsername = false
    messageKey = nil
    form = .connection
    saved = instances.instances
  }

  /// 一次明确登录只提交一次；保存密码失败可见，但不撤销已成功确认的内存身份。
  func login() {
    guard selected != nil else { return }
    execute { [self] id in try await submitLogin(id) }
  }

  /// 使用 iOS 平台认证器完成无浏览器通行密钥登录，挑战与会话仍由当前实例事务隔离。
  func loginWithPasskey() {
    guard NativePasskeyAuthenticator.isAvailable, let selected, !busy, !passkeyAuthenticating else {
      return
    }
    let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
    let keepSession = rememberSession
    execute { [self] id in
      passkeyAuthenticating = true
      defer { passkeyAuthenticating = false }
      let authenticator = NativePasskeyAuthenticator()
      _ = try await manager.loginWithNativePasskey(
        to: selected.nativeInstance,
        username: trimmedUser.isEmpty ? nil : trimmedUser,
        platform: "ios",
        remember: keepSession
      ) { request in
        try await authenticator.authenticate(request: request)
      }
      try check(id)
      instances.setKeepsSession(keepSession, for: selected.id)
      clearSecrets()
    }
  }

  /// 探测当前登录页对应实例是否开启系统通行密钥提供方，仅在匹配当前选中实例时刷新按钮显隐。
  private func refreshPasskeySupport(for instance: SavedInstance?) {
    passkeyProbeTask?.cancel()
    passkeyProbeTask = nil
    guard NativePasskeyAuthenticator.isAvailable, let instance else {
      passkeySupported = false
      return
    }
    let targetID = instance.id
    let nativeTarget = instance.nativeInstance
    passkeyProbeTask = Task { @MainActor [weak self] in
      guard let self else { return }
      let enabled = await self.manager.probeNativePasskeyEnabled(
        for: nativeTarget, platform: "ios")
      guard !Task.isCancelled, self.selected?.id == targetID, self.form == .login else { return }
      self.passkeySupported = enabled
    }
  }

  /// 以当前表单提交登录；手动点击与冷启动自动登录共用，同一操作内只提交一次。
  private func submitLogin(_ id: UUID) async throws {
    guard let selected else { return }
    let input = LoginCredentials(username: username, password: password)
    let code = otp
    let savePassword = rememberCredentials
    let keepSession = rememberSession
    _ = try await manager.login(
      to: selected.nativeInstance, username: input.username, password: input.password,
      otp: code.isEmpty ? nil : code, remember: keepSession)
    try check(id)
    instances.setKeepsSession(keepSession, for: selected.id)
    do {
      if savePassword {
        try credentials.save(input, for: selected.id, address: selected.address)
      } else {
        try credentials.remove(for: selected.id)
      }
    } catch { messageKey = "此设备未能安全保存部分登录信息，下次可能需要重新输入。" }
    clearSecrets()
  }

  /// 初始化提交不自动登录，不把生成的 API Key 持久化到设备或剪贴板。
  func initialize() {
    guard let selected else { return }
    let name = username
    let secret = password
    let confirmed = confirmation
    let key = apiKey
    guard secret == confirmed else {
      messageKey = "两次输入的密码不一致。"
      return
    }
    execute { [self] id in
      let result = try await manager.initialize(
        selected.nativeInstance, username: name, password: secret,
        confirmation: confirmed, apiKey: key)
      try check(id)
      clearSecrets()
      form = .login
      fixedUsername = false
      refreshPasskeySupport(for: selected)
      messageKey = result == .created ? "管理员已创建，请登录。" : "服务已初始化，请登录。"
    }
  }

  /// 冷启动自动登录的前提：密码来自本机保存的记录，且“保持登录”处于开启。
  private var canSubmitSavedLogin: Bool {
    rememberSession && rememberCredentials && !username.isEmpty && !password.isEmpty
  }

  /// “保持登录”按实例记住用户的选择，下次进入登录页时恢复，并决定冷启动是否自动登录。
  func setRememberSession(_ enabled: Bool) {
    rememberSession = enabled
    if let selected { instances.setKeepsSession(enabled, for: selected.id) }
  }

  /// 关闭密码记忆立即删除本实例记录，系统拒绝时回滚开关并明确提示。
  func setRememberCredentials(_ enabled: Bool) {
    guard !enabled, let selected else {
      rememberCredentials = enabled
      return
    }
    do {
      try credentials.remove(for: selected.id)
      rememberCredentials = false
    } catch { messageKey = Self.errorKey(LoginCredentialError.unavailable) }
  }

  /// 注销只影响当前实例；不能顺带删除其它服务账号或全局通知偏好。
  func logout() {
    guard let selected else { return }
    do {
      try manager.logout()
      isSwitchingServer = false
      previousAuthenticatedInstance = nil
      NativeAgentChatStore.resetAll()
      NativeAgentPetStore.resetAll()
      NativeGlobalUserPolicyStore.resetAll()
      PluginWebViewPool.shared.resetForSessionChange()
      NativePageDataCache.shared.clearAll()
      NativeMediaArtworkCache.shared.clearMemory()
      usageReportTask?.cancel()
      usageReportTask = nil
      reportedUsageScope = nil
      lastUsageLookupAt = .distantPast
      NativeMediaPlaybackLauncher.shared.dismissSessionBoundPlayer(animated: false)
      WidgetService.shared.endSession(instanceId: selected.id, clear: true)
      WidgetService.shared.cancelOpen()
      NativeSystemRouteHub.shared.clearPending()
      NotificationService.shared.attachNative(nil)
      clearSecrets()
      form = .login
      loadCredentials(selected)
      refreshPasskeySupport(for: selected)
    } catch { messageKey = Self.errorKey(error) }
  }

  /// 当前账号刷新通过真实 user/current，权限更新和过期仍由会话所有者处理。
  func refreshIdentity() {
    execute { [self] _ in _ = try await manager.requireSession().refreshUser() }
  }

  /// 观察状态变迁：已认证时挂载原生系统集成；过期时立即清理本实例集成资料并回到登录页。
  func received(_ state: NativeSessionState) {
    if case .authenticated = state, let session = manager.currentSession {
      isSwitchingServer = false
      previousAuthenticatedInstance = nil
      lastSessionValidationAt = Date()
      NotificationService.shared.attachNative(session)
      WidgetService.shared.reconcile(native: session)
      NativeSystemRouteHub.shared.resolvePending(for: session.instance.id.uuidString)
      PluginWebViewPool.shared.scheduleIdlePrewarm()
      reportUsageIfEnabled(for: session)
      return
    }
    if case .loginRequired(let instance, .expired) = state {
      isSwitchingServer = false
      previousAuthenticatedInstance = nil
      let target = selected ?? saved.first(where: { $0.id == instance.id })
      if let target { selected = target }
      NativeAgentChatStore.resetAll()
      NativeAgentPetStore.resetAll()
      NativeGlobalUserPolicyStore.resetAll()
      PluginWebViewPool.shared.resetForSessionChange()
      NativePageDataCache.shared.clearAll()
      NativeMediaArtworkCache.shared.clearMemory()
      usageReportTask?.cancel()
      usageReportTask = nil
      reportedUsageScope = nil
      lastUsageLookupAt = .distantPast
      lastSessionValidationAt = .distantPast
      NativeMediaPlaybackLauncher.shared.dismissSessionBoundPlayer(animated: false)
      Self.dismissPresentedModals()
      WidgetService.shared.endSession(instanceId: instance.id, clear: true)
      WidgetService.shared.cancelOpen()
      NativeSystemRouteHub.shared.clearPending()
      NotificationService.shared.attachNative(nil)
      clearSecrets()
      form = .login
      if let target { loadCredentials(target) }
      refreshPasskeySupport(for: target)
      messageKey = "登录已过期，请重新登录。"
    }
    if case .verificationRequired(_, let methods) = state {
      needsOTP = methods.contains("otp")
      if !needsOTP { messageKey = "此账号需要尚未接入的验证方式。" }
    }
  }

  /// 回到前台或深链/快捷项触发时，先校验令牌有效性（后台重启或超时自动退出登录），再恢复未消费的系统集成。
  func resumeSystemIntegrations() {
    guard let session = manager.currentSession else { return }
    if session.isTokenExpired() {
      Task { _ = try? await session.refreshUser() }
      return
    }
    let now = Date()
    if now.timeIntervalSince(lastSessionValidationAt) > 2 {
      lastSessionValidationAt = now
      Task { [weak self] in
        guard let self, let active = self.manager.currentSession,
          active.scope == session.scope
        else { return }
        _ = try? await active.refreshUser()
      }
    }
    NotificationService.shared.resumePending()
    WidgetService.shared.resumePending(native: session)
    NativeSystemRouteHub.shared.resolvePending(for: session.instance.id.uuidString)
    if isSwitchingServer, NativeSystemRouteHub.shared.pendingTarget != nil {
      cancelSwitchServer()
    }
    reportUsageIfEnabled(for: session)
  }

  /// 对齐 V1 匿名安装版本统计：仅在当前管理员实例明确开启 `USAGE_STATISTIC_SHARE` 时，向 `MP_SERVER_HOST` 上报最小匿名载荷（按服务+版本 24 小时节流，升级立即重报）。
  private func reportUsageIfEnabled(for session: NativeSession) {
    guard session.user.isSuperuser else { return }
    let now = Date()
    if reportedUsageScope == session.scope, now.timeIntervalSince(lastUsageLookupAt) < 86_400 {
      return
    }
    guard
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        as? String,
      !version.isEmpty
    else { return }
    reportedUsageScope = session.scope
    lastUsageLookupAt = now
    usageReportTask?.cancel()
    let expectedScope = session.scope
    usageReportTask = Task { [weak self] in
      struct UsageEnvPayload: Decodable, Sendable {
        let usageStatisticShare: Bool?
        let mpServerHost: String?

        private enum CodingKeys: String, CodingKey {
          case usageStatisticShare = "USAGE_STATISTIC_SHARE"
          case mpServerHost = "MP_SERVER_HOST"
        }
      }
      struct UsageEnvEnvelope: Decodable, Sendable {
        let payload: UsageEnvPayload?

        private enum CodingKeys: String, CodingKey { case data }

        init(from decoder: Decoder) throws {
          let container = try decoder.container(keyedBy: CodingKeys.self)
          if container.contains(.data) {
            payload = try container.decodeIfPresent(UsageEnvPayload.self, forKey: .data)
          } else {
            payload = try UsageEnvPayload(from: decoder)
          }
        }
      }
      guard let endpoint = try? APIEndpoint(path: ["system", "env"]) else { return }
      guard
        let envelope = try? await session.request(
          endpoint, as: UsageEnvEnvelope.self
        ).value,
        let payload = envelope.payload
      else {
        if !Task.isCancelled, let self, self.reportedUsageScope == expectedScope {
          self.reportedUsageScope = nil
        }
        return
      }
      guard !Task.isCancelled,
        let self,
        self.manager.currentSession?.scope == expectedScope,
        payload.usageStatisticShare == true
      else { return }
      let rawHost = payload.mpServerHost?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let host = rawHost.isEmpty ? "https://movie-pilot.org" : rawHost
      await UsageReporting.shared.report(enabled: true, host: host, version: version)
    }
  }

  /// 会话过期自动退出时收起所有场景窗口可能仍盖在顶层的会话关联播放器或 UIKit/SwiftUI 弹窗，保留独立本地/外部媒体播放。
  private static func dismissPresentedModals() {
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows {
        if let presented = window.rootViewController?.presentedViewController {
          if let player = presented as? MediaPlaybackViewController, !player.isSessionBound {
            continue
          }
          window.rootViewController?.dismiss(animated: false)
        }
      }
    }
  }

  /// 解析桌面小组件深链：从本机共享仓查找资料并定位到对应已保存实例，绝不跨账号自动登录。
  func openWidgetLink(_ link: WidgetLink) {
    Task { [weak self] in
      guard let self else { return }
      do {
        let profile = try await WidgetService.shared.receive(link)
        if let active = manager.currentSession, active.instance.id == profile.instanceId,
          active.instance.address == profile.address
        {
          WidgetService.shared.resumePending(native: active)
          return
        }
        guard
          let savedTarget = instances.instances.first(where: {
            $0.id == profile.instanceId && $0.address == profile.address
          })
        else {
          WidgetService.shared.cancelOpen()
          NativeSystemRouteHub.shared.postBanner(L10n.text("无法打开此小组件，请检查当前账号权限或重新启用资料。"))
          if manager.currentSession == nil { start() }
          return
        }
        connect(savedTarget, preserveSystemLaunchIntent: true)
      } catch {
        NativeSystemRouteHub.shared.postBanner(L10n.text("无法打开此小组件，请检查当前账号权限或重新启用资料。"))
        if manager.currentSession == nil { start() }
      }
    }
  }

  /// 只在确认删除后执行；先清理旧网页存储与小组件授权，再交由既有地址簿清理安全记录。
  func forget(_ instance: SavedInstance) {
    execute { [self] id in
      let forgettingActiveSession = manager.currentSession?.instance.id == instance.id
      WidgetService.shared.endSession(instanceId: instance.id, clear: true)
      NotificationService.shared.clearStoredState(for: instance.id)
      NotificationService.shared.clearSharedIcons(for: instance.address)
      await LegacyWebsiteStorage.erase(for: instance.id)
      await PluginRemoteDiskCache.shared.clear(instanceOrigin: instance.address.url.absoluteString)
      if forgettingActiveSession {
        PluginWebViewPool.shared.resetForSessionChange()
      }
      try check(id)
      CloudflareAccessAuthManager.shared.clearSession(for: instance.address)
      cloudflareSessionRevision &+= 1
      try instances.forget(instance)
      if previousAuthenticatedInstance?.id == instance.id {
        previousAuthenticatedInstance = nil
      }
      if forgettingActiveSession {
        NativePageDataCache.shared.clearAll()
        NativeMediaArtworkCache.shared.clearMemory()
        NativeMediaLibraryStatusStore.shared.clearAll()
        isSwitchingServer = false
        resetSessionState(clearSystemIntents: true)
      }
      saved = instances.instances
      if selected?.id == instance.id { selected = nil }
    }
  }

  /// 语言更新立即作用于本机文案、活跃会话 `X-MoviePilot-Locale` 请求头并清空陈旧语言快照缓存。
  func selectLanguage(_ value: AppLanguage) {
    let instanceID = form == .connection ? nil : selected?.id
    LanguagePreferences(defaults: .standard).select(value, instanceID: instanceID)
    guard instanceID != nil else {
      language = value
      return
    }
    applyLanguage(value)
  }

  /// 只在当前实例的有效语言变化时更新会话、缓存和系统快捷指令。
  private func applyLanguage(_ value: AppLanguage) {
    let previous = language
    language = value
    manager.currentSession?.updateLanguage(value)
    guard previous != value || manager.currentSession != nil else { return }
    NativePageDataCache.shared.clearAll()
    NativeMediaLibraryStatusStore.shared.clearAll()
    LanguageSettings.refreshShortcuts()
  }

  /// 生成 32 字节随机值对应的十六进制 API Key，不使用弱随机数或固定示例。
  func regenerateKey() {
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      apiKey = ""
      messageKey = "无法生成安全密钥，请重试。"
      return
    }
    apiKey = bytes.map { String(format: "%02x", $0) }.joined()
  }

  /// 后台取消未完成的密码认证，保留活跃会话及正在拉起外部认证器的系统会话；密码、确认值、OTP 与 API Key 全部清空。
  func enteredBackground() {
    if busy && !passkeyAuthenticating && !cloudflareAuthenticating {
      operationID = UUID()
      task?.cancel()
      task = nil
      if manager.currentSession == nil { manager.disconnect() }
      busy = false
    }
    clearSecrets()
  }

  /// 恢复该实例的“保持登录”选择并回填已保存的密码；仅作用于当前地址，是否提交认证由调用方决定。
  private func loadCredentials(_ instance: SavedInstance) {
    rememberSession = instances.keepsSession(instance.id)
    do {
      if let value = try credentials.read(for: instance.id, address: instance.address) {
        username = value.username
        password = value.password
        rememberCredentials = true
      }
    } catch { messageKey = Self.errorKey(LoginCredentialError.unavailable) }
  }

  /// 撤销可编辑的明文副本；已选择记住的记录仍由系统 Keychain 独立保护。
  private func clearSecrets() {
    password = ""
    otp = ""
    confirmation = ""
    apiKey = ""
  }

  /// 一个操作独占忙碌状态；迟到错误不能覆盖新实例表单或显示旧账号信息。
  private func execute(_ operation: @escaping @MainActor (UUID) async throws -> Void) {
    task?.cancel()
    let id = UUID()
    operationID = id
    messageKey = nil
    busy = true
    task = Task { [weak self] in
      guard let self else { return }
      do { try await operation(id) } catch {
        guard operationID == id, !Task.isCancelled else { return }
        if let failure = error as? PasskeyFailure, failure == .canceled {
          messageKey = nil
        } else {
          if case APIError.cloudflareAccessRequired = error {
            cloudflareChallengeDetected = true
          }
          messageKey = Self.errorKey(error)
        }
      }
      guard operationID == id else { return }
      busy = false
      task = nil
    }
  }

  /// 存储、草稿回填等非会话副作用也必须属于当前操作，不能只依赖网络取消。
  private func check(_ id: UUID) throws {
    try Task.checkCancellation()
    guard operationID == id else { throw CancellationError() }
  }

  /// 仅展示固定安全分类，不把服务端正文、URL 查询或密码带进错误标签。
  private static func errorKey(_ error: any Error) -> String {
    let key: String
    switch error {
    case let passkey as PasskeyFailure:
      key = passkey.errorDescription ?? "未能完成通行密钥验证，请重新尝试。"
    case NativeAuthenticationError.credentials: key = "用户名、密码或验证码不正确。"
    case NativeAuthenticationError.verificationRequired: key = "请输入身份验证器验证码。"
    case NativeAuthenticationError.invalidInput: key = "请检查用户名、密码和 API Key。"
    case NativeAuthenticationError.inactiveAccount: key = "账号未启用，请联系管理员。"
    case NativeSessionFailure.storageUnavailable, is LoginCredentialError:
      key = "无法访问安全存储，请解锁设备后重试。"
    case APIError.unauthorized: key = "登录已过期，请重新登录。"
    case APIError.forbidden: key = "当前账号没有此操作权限。"
    case APIError.rateLimited: key = "请求过于频繁，请稍后再试。"
    case APIError.httpStatus(409): key = "服务状态已改变，请重试以重新检查。"
    case APIError.redirectRefused: key = "服务返回了重定向，请检查完整服务地址。"
    case APIError.cloudflareAccessRequired:
      key = "检测到 Cloudflare Access 网关验证，请先完成 Cloudflare Access 认证。"
    case APIError.invalidResponse, APIError.responseTooLarge:
      key = "服务响应无法解析，请检查后端版本和地址。"
    case APIError.timedOut: key = "连接超时，请重试或更改地址。"
    default: key = "无法连接服务，请重试或更改地址。"
    }
    return key
  }
}
