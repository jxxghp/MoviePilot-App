import Foundation
import MoviePilotCore
import UIKit
@preconcurrency import WebKit
import XCTest

@testable import MoviePilot

/// 实际生产壳、池和 UIKit chooser 的接线回归，不注入文件或手调 open-panel delegate。
@MainActor
final class PluginHTMLFilePoolTests: XCTestCase {
  /// 同一 WebView 热复用必须创建新绑定，两次真实 picker 均在物理关闭后归还共享租约。
  func testReacquiredWebViewPresentsFreshHTMLFilePanel() async throws {
    guard #available(iOS 18.4, *) else { throw XCTSkip("自定义 HTML open-panel 需要 iOS 18.4") }
    let pool = PluginWebViewPool.shared
    // App-hosted 测试使用全新无登录模拟器，只重置本测试的临时运行时槽，不写入实例或凭据。
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness)
    let context = try localContext()
    let slot = pool.acquire(context: context)
    harness.host(slot)
    let ready = expectation(description: "production-pool-shell-ready")
    slot.whenShellReady { ready.fulfill() }
    await fulfillment(of: [ready], timeout: 15)
    XCTAssertTrue(slot.isShellReady)
    let originalWebView = slot.webView
    let originalStore = originalWebView.htmlFileStore

    let firstPicker = try await openDocumentPicker(in: slot, harness: harness)
    let firstBinding = try XCTUnwrap(slot.htmlFilePanel)
    assertSharedLeaseBusy()
    pool.release(slot)
    XCTAssertNil(slot.htmlFilePanel)
    try await waitForPhysicalCloseAndSharedRelease(firstPicker, harness: harness)

