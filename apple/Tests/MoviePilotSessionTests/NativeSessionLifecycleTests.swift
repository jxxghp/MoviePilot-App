import Foundation
import MoviePilotAPI
import MoviePilotCore
import Testing

@testable import MoviePilotSession

/// 时序测试刻意让旧认证忽略取消，网络测试仍使用真实 URLSession。
@Suite(.serialized)
@MainActor
struct NativeSessionLifecycleTests {
  /// 初始化只创建管理员，不把密码再提交到登录，也不保留旧自动登录。
  @Test func initializesOnceAndRequiresExplicitLogin() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.old"
    let auth = try ControlledAuthentication(instance: instance)
    auth.configure(
      .success(try SessionLifecycleTestData.identity(instance)),
      initialization: .success(.required(configuredUsername: "admin")))
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let result = try await manager.initialize(
      instance, username: "admin", password: "Fixture123!", confirmation: "Fixture123!",
      apiKey: "synthetic-key-only-123456")
    #expect(result == .created && auth.initializationCount == 1 && auth.loginCount == 0)
    #expect(manager.state == .loginRequired(instance, reason: .initial))
    #expect(manager.currentSession == nil && store.values[instance.id] == nil)
  }

  /// 并发初始化已由其它客户端完成时，只转登录，不重复 POST 或清理原有凭据。
  @Test func detectsInitializationAlreadyCompletedElsewhere() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let result = try await manager.initialize(
      instance, username: "admin", password: "Fixture123!", confirmation: "Fixture123!",
      apiKey: "synthetic-key-only-123456")
    #expect(result == .alreadyInitialized && auth.initializationCount == 0)
    #expect(auth.loginCount == 0 && store.removedIDs.isEmpty && store.savedIDs.isEmpty)
  }

  /// 未初始化不读取或发送旧令牌，无保存令牌时显示原生登录状态。
  @Test func separatesInitializationAndLoginRequirements() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.old"
    let required = try ControlledAuthentication(instance: instance)
    required.configure(
      .failure(APIError.unauthorized),
      initialization: .success(.required(configuredUsername: "fixed-admin")))
    let ready = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [required, ready])
    #expect(try await manager.connect(instance) == nil)
    #expect(manager.state == .initializationRequired(instance, configuredUsername: "fixed-admin"))
    #expect(store.readIDs.isEmpty && required.restoreTokens.isEmpty)
    store.values = [:]
    #expect(try await manager.connect(instance) == nil)
    #expect(manager.state == .loginRequired(instance, reason: .initial))
    #expect(ready.loginCount == 0 && ready.restoreTokens.isEmpty)
  }

  /// 只有服务器身份成功后才写保持登录，稳定实例 UUID 不由地址重新生成。
  @Test func authenticatesAndUsesTheExistingUUIDSlot() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let other = UUID()
    let store = SessionTestTokenStore()
    store.values = [instance.id: "synthetic.old-user", other: "synthetic.other"]
    let auth = try ControlledAuthentication(instance: instance, token: "synthetic.new-user")
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try await manager.login(
      to: instance, username: "reader", password: "synthetic-only", remember: true)
    #expect(session.scope.instanceID == instance.id && session.scope.userID == 3)
    #expect(manager.state == .authenticated(session.snapshot))
    #expect(store.values == [instance.id: "synthetic.new-user", other: "synthetic.other"])
    #expect(store.removedIDs == [instance.id] && store.savedIDs == [instance.id])
    #expect(auth.loginCount == 1)
  }

  /// 资源 Cookie 过期不会清除主令牌；切换实例后旧句柄仍拦截后续取图。
  @Test func imageProxyUnauthorizedPreservesCurrentSession() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    let auth = try ControlledAuthentication(instance: instance, token: "synthetic.image-session")
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try await manager.login(
      to: instance, username: "reader", password: "synthetic-only", remember: true)
    let source = try #require(URL(string: "https://images.example/poster.jpg"))
    // 合成短效凭据用于模拟资源响应，不包含真实服务器签名。
    let payload = Data(#"{"purpose":"resource","exp":4102444800}"#.utf8)
      .base64EncodedString().replacingOccurrences(of: "=", with: "")
    let cookie = "MoviePilot=test.\(payload).signature"
    LifecycleHTTPProtocol.state.prepare(
      body: Data(#"{"success":true,"message":"","data":[]}"#.utf8),
      headers: [
        "Content-Type": "application/json", "Set-Cookie": "\(cookie); Path=/; HttpOnly; Secure",
      ])
    let endpoint = try APIEndpoint(path: ["discover", "tmdb_movies"])
    let _: APIResult<[String]> = try await session.request(endpoint)
    LifecycleHTTPProtocol.state.prepare(
      status: 401, body: Data(), headers: ["Content-Type": "image/jpeg"])
    await #expect(throws: APIError.unauthorized) {
      try await session.requestImage(source)
    }
    let imageRequest = try #require(LifecycleHTTPProtocol.state.requests().first?.request)
    #expect(imageRequest.url?.path.hasSuffix("/system/img/0") == true)
    #expect(imageRequest.value(forHTTPHeaderField: "Cookie") == cookie)
    #expect(imageRequest.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(manager.currentSession === session)
    #expect(manager.state == .authenticated(session.snapshot))
    #expect(store.values[instance.id] == "synthetic.image-session")
    let requestCount = LifecycleHTTPProtocol.state.requests().count
    manager.disconnect()
    await #expect(throws: NativeSessionFailure.invalidated) {
      try await session.requestImage(source)
    }
    #expect(LifecycleHTTPProtocol.state.requests().count == requestCount)
  }

  /// 旧管理弹窗的会话句柄不能在同实例重新登录或切换实例后发出凭据操作。
  @Test func passkeyManagementRejectsTheOriginalModalAfterSessionChanges() async throws {
    let a = try SessionLifecycleTestData.instance()
    for next in [a, try SessionLifecycleTestData.instance("b.test")] {
      let store = SessionTestTokenStore()
      let first = try ControlledAuthentication(instance: a)
      let second = try ControlledAuthentication(instance: next)
      let manager = SessionLifecycleTestData.manager(tokens: store, clients: [first, second])
      let old = try await manager.login(
        to: a, username: "member", password: "synthetic-only", remember: false)
      _ = try await manager.login(
        to: next, username: "member", password: "synthetic-only", remember: false)
      LifecycleHTTPProtocol.state.prepare(body: Data())
      let available = await NativePasskeyManagement.available(session: old, platform: "ios")
      #expect(!available)
      await #expect(throws: NativeSessionFailure.invalidated) {
        try await NativePasskeyManagement.list(session: old)
      }
      await #expect(throws: NativeSessionFailure.invalidated) {
        try await NativePasskeyManagement.delete(session: old, id: 1, password: "synthetic-only")
      }
      await #expect(throws: NativeSessionFailure.invalidated) {
        try await NativePasskeyManagement.confirmInstance(session: old, platform: "ios")
      }
      var systemCalls = 0
      await #expect(throws: NativeSessionFailure.invalidated) {
        try await NativePasskeyManagement.register(session: old, platform: "ios", name: "synthetic") { _ in
          systemCalls += 1
          return Data()
        }
      }
      #expect(systemCalls == 0 && LifecycleHTTPProtocol.state.requests().isEmpty)
    }
  }

  /// 入口确认只由当前管理员提交，且使用会话原地址而非任意客户端地址。
  @Test func passkeyInstanceConfirmationRequiresAdministrator() async throws {
    for administrator in [false, true] {
      let instance = try SessionLifecycleTestData.instance()
      let auth = try ControlledAuthentication(instance: instance)
      auth.configure(.success(try SessionIdentity(
        address: instance.address,
        user: SessionUser(id: 3, name: "synthetic", isSuperuser: administrator),
        accessToken: "synthetic.session")))
      let manager = SessionLifecycleTestData.manager(tokens: SessionTestTokenStore(), clients: [auth])
      let session = try await manager.login(
        to: instance, username: "synthetic", password: "synthetic-only", remember: false)
      LifecycleHTTPProtocol.state.prepare(body: Data(#"{"success":true,"message":"","data":{"available":true}}"#.utf8))
      if administrator {
        try await NativePasskeyManagement.confirmInstance(session: session, platform: "ios")
        let captured = try #require(LifecycleHTTPProtocol.state.requests().last)
        #expect(captured.request.httpMethod == "POST")
        #expect(captured.request.url?.path.hasSuffix("/mfa/passkey/native/instance") == true)
        let body = try #require(JSONSerialization.jsonObject(with: captured.body) as? [String: String])
        #expect(body["platform"] == "ios")
        #expect(body["instance_url"] == instance.address.url.absoluteString)
      } else {
        await #expect(throws: PasskeyFailure.invalid) {
          try await NativePasskeyManagement.confirmInstance(session: session, platform: "ios")
        }
        #expect(LifecycleHTTPProtocol.state.requests().isEmpty)
      }
    }
  }

  /// 原生通行密钥探测携带当前实例地址，并准确映射缺域名、地址不匹配与旧后端 404 原因。
  @Test func passkeyAvailabilityMapsServerDiagnosticReasons() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    let client = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [client])
    let session = try await manager.login(
      to: instance, username: "member", password: "synthetic-only", remember: false)

    LifecycleHTTPProtocol.state.prepare(
      body: Data(
        #"{"success":true,"message":"","data":{"available":false,"enabled":false,"reason":"instance_url_not_configured"}}"#
          .utf8))
    let missing = await NativePasskeyManagement.availability(session: session, platform: "ios")
    #expect(missing == NativePasskeyAvailability(available: false, reason: .instanceURLNotConfigured))
    let query = LifecycleHTTPProtocol.state.requests().last?.request.url?.query ?? ""
    #expect(query.contains("platform=ios"))
    #expect(query.contains("instance_url="))

    LifecycleHTTPProtocol.state.prepare(
      body: Data(
        #"{"success":true,"message":"","data":{"available":false,"enabled":false,"reason":"instance_url_mismatch"}}"#
          .utf8))
    let mismatch = await NativePasskeyManagement.availability(session: session, platform: "ios")
    #expect(mismatch == NativePasskeyAvailability(available: false, reason: .instanceURLMismatch))

    LifecycleHTTPProtocol.state.prepare(status: 404, body: Data("{}".utf8))
    let outdated = await NativePasskeyManagement.availability(session: session, platform: "ios")
    #expect(outdated == NativePasskeyAvailability(available: false, reason: .backendOutdated))
  }

  /// A→B→A 全部恢复后，保存记录独立且旧会话句柄与确认无法复用。
  @Test func switchesBetweenInstancesWithNewGenerations() async throws {
    let a = try SessionLifecycleTestData.instance()
    let b = try SessionLifecycleTestData.instance("b.test")
    let store = SessionTestTokenStore()
    store.values = [a.id: "synthetic.a", b.id: "synthetic.b"]
    let firstA = try ControlledAuthentication(instance: a, token: "synthetic.a")
    let firstB = try ControlledAuthentication(instance: b, userID: 4, token: "synthetic.b")
    let secondA = try ControlledAuthentication(instance: a, token: "synthetic.a")
    let manager = SessionLifecycleTestData.manager(
      tokens: store, clients: [firstA, firstB, secondA])
    let oldA = try #require(try await manager.connect(a))
    let sessionB = try #require(try await manager.connect(b))
    #expect(throws: NativeSessionFailure.invalidated) { try oldA.checkActive() }
    let newA = try #require(try await manager.connect(a))
    #expect(throws: NativeSessionFailure.invalidated) { try sessionB.checkActive() }
    #expect(newA.scope.generation != oldA.scope.generation)
    #expect(newA.scope.instanceID == oldA.scope.instanceID)
    #expect(manager.currentSession === newA)
    #expect(firstA.restoreTokens == ["synthetic.a"] && firstB.restoreTokens == ["synthetic.b"])
    #expect(store.values == [a.id: "synthetic.a", b.id: "synthetic.b"])
    #expect(store.removedIDs.isEmpty && store.savedIDs.isEmpty)
  }

  /// 同实例 B 登录迟到时，不能覆盖随后 C 的身份或删除 C 已保存的令牌。
  @Test func ignoresSupersededLoginEvenWhenCancellationIsIgnored() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    let b = try ControlledAuthentication(instance: instance, userID: 4, token: "synthetic.b")
    let c = try ControlledAuthentication(instance: instance, userID: 5, token: "synthetic.c")
    let identityB = try SessionLifecycleTestData.identity(instance, id: 4, token: "synthetic.b")
    b.configure(.success(identityB), hold: true)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [b, c])
    let lateB = Task {
      try await manager.login(
        to: instance, username: "b", password: "synthetic-only", remember: true)
    }
    defer { b.resolve(.failure(CancellationError())) }
    try await b.waitUntilPending()
    let currentC = try await manager.login(
      to: instance, username: "c", password: "synthetic-only", remember: true)
    b.resolve(.success(identityB))
    await #expect(throws: NativeSessionFailure.superseded) { try await lateB.value }
    #expect(manager.currentSession === currentC && currentC.user.id == 5)
    #expect(store.values[instance.id] == "synthetic.c")
    #expect(store.savedIDs == [instance.id] && store.removedIDs == [instance.id])
    #expect(b.cancellationCount > 0)
  }

  /// 注销发生在成功响应之前时，忽略取消的旧成功也不能重新建立会话。
  @Test func logoutWinsAgainstLateAuthentication() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let other = UUID()
    let store = SessionTestTokenStore()
    store.values = [instance.id: "synthetic.old", other: "synthetic.other"]
    let auth = try ControlledAuthentication(instance: instance)
    let identity = try SessionLifecycleTestData.identity(instance)
    auth.configure(.success(identity), hold: true)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let task = Task {
      try await manager.login(
        to: instance, username: "reader", password: "synthetic-only", remember: true)
    }
    defer { auth.resolve(.failure(CancellationError())) }
    try await auth.waitUntilPending()
    try manager.logout()
    auth.resolve(.success(identity))
    await #expect(throws: NativeSessionFailure.superseded) { try await task.value }
    #expect(manager.state == .loginRequired(instance, reason: .signedOut))
    #expect(manager.currentSession == nil && store.values == [other: "synthetic.other"])
    #expect(store.savedIDs.isEmpty)
  }

  /// 调用任务取消后即使收到了成功，也不写 Keychain 或发布已认证状态。
  @Test func callerCancellationPreventsPersistence() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    let auth = try ControlledAuthentication(instance: instance)
    let identity = try SessionLifecycleTestData.identity(instance)
    auth.configure(.success(identity), hold: true)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let task = Task {
      try await manager.login(
        to: instance, username: "reader", password: "synthetic-only", remember: true)
    }
    defer { auth.resolve(.failure(CancellationError())) }
    try await auth.waitUntilPending()
    task.cancel()
    auth.resolve(.success(identity))
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(manager.state == .loginRequired(instance, reason: .cancelled))
    #expect(store.values.isEmpty && store.savedIDs.isEmpty && store.removedIDs.isEmpty)
  }

  /// 早已取消的旧页面任务不能在进入协调器时结束当前仍有效的实例。
  @Test func preCancelledTaskDoesNotReplaceTheCurrentSession() async throws {
    let a = try SessionLifecycleTestData.instance()
    let b = try SessionLifecycleTestData.instance("b.test")
    let store = SessionTestTokenStore()
    store.values[a.id] = "synthetic.a"
    let authA = try ControlledAuthentication(instance: a)
    let authB = try ControlledAuthentication(instance: b)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [authA, authB])
    let sessionA = try #require(try await manager.connect(a))
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await manager.connect(b)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(
      manager.currentSession === sessionA && manager.state == .authenticated(sessionA.snapshot))
    #expect(authA.cancellationCount == 0 && authB.restoreTokens.isEmpty)
    #expect(store.values == [a.id: "synthetic.a"] && store.removedIDs.isEmpty)
  }

  /// 恢复 401 才清理过期记录；离线和 403 保留保存令牌且不自动重试。
  @Test(arguments: [APIError.unauthorized, .forbidden, .unavailable])
  func separatesRestoreFailureAndRevocation(_ error: APIError) async throws {
    let instance = try SessionLifecycleTestData.instance()
    let other = UUID()
    let store = SessionTestTokenStore()
    store.values = [instance.id: "synthetic.saved", other: "synthetic.other"]
    let auth = try ControlledAuthentication(instance: instance)
    auth.configure(.failure(error))
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    await #expect(throws: error) { try await manager.connect(instance) }
    if error == .unauthorized {
      #expect(manager.state == .loginRequired(instance, reason: .expired))
      #expect(store.values[instance.id] == nil && store.removedIDs == [instance.id])
    } else {
      #expect(manager.state == .failed(instance, .api(error)))
      #expect(store.values[instance.id] == "synthetic.saved" && store.removedIDs.isEmpty)
    }
    #expect(store.values[other] == "synthetic.other" && auth.restoreTokens.count == 1)
  }

  /// 不保持登录必须真正移除旧账号记录，断开连接不顺带删除其它实例。
  @Test func clearsOldCredentialsWhenRememberIsDisabled() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let other = UUID()
    let store = SessionTestTokenStore()
    store.values = [instance.id: "synthetic.old-account", other: "synthetic.other"]
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try await manager.login(
      to: instance, username: "reader", password: "synthetic-only", remember: false)
    #expect(store.values == [other: "synthetic.other"] && store.savedIDs.isEmpty)
    manager.disconnect()
    #expect(manager.state == .disconnected)
    #expect(throws: NativeSessionFailure.invalidated) { try session.checkActive() }
    #expect(store.values == [other: "synthetic.other"])
  }

  /// 清理失败不能背后继续用旧账号保持登录；写入失败也不发布新身份。
  @Test(arguments: [false, true])
  func failsClosedWhenSecureStorageFails(_ failsSaving: Bool) async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.old-account"
    if failsSaving { store.failsSaving = true } else { store.failingRemoval.insert(instance.id) }
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    await #expect(throws: NativeSessionFailure.storageUnavailable) {
      try await manager.login(
        to: instance, username: "reader", password: "synthetic-only", remember: true)
    }
    #expect(
      manager.currentSession == nil && manager.state == .failed(instance, .storageUnavailable))
    #expect(throws: NativeSessionFailure.notAuthenticated) { try manager.requireSession() }
    if failsSaving {
      #expect(store.values[instance.id] == nil)
    } else {
      #expect(store.values[instance.id] == "synthetic.old-account" && store.savedIDs.isEmpty)
    }
  }

  /// 退出清理失败时，旧内存句柄仍立即失效，不能因 Keychain 错误继续操作。
  @Test func invalidatesMemoryEvenWhenLogoutStorageFails() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.saved"
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try #require(try await manager.connect(instance))
    store.failingRemoval.insert(instance.id)
    #expect(throws: NativeSessionFailure.storageUnavailable) { try manager.logout() }
    #expect(throws: NativeSessionFailure.invalidated) { try session.checkActive() }
    #expect(
      manager.currentSession == nil && manager.state == .failed(instance, .storageUnavailable))
  }

  /// 多验证方式只改变等待用户输入的状态，不保存令牌或继续发出密码请求。
  @Test func exposesMFAWithoutSavingAnIdentity() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    let auth = try ControlledAuthentication(instance: instance)
    let challenge = NativeAuthenticationError.verificationRequired(methods: ["otp", "passkey"])
    auth.configure(.failure(challenge))
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    await #expect(throws: challenge) {
      try await manager.login(
        to: instance, username: "reader", password: "synthetic-only", remember: true)
    }
    #expect(manager.state == .verificationRequired(instance, methods: ["otp", "passkey"]))
    #expect(store.savedIDs.isEmpty && store.removedIDs.isEmpty && auth.loginCount == 1)
  }

  /// 当前 API 403 保留会话，401 只终止本代次与对应实例记录。
  @Test(arguments: [403, 401])
  func handlesAPIAuthenticationFailuresPerSession(_ status: Int) async throws {
    let instance = try SessionLifecycleTestData.instance()
    let other = UUID()
    let store = SessionTestTokenStore()
    store.values = [instance.id: "synthetic.saved", other: "synthetic.other"]
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try #require(try await manager.connect(instance))
    LifecycleHTTPProtocol.state.prepare(status: status)
    await #expect(throws: status == 401 ? APIError.unauthorized : .forbidden) {
      try await session.request(APIEndpoint(path: ["media", "search"]), as: Int.self)
    }
    if status == 401 {
      #expect(manager.currentSession == nil && store.values[instance.id] == nil)
      #expect(manager.state == .loginRequired(instance, reason: .expired))
    } else {
      #expect(manager.currentSession === session && store.values[instance.id] == "synthetic.saved")
    }
    #expect(store.values[other] == "synthetic.other")
    #expect(LifecycleHTTPProtocol.state.requests().count == 1)
  }

  /// 权限刷新后，旧确认句柄不能在发出新请求时继续使用原权限。
  @Test func rechecksPermissionsAfterConfirmation() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.saved"
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try #require(try await manager.connect(instance))
    let permission = PermissionRequirement(category: .search, feature: "search.resource")
    try session.checkActive(requiring: permission)
    let revoked = try SessionLifecycleTestData.identity(
      instance, permissions: NativePermissions(features: ["search.resource": false]))
    auth.configure(.success(revoked))
    _ = try await session.refreshUser()
    LifecycleHTTPProtocol.state.prepare()
    await #expect(throws: NativeSessionFailure.permissionDenied) {
      try await session.perform(
        APIEndpoint(path: ["download"], method: .post), requiring: permission)
    }
    #expect(LifecycleHTTPProtocol.state.requests().isEmpty)
    #expect(manager.state == .authenticated(session.snapshot))
    #expect(!session.user.allows(permission))
  }

  /// 权限在网络等待中收窄时，返回结果也不能交付给已无权的原生页面。
  @Test func rechecksPermissionsWhenARequestReturns() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.saved"
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try #require(try await manager.connect(instance))
    let permission = PermissionRequirement(category: .search)
    LifecycleHTTPProtocol.state.prepare(hold: true)
    let task = Task {
      try await session.request(APIEndpoint(path: ["search"]), as: Int.self, requiring: permission)
    }
    defer { task.cancel() }
    try await LifecycleHTTPProtocol.waitUntilRequested()
    auth.configure(
      .success(
        try SessionLifecycleTestData.identity(
          instance, permissions: NativePermissions(search: false))))
    _ = try await session.refreshUser()
    LifecycleHTTPProtocol.completeHeld(body: Data(#"{"success":true,"message":"","data":1}"#.utf8))
    await #expect(throws: NativeSessionFailure.permissionDenied) { try await task.value }
    #expect(manager.currentSession === session && LifecycleHTTPProtocol.state.requests().count == 1)
  }

  /// 实例切换取消旧的实际 API 请求，新实例不接收旧成功或取消回写。
  @Test func cancelsOnlyTheOldInstancesAPIRequests() async throws {
    let a = try SessionLifecycleTestData.instance()
    let b = try SessionLifecycleTestData.instance("b.test")
    let store = SessionTestTokenStore()
    store.values = [a.id: "synthetic.a", b.id: "synthetic.b"]
    let authA = try ControlledAuthentication(instance: a)
    let authB = try ControlledAuthentication(instance: b, userID: 4)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [authA, authB])
    let sessionA = try #require(try await manager.connect(a))
    LifecycleHTTPProtocol.state.prepare(hold: true)
    let task = Task { try await sessionA.request(APIEndpoint(path: ["search"]), as: Int.self) }
    defer { task.cancel() }
    try await LifecycleHTTPProtocol.waitUntilRequested()
    let sessionB = try #require(try await manager.connect(b))
    await #expect(throws: NativeSessionFailure.invalidated) { try await task.value }
    #expect(manager.currentSession === sessionB && sessionB.user.id == 4)
    #expect(store.values == [a.id: "synthetic.a", b.id: "synthetic.b"])
  }

  /// 旧权限刷新忽略取消后返回 401，也不能清理新账号的保存记录。
  @Test func ignoresLate401FromAnOldGeneration() async throws {
    let a = try SessionLifecycleTestData.instance()
    let b = try SessionLifecycleTestData.instance("b.test")
    let store = SessionTestTokenStore()
    store.values = [a.id: "synthetic.a", b.id: "synthetic.b"]
    let authA = try ControlledAuthentication(instance: a)
    let authB = try ControlledAuthentication(instance: b, userID: 4)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [authA, authB])
    let sessionA = try #require(try await manager.connect(a))
    authA.configure(.failure(APIError.unauthorized), hold: true)
    let task = Task { try await sessionA.refreshUser() }
    defer { authA.resolve(.failure(CancellationError())) }
    try await authA.waitUntilPending()
    let sessionB = try #require(try await manager.connect(b))
    authA.resolve(.failure(APIError.unauthorized))
    await #expect(throws: NativeSessionFailure.invalidated) { try await task.value }
    #expect(manager.currentSession === sessionB && store.values[b.id] == "synthetic.b")
    #expect(store.removedIDs.isEmpty)
  }

  /// 同代次的权限刷新乱序也必须以最后发起的确认为准，不能恢复旧权限或误注销。
  @Test(arguments: [false, true])
  func discardsSupersededPermissionRefresh(_ oldUnauthorized: Bool) async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.saved"
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try #require(try await manager.connect(instance))
    let oldIdentity = try SessionLifecycleTestData.identity(instance)
    let revoked = try SessionLifecycleTestData.identity(
      instance, permissions: NativePermissions(search: false))
    auth.configure(.success(oldIdentity), hold: true)
    let older = Task { try await session.refreshUser() }
    defer { auth.resolve(.failure(CancellationError())) }
    try await auth.waitUntilPending()
    let newer = Task { try await session.refreshUser() }
    try await auth.waitUntilPending(2)
    auth.resolveOne(.success(revoked), newest: true)
    #expect(try await newer.value.permissions.search == false)
    auth.resolveOne(oldUnauthorized ? .failure(APIError.unauthorized) : .success(oldIdentity))
    await #expect(throws: NativeSessionFailure.superseded) { try await older.value }
    #expect(manager.currentSession === session && !session.user.permissions.search)
    #expect(store.values[instance.id] == "synthetic.saved" && store.removedIDs.isEmpty)
  }

  /// 旧初始化返回后不能读取旧令牌，更不能在新实例下面继续认证。
  @Test func rejectsLateInitializationBeforeReadingCredentials() async throws {
    let a = try SessionLifecycleTestData.instance()
    let b = try SessionLifecycleTestData.instance("b.test")
    let store = SessionTestTokenStore()
    store.values = [a.id: "synthetic.a", b.id: "synthetic.b"]
    let authA = try ControlledAuthentication(instance: a)
    let authB = try ControlledAuthentication(instance: b, userID: 4)
    authA.holdInitialization()
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [authA, authB])
    let old = Task { try await manager.connect(a) }
    defer { authA.resolveInitialization(.failure(CancellationError())) }
    try await authA.waitUntilInitializing()
    let current = try #require(try await manager.connect(b))
    authA.resolveInitialization(.success(.ready))
    await #expect(throws: NativeSessionFailure.superseded) { try await old.value }
    #expect(manager.currentSession === current && authA.restoreTokens.isEmpty)
    #expect(store.readIDs == [b.id] && store.removedIDs.isEmpty)
  }

  /// 旧保存令牌的成功恢复迟到时不替换新实例的成功身份。
  @Test func ignoresLateSavedTokenRestore() async throws {
    let a = try SessionLifecycleTestData.instance()
    let b = try SessionLifecycleTestData.instance("b.test")
    let store = SessionTestTokenStore()
    store.values = [a.id: "synthetic.a", b.id: "synthetic.b"]
    let authA = try ControlledAuthentication(instance: a)
    let authB = try ControlledAuthentication(instance: b, userID: 4)
    let identity = try SessionLifecycleTestData.identity(a)
    authA.configure(.success(identity), hold: true)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [authA, authB])
    let old = Task { try await manager.connect(a) }
    defer { authA.resolve(.failure(CancellationError())) }
    try await authA.waitUntilPending()
    let current = try #require(try await manager.connect(b))
    authA.resolve(.success(identity))
    await #expect(throws: NativeSessionFailure.superseded) { try await old.value }
    #expect(manager.currentSession === current && manager.state == .authenticated(current.snapshot))
    #expect(store.values == [a.id: "synthetic.a", b.id: "synthetic.b"])
    #expect(store.removedIDs.isEmpty && store.savedIDs.isEmpty)
  }

  /// 用户或地址漂移必须要求重新认证，不在原会话中静默替换身份。
  @Test func rejectsIdentityDrift() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.saved"
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try #require(try await manager.connect(instance))
    auth.configure(.success(try SessionLifecycleTestData.identity(instance, id: 4)))
    await #expect(throws: NativeSessionFailure.identityMismatch) { try await session.refreshUser() }
    #expect(manager.currentSession == nil && store.values[instance.id] == nil)
    #expect(manager.state == .failed(instance, .identityMismatch) && session.user.id == 3)
  }

  /// 客户端或认证结果来源不符时，不读取/改写其它实例的令牌。
  @Test(arguments: [false, true])
  func refusesMismatchedAuthenticationOrigins(_ wrongResult: Bool) async throws {
    let a = try SessionLifecycleTestData.instance()
    let b = try SessionLifecycleTestData.instance("b.test")
    let store = SessionTestTokenStore()
    let auth = try ControlledAuthentication(instance: wrongResult ? a : b)
    if wrongResult { auth.configure(.success(try SessionLifecycleTestData.identity(b))) }
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    await #expect(throws: NativeSessionFailure.identityMismatch) {
      try await manager.login(to: a, username: "reader", password: "synthetic-only", remember: true)
    }
    #expect(manager.currentSession == nil && store.savedIDs.isEmpty && store.removedIDs.isEmpty)
  }

  /// SSE 流和外部播放客户端收到 401 或令牌失效 403 时，也必须立刻使当前会话过期并回到登录态。
  @Test func expiresSessionWhenStreamEventsOrExternalClientGetsUnauthorized() async throws {
    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    store.values[instance.id] = "synthetic.stream-saved"
    let auth = try ControlledAuthentication(instance: instance)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [auth])
    let session = try #require(try await manager.connect(instance))

    LifecycleHTTPProtocol.state.prepare(status: 401)
    let stream = try session.streamEvents(
      APIEndpoint(path: ["agent", "chat", "stream"], responseContract: .eventStream))
    await #expect(throws: APIError.unauthorized) {
      for try await _ in stream {}
    }
    #expect(manager.currentSession == nil && store.values[instance.id] == nil)
    #expect(manager.state == .loginRequired(instance, reason: .expired))

    store.values[instance.id] = "synthetic.external-saved"
    let auth2 = try ControlledAuthentication(instance: instance)
    let manager2 = SessionLifecycleTestData.manager(tokens: store, clients: [auth2])
    let session2 = try #require(try await manager2.connect(instance))
    session2.handleExternalUnauthorized()
    #expect(manager2.currentSession == nil && store.values[instance.id] == nil)
    #expect(manager2.state == .loginRequired(instance, reason: .expired))
  }

  /// 会话初始化时一次性缓存 JWT `exp`：已过期令牌立即判定过期，未来令牌与非 JWT 占位令牌保持活跃。
  @Test func cachesJWTExpirationAtInitialization() async throws {
    func syntheticJWT(exp: Int) -> String {
      let header = Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8)
        .base64EncodedString().replacingOccurrences(of: "=", with: "")
      let payload = Data(#"{"exp":\#(exp)}"#.utf8)
        .base64EncodedString().replacingOccurrences(of: "=", with: "")
      return "\(header).\(payload).signature"
    }

    let instance = try SessionLifecycleTestData.instance()
    let store = SessionTestTokenStore()
    let futureJWT = syntheticJWT(exp: 4_102_444_800)
    let expiredJWT = syntheticJWT(exp: 1_000_000)

    let futureAuth = try ControlledAuthentication(instance: instance, token: futureJWT)
    let manager = SessionLifecycleTestData.manager(tokens: store, clients: [futureAuth])
    let activeSession = try await manager.login(
      to: instance, username: "reader", password: "synthetic-only", remember: false)
    #expect(!activeSession.isTokenExpired(now: Date(timeIntervalSince1970: 1_700_000_000)))
    #expect(activeSession.isTokenExpired(now: Date(timeIntervalSince1970: 4_102_444_801)))

    let expiredAuth = try ControlledAuthentication(instance: instance, token: expiredJWT)
    let manager2 = SessionLifecycleTestData.manager(tokens: store, clients: [expiredAuth])
    let expiredSession = try await manager2.login(
      to: instance, username: "reader", password: "synthetic-only", remember: false)
    #expect(expiredSession.isTokenExpired(now: Date(timeIntervalSince1970: 1_700_000_000)))
    #expect(throws: NativeSessionFailure.invalidated) { try expiredSession.checkActive() }
  }
}