    let reused = pool.acquire(context: context)
    harness.host(reused)
    XCTAssertTrue(reused === slot)
    XCTAssertTrue(reused.webView === originalWebView)
    XCTAssertTrue(reused.webView.htmlFileStore === originalStore)
    let secondPicker = try await openDocumentPicker(in: reused, harness: harness)
    let secondBinding = try XCTUnwrap(reused.htmlFilePanel)
    XCTAssertFalse(secondBinding === firstBinding)
    assertSharedLeaseBusy()
    pool.release(reused)
    XCTAssertNil(reused.htmlFilePanel)
    try await waitForPhysicalCloseAndSharedRelease(secondPicker, harness: harness)
  }

  /// 注入 WebContent 终止通知进入正式池回调，实际 UIKit 界面必须消失后才释放共享租约。
  func testInjectedProcessTerminationDismissesActualHTMLFilePanel() async throws {
    guard #available(iOS 18.4, *) else { throw XCTSkip("自定义 HTML open-panel 需要 iOS 18.4") }
    let pool = PluginWebViewPool.shared
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness)
    let slot = pool.acquire(context: try localContext())
    harness.host(slot)
    let ready = expectation(description: "terminated-pool-shell-ready")
    slot.whenShellReady { ready.fulfill() }
    await fulfillment(of: [ready], timeout: 15)
    XCTAssertTrue(slot.isShellReady)
    let picker = try await openDocumentPicker(in: slot, harness: harness)
    assertSharedLeaseBusy()
    var notified = false
    slot.onProcessTerminated = { notified = true }

    // 仅注入进程终止事件，不声称真实杀死 WebContent；撤销、dismissal 与 gate 都走生产代码。
    pool.webViewWebContentProcessDidTerminate(slot.webView)
    XCTAssertTrue(notified)
    XCTAssertEqual(slot.state, .disposed)
    XCTAssertNil(slot.htmlFilePanel)
    XCTAssertNil(slot.ensureHTMLFilePanel())
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
  }

  /// 注入原场景后台通知，正式 observer 必须关闭真实 picker，但不伪称系统场景已经后台化。
  func testSourceSceneBackgroundNotificationDismissesActualHTMLFilePanel() async throws {
    guard #available(iOS 18.4, *) else { throw XCTSkip("自定义 HTML open-panel 需要 iOS 18.4") }
    let pool = PluginWebViewPool.shared
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness)
    let slot = pool.acquire(context: try localContext())
    harness.host(slot)
    let ready = expectation(description: "scene-background-pool-shell-ready")
    slot.whenShellReady { ready.fulfill() }
    await fulfillment(of: [ready], timeout: 15)
    XCTAssertTrue(slot.isShellReady)
    let picker = try await openDocumentPicker(in: slot, harness: harness)
    let binding = try XCTUnwrap(slot.htmlFilePanel)
    let sourceScene = try XCTUnwrap(slot.htmlFileScene)
    XCTAssertTrue(sourceScene === harness.window.windowScene)
    assertSharedLeaseBusy()

    // 只注入原场景的系统通知；撤销、UIKit dismissal 和租约释放仍走生产接线。
    NotificationCenter.default.post(
      name: UIScene.didEnterBackgroundNotification, object: sourceScene)
    XCTAssertNil(slot.htmlFilePanel)
    XCTAssertNil(slot.htmlFileScene)
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
    XCTAssertEqual(slot.state, .active)
    XCTAssertTrue(pool.currentActiveSlot === slot)
    XCTAssertNotNil(slot.sessionContext)

    // 本测试没有让场景实际退后台，继续操作可验证旧 coordinator 未在同一 WebView 中复活。
    let nextPicker = try await openDocumentPicker(in: slot, harness: harness)
    XCTAssertFalse(slot.htmlFilePanel === binding)
    pool.release(slot)
    try await waitForPhysicalCloseAndSharedRelease(nextPicker, harness: harness)
  }

  /// 真实主框架 hash 跳转保留当前 chooser，随后实际换文档导航撤销它并释放系统租约。
  func testFragmentNavigationPreservesPanelAndDocumentNavigationClosesIt() async throws {
    guard #available(iOS 18.4, *) else { throw XCTSkip("自定义 HTML open-panel 需要 iOS 18.4") }
    let pool = PluginWebViewPool.shared
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness)
    let slot = pool.acquire(context: try localContext())
    harness.host(slot)
    let ready = expectation(description: "navigation-pool-shell-ready")
    slot.whenShellReady { ready.fulfill() }
    await fulfillment(of: [ready], timeout: 15)
    XCTAssertTrue(slot.isShellReady)
    let picker = try await openDocumentPicker(in: slot, harness: harness)
    let binding = try XCTUnwrap(slot.htmlFilePanel)
    let store = slot.webView.htmlFileStore
    assertSharedLeaseBusy()

    // hashchange 由真实 WebKit 导航触发，不构造 WKNavigationAction，也不替换正式 delegate。
    let fragment = "pool-file-panel-" + UUID().uuidString
    let fragmentResult = try await slot.webView.callAsyncJavaScript(
      """
      window.__poolNavigationDocument = fragment;
      return await new Promise(resolve => {
        const timer = setTimeout(() => resolve({ observed: false }), 5000);
        window.addEventListener('hashchange', () => {
          clearTimeout(timer);
          resolve({
            observed: true, hash: location.hash,
            sameInput: document.getElementById('pool-file-input')?.type === 'file'
          });
        }, { once: true });
        location.hash = fragment;
      });
      """, arguments: ["fragment": fragment], in: nil, contentWorld: .page)
    let sameDocument = try XCTUnwrap(fragmentResult as? [String: Any])
    guard sameDocument["observed"] as? Bool == true else {
      XCTFail("真实 WebKit 未交付 hashchange，不能把未执行的导航当作保留窗口的证据")
      throw HTMLFilePoolFailure.navigationTimedOut
    }
    XCTAssertEqual(sameDocument["hash"] as? String, "#" + fragment)
    XCTAssertEqual(sameDocument["sameInput"] as? Bool, true)
    XCTAssertTrue(slot.htmlFilePanel === binding)
    XCTAssertTrue(harness.presenter.presentedViewController === picker)
    XCTAssertTrue(picker.presentingViewController === harness.presenter)
    XCTAssertTrue(picker.viewIfLoaded?.window === harness.window)
    XCTAssertFalse(picker.isBeingDismissed)
    assertSharedLeaseBusy()

    // 同源包内 HTML 的 query 改变会实际重载文档，无后端访问或认证数据。
    var destination = URLComponents(
      url: PluginShellSchemeHandler.entryURL, resolvingAgainstBaseURL: false)
    destination?.queryItems = [URLQueryItem(name: "pool-navigation", value: UUID().uuidString)]
    let destinationURL = try XCTUnwrap(destination?.url)
    XCTAssertNotNil(slot.webView.load(URLRequest(url: destinationURL)))
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
    try await waitForDocumentURL(destinationURL, in: slot.webView)
    XCTAssertNil(slot.htmlFilePanel)
    XCTAssertTrue(slot.webView.htmlFileStore === store)
    let freshDocument = try await slot.webView.callAsyncJavaScript(
      """
      return document.readyState === 'complete'
        && typeof window.__poolNavigationDocument === 'undefined'
        && document.getElementById('pool-file-input') === null;
      """, arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(freshDocument as? Bool, true)
  }

  /// 停驻 A 终止或已失效时拒绝恢复，前台 B 的上下文、活动身份和共享租约均保持有效。
  func testParkedInvalidationPreservesNewActiveSlotAndLease() throws {
    for invalidation in ["process-termination", "disposed-consume"] {
      let pool = PluginWebViewPool.shared
      let capsules = PluginCapsuleManager.shared
      pool.resetForSessionChange()
      let context = try localContext()
      let a = pool.acquire(context: context)
      let pluginID = "pool-test-A-" + invalidation
      let snapshot = PluginCapsuleSnapshot.from(
        pluginID: pluginID, fallbackName: "A", payload: [:])
      capsules.parkSession(
        MinimizedPluginSession(
          pluginID: pluginID, pluginName: "A", surface: .dataPage,
          pluginHasPage: true, serverURL: context.address.url, slot: a, snapshot: snapshot))
      let bContext = PluginShellSchemeHandler.SessionContext(
        address: context.address, accessToken: "", resourceCookie: nil, locale: "en-US")
      let b = pool.acquire(context: bContext)
      b.activePluginID = "pool-test-B"
      b.activePluginName = "B"
      defer {
        if capsules.isSlotParked(a) { capsules.closeAndRelease() }
        pool.release(a, forceDispose: true)
        pool.release(b, forceDispose: true)
        pool.resetForSessionChange()
      }
      let bLease = try XCTUnwrap(
        PluginDeviceInteractionCoordinator.shared.acquire(owner: UUID(), kind: "test-active-B"))
      defer { PluginDeviceInteractionCoordinator.shared.release(bLease) }
      XCTAssertTrue(capsules.currentSession?.slot === a)
      XCTAssertTrue(pool.currentActiveSlot === b)

      if invalidation == "process-termination" {
        var notified = false
        a.onProcessTerminated = { notified = true }
        // 显式注入 A 的终止事件，不声称真实杀进程；B 仍是 pool 当前活动槽。
        pool.webViewWebContentProcessDidTerminate(a.webView)
        XCTAssertTrue(notified)
      } else {
        // 独立注入已失效状态，验证 consume 自身防御，不依赖终止回调先清掉 capsule。
        a.state = .disposed
        XCTAssertNil(
          capsules.consumeMatchingSession(pluginID: pluginID, serverURL: context.address.url))
      }

      XCTAssertEqual(a.state, .disposed)
      XCTAssertNil(capsules.currentSession)
      XCTAssertNil(
        capsules.consumeMatchingSession(pluginID: pluginID, serverURL: context.address.url))
      XCTAssertTrue(pool.currentActiveSlot === b)
      XCTAssertEqual(b.state, .active)
      let preserved = try XCTUnwrap(b.sessionContext)
      XCTAssertEqual(preserved.address, bContext.address)
      XCTAssertEqual(preserved.accessToken, "")
      XCTAssertNil(preserved.resourceCookie)
      XCTAssertEqual(preserved.locale, "en-US")
      XCTAssertEqual(b.activePluginID, "pool-test-B")
      XCTAssertEqual(b.activePluginName, "B")
      XCTAssertTrue(PluginDeviceInteractionCoordinator.shared.owns(bLease))
      assertSharedLeaseBusy()
    }
  }

  /// 测试正常返回或抛错都先等待本窗口的真实关闭，再允许下一用例开始。
  private func registerCleanup(
    for harness: HTMLFilePoolWindow, file: StaticString = #filePath, line: UInt = #line
  ) {
    addTeardownBlock { try await harness.dispose(file: file, line: line) }
  }

  /// 空凭据仅供包内壳读取，本测试不挂载远程插件、不访问后端或持久化登录态。
  private func localContext() throws -> PluginShellSchemeHandler.SessionContext {
    .init(
      address: try ServerAddress("http://127.0.0.1:3001"), accessToken: "",
      resourceCookie: nil, locale: "zh-CN")
  }

  /// 真实 JS 默认激活经生产 Pool delegate 打开文档选择器，只观察 UIKit 的呈现完成。
  private func openDocumentPicker(
    in slot: PooledPluginWebView, harness: HTMLFilePoolWindow
  ) async throws -> UIDocumentPickerViewController {
    let presented = expectation(description: "production-pool-document-picker-presented")
    harness.presenter.onPresentationCompleted = { controller in
      XCTAssertTrue(controller is UIDocumentPickerViewController)
      presented.fulfill()
    }
    defer { harness.presenter.onPresentationCompleted = nil }
    _ = try await slot.webView.callAsyncJavaScript(
      """
      const old = document.getElementById('pool-file-input');
      if (old) old.remove();
      const input = document.createElement('input');
      input.id = 'pool-file-input';
      input.type = 'file';
      input.accept = '.txt';
      document.body.append(input);
      input.click();
      return null;
      """, arguments: [:], in: nil, contentWorld: .page)
    await fulfillment(of: [presented], timeout: 5)
    let picker = try XCTUnwrap(
      harness.presenter.presentedViewController as? UIDocumentPickerViewController)
    XCTAssertTrue(picker.presentingViewController === harness.presenter)
    XCTAssertTrue(picker.viewIfLoaded?.window === harness.window)
    XCTAssertFalse(picker.isBeingPresented)
    XCTAssertFalse(picker.allowsMultipleSelection)
    return picker
  }

  /// 测试模块直接读取默认 shared，重复链接或生产遗漏共享协调器都会暴露为意外可获取。
  private func assertSharedLeaseBusy(file: StaticString = #filePath, line: UInt = #line) {
    let unexpected = PluginDeviceInteractionCoordinator.shared.acquire(
      owner: UUID(), kind: "test-html-pool")
    XCTAssertNil(unexpected, file: file, line: line)
    if let unexpected { PluginDeviceInteractionCoordinator.shared.release(unexpected) }
  }

  /// 观察实际 UIKit 关闭与真实 gate，不用固定延时或假 ACK 冒充窗口已经消失。
  private func waitForPhysicalCloseAndSharedRelease(
    _ picker: UIDocumentPickerViewController, harness: HTMLFilePoolWindow,
    file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
      if let lease = PluginDeviceInteractionCoordinator.shared.acquire(
        owner: UUID(), kind: "test-html-pool")
      {
        defer { PluginDeviceInteractionCoordinator.shared.release(lease) }
        XCTAssertNil(harness.presenter.presentedViewController, file: file, line: line)
        XCTAssertNil(picker.presentingViewController, file: file, line: line)
        XCTAssertNil(picker.viewIfLoaded?.window, file: file, line: line)
        return
      }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("实际 picker 已请求关闭，但共享租约未归还", file: file, line: line)
    throw HTMLFilePoolFailure.closeTimedOut
  }

  /// 等待真实页面提交与加载结束，不能只把发起 load 当作换文档已经完成。
  private func waitForDocumentURL(
    _ url: URL, in webView: WKWebView, file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
      if webView.url == url, !webView.isLoading { return }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("真实 WebKit 未完成预期的换文档导航", file: file, line: line)
    throw HTMLFilePoolFailure.navigationTimedOut
  }
}

/// 只描述运行时接线测试失败，不包含用户文件或认证数据。
private enum HTMLFilePoolFailure: Error {
  case closeTimedOut
  case navigationTimedOut
}

/// 独立前台窗口持有本测试借出的槽位，保留正式 WebView 的 delegate 与包内资源配置。
@MainActor
private final class HTMLFilePoolWindow {
  let window: UIWindow
  let presenter: HTMLFilePoolPresentationObserver
  private weak var previousKeyWindow: UIWindow?
  private var ownedSlots: [PooledPluginWebView] = []

  /// 只借用前台 scene，窗口关闭后恢复原 key window，不改 App 的持久会话。
  init() throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first {
        $0.activationState == .foregroundActive
      })
    previousKeyWindow = scene.windows.first { $0.isKeyWindow }
    window = UIWindow(windowScene: scene)
    presenter = HTMLFilePoolPresentationObserver()
    window.rootViewController = presenter
    window.windowLevel = .alert + 1
    window.makeKeyAndVisible()
    presenter.view.layoutIfNeeded()
  }

  /// 将真实池槽放入来源控制器响应链，不替换其 WKUIDelegate 或 tracker。
  func host(_ slot: PooledPluginWebView) {
    if !ownedSlots.contains(where: { $0 === slot }) { ownedSlots.append(slot) }
    slot.webView.frame = presenter.view.bounds
    slot.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    presenter.view.addSubview(slot.webView)
    presenter.view.layoutIfNeeded()
  }

  /// 先撤销自有槽，实际转场、控制器关联与租约均结束后才拆窗口；超时只记失败，不伪造 ACK。
  func dispose(file: StaticString = #filePath, line: UInt = #line) async throws {
    presenter.onPresentationCompleted = nil
    for slot in ownedSlots {
      PluginWebViewPool.shared.release(slot, forceDispose: true)
    }
    PluginWebViewPool.shared.resetForSessionChange()
    let failureDeadline = Date().addingTimeInterval(10)
    var reportedFailure = false
    while true {
      if presenter.allPresentationsClosed,
        let probe = PluginDeviceInteractionCoordinator.shared.acquire(
          owner: UUID(), kind: "test-html-pool-teardown")
      {
        PluginDeviceInteractionCoordinator.shared.release(probe)
        break
      }
      if !reportedFailure, Date() >= failureDeadline {
        XCTFail(
          "本测试的真实系统窗口或共享租约未结束；继续等待真实关闭，不能让残留状态进入下一用例",
          file: file, line: line)
        reportedFailure = true
      }
      // 不在超时后强制清 shared；无法返回的生产关闭由 runner 的整项时间上限报告失败。
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    ownedSlots.removeAll()
    window.isHidden = true
    window.rootViewController = nil
    if let previousKeyWindow, !previousKeyWindow.isHidden { previousKeyWindow.makeKey() }
  }
}

/// 透传 UIKit 的真实 present，仅在系统 completion 后通知测试观察者。
@MainActor
private final class HTMLFilePoolPresentationObserver: UIViewController {
  var onPresentationCompleted: ((UIViewController) -> Void)?
  private var pendingPresentations = 0
  private var ownedPresentations: [UIViewController] = []

  /// present 返回时可能尚无 UIKit 关联，只有 completion 与全部真实拆除条件都成立才算关闭。
  var allPresentationsClosed: Bool {
    pendingPresentations == 0 && presentedViewController == nil
      && ownedPresentations.allSatisfy { controller in
        controller.presentingViewController == nil
          && controller.viewIfLoaded?.window == nil
          && !controller.isBeingPresented && !controller.isBeingDismissed
      }
  }

  /// 不模拟 chooser、不调用选文件 delegate，保持 UIKit 自己的呈现与动画流程。
  override func present(
    _ viewControllerToPresent: UIViewController, animated flag: Bool,
    completion: (() -> Void)? = nil
  ) {
    ownedPresentations.append(viewControllerToPresent)
    pendingPresentations += 1
    super.present(viewControllerToPresent, animated: flag) { [weak self] in
      completion?()
      guard let self else { return }
      pendingPresentations -= 1
      onPresentationCompleted?(viewControllerToPresent)
    }
  }
}
