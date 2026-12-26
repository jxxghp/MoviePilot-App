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
    let slot = try await acquireReadyShell(
      in: harness, context: context, description: "production-pool-shell-ready")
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
    let slot = try await acquireReadyShell(
      in: harness, context: try localContext(), description: "terminated-pool-shell-ready")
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
    let slot = try await acquireReadyShell(
      in: harness, context: try localContext(), description: "scene-background-pool-shell-ready")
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
    let slot = try await acquireReadyShell(
      in: harness, context: try localContext(), description: "navigation-pool-shell-ready")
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
    let navigation = HTMLFilePoolNavigationObserver(slot: slot, destination: destinationURL)
    defer {
      addNavigationDiagnostic(navigation, name: "actual-main-load-navigation")
      navigation.restore()
    }
    navigation.start()
    let token = try XCTUnwrap(slot.webView.load(URLRequest(url: destinationURL)))
    navigation.bind(token)
    try await waitForNavigationAndClose(navigation, picker: picker, harness: harness)
    XCTAssertEqual(slot.webView.url, destinationURL)
    XCTAssertNil(slot.htmlFilePanel)
    XCTAssertTrue(slot.webView.htmlFileStore === store)
    try await assertFreshDocument(
      in: slot, navigation: navigation, marker: "__poolNavigationDocument",
      name: "actual-main-load-document")
  }

  /// 同源同 URL 的旁支 iframe 导航不影响当前选择器，只有 owner 换文档才撤销它。
  func testOwnerIframeNavigationClosesOnlyItsActualHTMLFilePanel() async throws {
    try await checkOwnerIframeInvalidation(removingOwner: false)
  }

  /// 从真实 DOM 移除 owner iframe 必须关闭系统选择器，旧回调不能关闭后续窗口。
  func testOwnerIframeRemovalClosesOnlyItsActualHTMLFilePanel() async throws {
    try await checkOwnerIframeInvalidation(removingOwner: true)
  }

  /// 生命周期探测与迟到 release 只观察已有绑定，不能在撤销后重新创建协调器。
  func testIframeLifecycleProbesDoNotCreateHTMLFilePanel() async throws {
    let (slot, harness) = try await readyHTMLSlot()
    XCTAssertNil(slot.htmlFilePanel)
    try await installSiblingIframes(in: slot)
    XCTAssertNil(slot.htmlFilePanel)
    let picker = try await openDocumentPicker(in: slot, harness: harness)
    slot.revokeHTMLFilePanel()
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
    try await navigateIframe("pool-other-frame", in: slot)
    XCTAssertNil(slot.htmlFilePanel)
    let reply = try await slot.webView.callAsyncJavaScript(
      "return window.prompt(marker, JSON.stringify({action: 'release', nonce: 'obsolete'}));",
      arguments: ["marker": PluginHTMLFilePanelCoordinator.promptMarker],
      in: nil, contentWorld: .page)
    XCTAssertTrue(reply is NSNull)
    XCTAssertNil(slot.htmlFilePanel)
  }

  /// 实际 owner hashchange 保留系统窗口，同 base 新 fragment 的 POST 表单仍必须换文档关闭。
  func testOwnerIframeHashPreservesPanelButPostClosesIt() async throws {
    let (slot, harness) = try await readyHTMLSlot()
    try await installSiblingIframes(in: slot)
    let picker = try await openDocumentPicker(
      in: slot, harness: harness, frameID: "pool-owner-frame")
    let binding = try XCTUnwrap(slot.htmlFilePanel)
    #if DEBUG
      var policyObservations: [[String: String]] = []
      slot.onHTMLFrameNavigationPolicyObserved = { action in
        policyObservations.append([
          "targetFrameURL": action.targetFrame?.request.url?.absoluteString ?? "nil",
          "sourceFrameURL": action.sourceFrame.request.url?.absoluteString ?? "nil",
          "destination": action.request.url?.absoluteString ?? "nil",
          "navigationType": String(action.navigationType.rawValue),
          "method": action.request.httpMethod ?? "nil",
          "body": action.request.httpBody.map { String($0.count) } ?? "nil",
          "bodyStream": action.request.httpBodyStream == nil ? "nil" : "present",
        ])
      }
      defer { slot.onHTMLFrameNavigationPolicyObserved = nil }
    #endif
    let fragment = "iframe-hash-" + UUID().uuidString
    let observed = try await slot.webView.callAsyncJavaScript(
      """
      const child = document.getElementById('pool-owner-frame').contentWindow;
      child.__poolPostDocument = true;
      return await new Promise(resolve => {
        const timer = setTimeout(() => resolve(false), 5000);
        child.addEventListener('hashchange', () => {
          clearTimeout(timer);
          resolve(child.location.hash === '#' + fragment
            && !!child.document.getElementById('pool-file-input'));
        }, {once: true});
        child.location.hash = fragment;
      });
      """, arguments: ["fragment": fragment], in: nil, contentWorld: .page)
    XCTAssertEqual(observed as? Bool, true)
    #if DEBUG
      let observation = try JSONSerialization.data(
        withJSONObject: policyObservations, options: [.prettyPrinted, .sortedKeys])
      let attachment = XCTAttachment(data: observation, uniformTypeIdentifier: "public.json")
      attachment.name = "actual-owner-hash-policy-metadata"
      attachment.lifetime = .keepAlways
      add(attachment)
    #endif
    XCTAssertTrue(slot.htmlFilePanel === binding)
    assertPickerPresented(picker, harness: harness)
    assertSharedLeaseBusy()

    let loaded = try await slot.webView.callAsyncJavaScript(
      """
      const frame = document.getElementById('pool-owner-frame');
      const child = frame.contentWindow;
      const destination = new URL(child.location.href);
      destination.hash = fragment;
      return await new Promise(resolve => {
        const finish = value => {
          clearTimeout(timer);
          frame.removeEventListener('load', onLoad);
          resolve(value);
        };
        const onLoad = () => finish(frame.contentWindow.location.href === destination.href
          && !frame.contentWindow.__poolPostDocument
          && !frame.contentDocument.getElementById('pool-file-input'));
        const timer = setTimeout(() => finish(false), 5000);
        frame.addEventListener('load', onLoad);
        const form = child.document.createElement('form');
        form.method = 'POST';
        form.action = destination.href;
        child.document.body.append(form);
        form.submit();
      });
      """, arguments: ["fragment": "iframe-post-" + UUID().uuidString],
      in: nil, contentWorld: .page)
    XCTAssertEqual(loaded as? Bool, true, "必须实际 load 并看到新文档，不能仅以 policy 决定代替导航证据")
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
  }

  /// 先真实改变同一文档的 URL 再复核原 frame，固定异步 owner 查询晚于 URL 变化的策略边界。
  func testDelayedOwnerProbeUsesCapturedFrameSourceAfterDOMHashChanges() async throws {
    let (slot, harness) = try await readyHTMLSlot()
    try await installSiblingIframes(in: slot)
    let picker = try await openDocumentPicker(
      in: slot, harness: harness, frameID: "pool-owner-frame")
    let frame = try await captureOwnerFrame(in: slot)
    let sourceURL = try XCTUnwrap(frame.request.url)
    var destination = try XCTUnwrap(
      URLComponents(url: sourceURL, resolvingAgainstBaseURL: false))
    destination.fragment = "delayed-owner-probe-" + UUID().uuidString
    let destinationURL = try XCTUnwrap(destination.url)
    // history.replaceState 真实改变当前 DOM URL 但不发起另一条导航；随后显式调用正式 policy seam。
    // 这不冒充真实 WKNavigationDelegate 被挂起，也不伪造 frame、nonce、JS 返回值或 chooser。
    let changed = try await slot.webView.callAsyncJavaScript(
      """
      const child = document.getElementById('pool-owner-frame').contentWindow;
      child.__poolDelayedProbeDocument = true;
      child.history.replaceState({ policySeam: true }, '', destination);
      return {
        href: child.location.href,
        sameDocument: child.__poolDelayedProbeDocument === true,
        sameInput: !!child.document.getElementById('pool-file-input')
      };
      """, arguments: ["destination": destinationURL.absoluteString],
      in: nil, contentWorld: .page)
    let document = try XCTUnwrap(changed as? [String: Any])
    XCTAssertEqual(document["href"] as? String, destinationURL.absoluteString)
    XCTAssertEqual(document["sameDocument"] as? Bool, true)
    XCTAssertEqual(document["sameInput"] as? Bool, true)
    XCTAssertEqual(frame.request.url, sourceURL)
    assertPickerPresented(picker, harness: harness)
    let checked = expectation(description: "delayed-owner-frame-policy-finished")
    slot.prepareHTMLFrameNavigation(frame, to: destinationURL, allowsFragmentOnly: true) { policy in
      XCTAssertEqual(policy, .allow)
      checked.fulfill()
    }
    await fulfillment(of: [checked], timeout: 5)
    assertPickerPresented(picker, harness: harness)
    assertSharedLeaseBusy()
    PluginWebViewPool.shared.release(slot)
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
  }

  /// 原 owner 的真实同 URL GET 赋值仍替换文档，不能把 URL 相等宽松地当作 hash 豁免。
  func testOwnerIframeSameURLGetReplacesDocumentAndClosesPanel() async throws {
    let (slot, harness) = try await readyHTMLSlot()
    try await installSiblingIframes(in: slot)
    let picker = try await openDocumentPicker(
      in: slot, harness: harness, frameID: "pool-owner-frame")
    let loaded = try await slot.webView.callAsyncJavaScript(
      """
      const frame = document.getElementById('pool-owner-frame');
      const child = frame.contentWindow;
      const destination = child.location.href;
      child.__poolSameURLDocument = true;
      return await new Promise(resolve => {
        const finish = value => {
          clearTimeout(timer);
          frame.removeEventListener('load', onLoad);
          resolve(value);
        };
        const onLoad = () => finish(frame.contentWindow.location.href === destination
          && !frame.contentWindow.__poolSameURLDocument
          && !frame.contentDocument.getElementById('pool-file-input'));
        const timer = setTimeout(() => finish(false), 5000);
        frame.addEventListener('load', onLoad);
        child.location.href = destination;
      });
      """, arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(loaded as? Bool, true, "必须真实加载同 URL 新文档，不能只观察 policy 决定")
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
  }

  /// owner 先真实切换 hash 后，以 reload 保留完整 URL 换文档，不能借旧 source 快照豁免关闭。
  func testOwnerIframeReloadAfterHashClosesActualPanel() async throws {
    let (slot, harness) = try await readyHTMLSlot()
    try await installSiblingIframes(in: slot)
    let picker = try await openDocumentPicker(
      in: slot, harness: harness, frameID: "pool-owner-frame")
    let binding = try XCTUnwrap(slot.htmlFilePanel)
    #if DEBUG
      var policyObservations: [[String: String]] = []
      slot.onHTMLFrameNavigationPolicyObserved = { action in
        policyObservations.append([
          "targetFrameURL": action.targetFrame?.request.url?.absoluteString ?? "nil",
          "sourceFrameURL": action.sourceFrame.request.url?.absoluteString ?? "nil",
          "destination": action.request.url?.absoluteString ?? "nil",
          "navigationType": String(action.navigationType.rawValue),
          "method": action.request.httpMethod ?? "nil",
        ])
      }
      defer { slot.onHTMLFrameNavigationPolicyObserved = nil }
    #endif
    let fragment = "iframe-reload-" + UUID().uuidString
    let hashChanged = try await slot.webView.callAsyncJavaScript(
      """
      const child = document.getElementById('pool-owner-frame').contentWindow;
      child.__poolReloadDocument = true;
      return await new Promise(resolve => {
        const timer = setTimeout(() => resolve(false), 5000);
        child.addEventListener('hashchange', () => {
          clearTimeout(timer);
          resolve(child.location.hash === '#' + fragment
            && child.__poolReloadDocument === true
            && !!child.document.getElementById('pool-file-input'));
        }, {once: true});
        child.location.hash = fragment;
      });
      """, arguments: ["fragment": fragment], in: nil, contentWorld: .page)
    XCTAssertEqual(hashChanged as? Bool, true)
    XCTAssertTrue(slot.htmlFilePanel === binding)
    assertPickerPresented(picker, harness: harness)
    assertSharedLeaseBusy()

    let loaded = try await slot.webView.callAsyncJavaScript(
      """
      const frame = document.getElementById('pool-owner-frame');
      const child = frame.contentWindow;
      const destination = child.location.href;
      return await new Promise(resolve => {
        const finish = value => {
          clearTimeout(timer);
          frame.removeEventListener('load', onLoad);
          resolve(value);
        };
        const onLoad = () => finish(frame.contentWindow.location.href === destination
          && !frame.contentWindow.__poolReloadDocument
          && !frame.contentDocument.getElementById('pool-file-input'));
        const timer = setTimeout(() => finish(false), 5000);
        frame.addEventListener('load', onLoad);
        child.location.reload();
      });
      """, arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(loaded as? Bool, true, "必须保留带 hash 的完整 URL 并实际加载新文档")
    #if DEBUG
      let observation = try JSONSerialization.data(
        withJSONObject: policyObservations, options: [.prettyPrinted, .sortedKeys])
      let attachment = XCTAttachment(data: observation, uniformTypeIdentifier: "public.json")
      attachment.name = "actual-owner-reload-after-hash-policy-metadata"
      attachment.lifetime = .keepAlways
      add(attachment)
    #endif
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
  }

  /// 主 frame 的真实 POST 即使只改变 fragment 也不能沿用旧文档的系统选择器。
  func testMainFramePostWithChangedFragmentClosesActualPanel() async throws {
    let (slot, harness) = try await readyHTMLSlot()
    let picker = try await openDocumentPicker(in: slot, harness: harness)
    _ = try await slot.webView.callAsyncJavaScript(
      "window.__poolPostDocument = true; return true;",
      arguments: [:], in: nil, contentWorld: .page)
    var components = URLComponents(
      url: try XCTUnwrap(slot.webView.url), resolvingAgainstBaseURL: false)
    components?.fragment = "main-post-" + UUID().uuidString
    let destination = try XCTUnwrap(components?.url)
    let navigation = HTMLFilePoolNavigationObserver(
      slot: slot, destination: destination, bindsOnCommit: true)
    defer {
      addNavigationDiagnostic(navigation, name: "actual-main-post-navigation")
      navigation.restore()
    }
    // 用真正 HTML 表单触发 WebKit POST；原生 load(URLRequest) 不能预设为新文档。
    navigation.start()
    let submitted = try await slot.webView.callAsyncJavaScript(
      """
      const form = document.createElement('form');
      form.method = 'POST';
      form.action = destination;
      const field = document.createElement('input');
      field.name = 'pool-post';
      field.value = '1';
      form.append(field);
      document.body.append(form);
      form.submit();
      return true;
      """, arguments: ["destination": destination.absoluteString],
      in: nil, contentWorld: .page)
    XCTAssertEqual(submitted as? Bool, true)
    try await waitForNavigationAndClose(navigation, picker: picker, harness: harness)
    XCTAssertEqual(slot.webView.url, destination)
    try await assertFreshDocument(
      in: slot, navigation: navigation, marker: "__poolPostDocument",
      name: "actual-main-post-document")
    XCTAssertNil(slot.htmlFilePanel)
  }

  /// 使用真实 child frame 登记正式策略事务，在 Task 开始前撤销并热复用，所有回调只取消一次。
  func testPendingFramePoliciesCancelSynchronouslyBeforeSlotReuse() async throws {
    let (slot, harness) = try await readyHTMLSlot()
    try await installSiblingIframes(in: slot)
    let picker = try await openDocumentPicker(
      in: slot, harness: harness, frameID: "pool-owner-frame")
    let received = expectation(description: "real-child-frame-policy-boundary")
    let observer = HTMLFilePoolFrameObserver()
    var frame: WKFrameInfo?
    observer.onFrame = { value in
      frame = value
      received.fulfill()
    }
    let content = slot.webView.configuration.userContentController
    content.add(observer, name: "poolFramePolicyBoundary")
    defer { content.removeScriptMessageHandler(forName: "poolFramePolicyBoundary") }
    _ = try await slot.webView.callAsyncJavaScript(
      "document.getElementById('pool-owner-frame').contentWindow.webkit.messageHandlers.poolFramePolicyBoundary.postMessage(null); return true;",
      arguments: [:], in: nil, contentWorld: .page)
    await fulfillment(of: [received], timeout: 5)
    let actualFrame = try XCTUnwrap(frame)
    XCTAssertFalse(actualFrame.isMainFrame)
    var decisions: [WKNavigationActionPolicy] = []
    for _ in 0..<3 {
      slot.prepareHTMLFrameNavigation(
        actualFrame, to: PluginShellSchemeHandler.entryURL, allowsFragmentOnly: false
      ) { decisions.append($0) }
    }
    XCTAssertTrue(decisions.isEmpty)
    // 同一 actor turn 内调用正式 release，不能等异步 frame 查询完成才结算策略。
    PluginWebViewPool.shared.release(slot)
    XCTAssertEqual(decisions, [.cancel, .cancel, .cancel])
    try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
    let reused = PluginWebViewPool.shared.acquire(context: try localContext())
    XCTAssertTrue(reused === slot)
    harness.host(reused)
    let nextPicker = try await openDocumentPicker(in: reused, harness: harness)
    let nextBinding = try XCTUnwrap(reused.htmlFilePanel)
    _ = try await reused.webView.callAsyncJavaScript(
      "return document.getElementById('pool-file-input')?.type === 'file';",
      arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(decisions, [.cancel, .cancel, .cancel])
    XCTAssertTrue(reused.htmlFilePanel === nextBinding)
    assertPickerPresented(nextPicker, harness: harness)
    assertSharedLeaseBusy()
  }

  /// 新建包内无凭据会话并等待正式 shell ready，清理由真实窗口终态控制。
  private func readyHTMLSlot() async throws -> (PooledPluginWebView, HTMLFilePoolWindow) {
    guard #available(iOS 18.4, *) else { throw XCTSkip("自定义 HTML open-panel 需要 iOS 18.4") }
    let pool = PluginWebViewPool.shared
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness)
    let slot = try await acquireReadyShell(
      in: harness, context: try localContext(), description: "additional-html-pool-shell-ready")
    XCTAssertTrue(slot.isShellReady)
    return (slot, harness)
  }

  /// 仅从真实 owner 的 WebKit 消息取 frame 快照，不手造 frame 或替换生产 delegate。
  private func captureOwnerFrame(in slot: PooledPluginWebView) async throws -> WKFrameInfo {
    let received = expectation(description: "captured-owner-frame-before-dom-url-change")
    let observer = HTMLFilePoolFrameObserver()
    var frame: WKFrameInfo?
    observer.onFrame = { value in
      frame = value
      received.fulfill()
    }
    let content = slot.webView.configuration.userContentController
    content.add(observer, name: "poolDelayedOwnerProbe")
    defer { content.removeScriptMessageHandler(forName: "poolDelayedOwnerProbe") }
    _ = try await slot.webView.callAsyncJavaScript(
      "document.getElementById('pool-owner-frame').contentWindow.webkit.messageHandlers.poolDelayedOwnerProbe.postMessage(null); return true;",
      arguments: [:], in: nil, contentWorld: .page)
    await fulfillment(of: [received], timeout: 5)
    let actualFrame = try XCTUnwrap(frame)
    XCTAssertFalse(actualFrame.isMainFrame)
    return actualFrame
  }

  /// 通过真实 iframe 事件与 UIKit 呈现验证归属，不手造导航动作或把 DOM 事件当关闭 ACK。
  private func checkOwnerIframeInvalidation(
    removingOwner: Bool, file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    guard #available(iOS 18.4, *) else { throw XCTSkip("自定义 HTML open-panel 需要 iOS 18.4") }
    let pool = PluginWebViewPool.shared
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness, file: file, line: line)
    let slot = try await acquireReadyShell(
      in: harness, context: try localContext(), description: "iframe-owner-production-shell-ready")
    XCTAssertTrue(slot.isShellReady, file: file, line: line)
    try await installSiblingIframes(in: slot)
    let ownerPicker = try await openDocumentPicker(
      in: slot, harness: harness, frameID: "pool-owner-frame")
    let ownerBinding = try XCTUnwrap(slot.htmlFilePanel, file: file, line: line)
    let oldDelegate = try XCTUnwrap(ownerPicker.delegate, file: file, line: line)
    assertSharedLeaseBusy(file: file, line: line)

    try await navigateIframe("pool-other-frame", in: slot)
    XCTAssertTrue(slot.htmlFilePanel === ownerBinding, file: file, line: line)
    assertPickerPresented(ownerPicker, harness: harness, file: file, line: line)
    assertSharedLeaseBusy(file: file, line: line)
    let originalOwnerStillValid = try await slot.webView.callAsyncJavaScript(
      """
      const input = document.getElementById('pool-owner-frame')
        ?.contentDocument?.getElementById('pool-file-input');
      return input?.type === 'file' && input.files.length === 0;
      """, arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(originalOwnerStillValid as? Bool, true, file: file, line: line)

    if removingOwner {
      let removed = try await slot.webView.callAsyncJavaScript(
        """
        const frame = document.getElementById('pool-owner-frame');
        if (!frame) return false;
        frame.remove();
        return !frame.isConnected && !document.getElementById('pool-owner-frame');
        """, arguments: [:], in: nil, contentWorld: .page)
      guard removed as? Bool == true else {
        XCTFail("真实 DOM 未移除 owner iframe", file: file, line: line)
        throw HTMLFilePoolFailure.navigationTimedOut
      }
    } else {
      try await navigateIframe("pool-owner-frame", in: slot)
    }
    // load/remove 只证明 owner 变更；真实 UIKit 拆除与 gate 归还仍须独立等到。
    try await waitForPhysicalCloseAndSharedRelease(
      ownerPicker, harness: harness, file: file, line: line)
    XCTAssertEqual(slot.state, .active, file: file, line: line)
    XCTAssertTrue(pool.currentActiveSlot === slot, file: file, line: line)

    let nextPicker = try await openDocumentPicker(in: slot, harness: harness)
    let nextBinding = try XCTUnwrap(slot.htmlFilePanel, file: file, line: line)
    XCTAssertFalse(nextPicker === ownerPicker, file: file, line: line)
    // 仅注入旧 picker 的迟到取消回调，不声称用户选择或取消了任何文件。
    oldDelegate.documentPickerWasCancelled?(ownerPicker)
    await Task.yield()
    // 旧旁支继续导航，不能关闭已经归主 frame 的新 chooser。
    try await navigateIframe("pool-other-frame", in: slot)
    XCTAssertTrue(slot.htmlFilePanel === nextBinding, file: file, line: line)
    assertPickerPresented(nextPicker, harness: harness, file: file, line: line)
    assertSharedLeaseBusy(file: file, line: line)
    pool.release(slot)
    try await waitForPhysicalCloseAndSharedRelease(
      nextPicker, harness: harness, file: file, line: line)
  }

  /// 两个独立子 frame 使用完全相同的包内 URL，不能靠 URL 不同推断其 owner。
  private func installSiblingIframes(in slot: PooledPluginWebView) async throws {
    let loaded = try await slot.webView.callAsyncJavaScript(
      """
      const load = id => new Promise(resolve => {
        const frame = document.createElement('iframe');
        frame.id = id;
        const finish = value => {
          clearTimeout(timer);
          frame.onload = null;
          resolve(value);
        };
        const timer = setTimeout(() => finish(false), 5000);
        frame.onload = () => {
          if (frame.contentWindow?.location.href === frameURL) finish(true);
        };
        frame.src = frameURL;
        document.body.append(frame);
      });
      const values = await Promise.all([load('pool-owner-frame'), load('pool-other-frame')]);
      return values.every(Boolean)
        && document.getElementById('pool-owner-frame').contentWindow.location.href
          === document.getElementById('pool-other-frame').contentWindow.location.href;
      """, arguments: ["frameURL": PluginShellSchemeHandler.entryURL.absoluteString],
      in: nil, contentWorld: .page)
    guard loaded as? Bool == true else {
      XCTFail("两个同源同 URL 的真实 iframe 未完成加载")
      throw HTMLFilePoolFailure.navigationTimedOut
    }
  }

  /// 子 frame 的 query 变化必须收到实际 load 且看见新文档，超时不能冒充导航完成。
  private func navigateIframe(_ frameID: String, in slot: PooledPluginWebView) async throws {
    var destination = URLComponents(
      url: PluginShellSchemeHandler.entryURL, resolvingAgainstBaseURL: false)
    destination?.queryItems = [
      URLQueryItem(name: "pool-iframe-navigation", value: UUID().uuidString)
    ]
    let url = try XCTUnwrap(destination?.url)
    let loaded = try await slot.webView.callAsyncJavaScript(
      """
      const frame = document.getElementById(frameID);
      if (!frame) return false;
      return await new Promise(resolve => {
        const finish = value => {
          clearTimeout(timer);
          frame.removeEventListener('load', onLoad);
          resolve(value);
        };
        const onLoad = () => {
          if (frame.contentWindow?.location.href !== destinationURL) return;
          finish(frame.contentDocument?.getElementById('pool-file-input') === null);
        };
        const timer = setTimeout(() => finish(false), 5000);
        frame.addEventListener('load', onLoad);
        frame.src = destinationURL;
      });
      """, arguments: ["frameID": frameID, "destinationURL": url.absoluteString],
      in: nil, contentWorld: .page)
    guard loaded as? Bool == true else {
      XCTFail("真实 iframe 未完成预期的换文档导航")
      throw HTMLFilePoolFailure.navigationTimedOut
    }
  }

  /// 旁支导航或旧回调之后检查原系统窗口仍真正关联，而非仅保留一个控制器引用。
  private func assertPickerPresented(
    _ picker: UIDocumentPickerViewController, harness: HTMLFilePoolWindow,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertTrue(harness.presenter.presentedViewController === picker, file: file, line: line)
    XCTAssertTrue(picker.presentingViewController === harness.presenter, file: file, line: line)
    XCTAssertTrue(picker.viewIfLoaded?.window === harness.window, file: file, line: line)
    XCTAssertFalse(picker.isBeingPresented, "原 chooser 不应重新进入呈现转场", file: file, line: line)
    XCTAssertFalse(picker.isBeingDismissed, "保留原文档时 chooser 不应进入关闭转场", file: file, line: line)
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

  /// 正式 park 关闭 SDK 的真实系统选择器；恢复后沿用同一服务并可再次请求。
  func testParkRevokesActualSDKPickerAndRestoredSessionCanPickAgain() async throws {
    let pool = PluginWebViewPool.shared
    let capsules = PluginCapsuleManager.shared
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness)
    let context = try localContext()
    let slot = pool.acquire(context: context)
    harness.host(slot)
    slot.bindActivePlugin(id: "pool-sdk-owner", name: "SDK Owner")
    try await waitForProductionShellReady(slot, description: "park-sdk-production-shell-ready")
    let service = try await waitForService(pluginID: "pool-sdk-owner")

    for requestID in ["park-sdk-A", "park-sdk-B"] {
      let presented = expectation(description: requestID + "-actual-picker-presented")
      harness.presenter.onPresentationCompleted = { controller in
        XCTAssertTrue(controller is UIDocumentPickerViewController)
        presented.fulfill()
      }
      _ = try await slot.webView.callAsyncJavaScript(
        """
        if (!window.__poolSDKResponses) {
          window.__poolSDKResponses = [];
          const original = window.__mpPluginHostReceive;
          // 正式 setter 故意不向外部 hook 暴露 response；仅在测试入口透明记录并原样转交 dispatcher。
          Object.defineProperty(window, '__mpPluginHostReceive', {
            configurable: true,
            value: envelope => {
              if (envelope?.type === 'bridge.response') window.__poolSDKResponses.push(envelope.payload);
              return original?.(envelope);
            }
          });
        }
        window.webkit.messageHandlers.mpPluginHostV2.postMessage({
          protocol: 'moviepilot.pluginHost', major: 2, type: 'device.pickFile',
          payload: { requestId: requestID, accept: ['text/plain'], multiple: false }
        });
        return null;
        """, arguments: ["requestID": requestID], in: nil, contentWorld: .page)
      await fulfillment(of: [presented], timeout: 5)
      harness.presenter.onPresentationCompleted = nil
      let picker = try XCTUnwrap(
        harness.presenter.presentedViewController as? UIDocumentPickerViewController)
      assertSharedLeaseBusy()
      capsules.parkSession(
        MinimizedPluginSession(
          pluginID: "pool-sdk-owner", pluginName: "SDK Owner", surface: .dataPage,
          pluginHasPage: true, serverURL: context.address.url, slot: slot,
          snapshot: .from(pluginID: "pool-sdk-owner", fallbackName: "SDK Owner", payload: [:])))
      try await waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
      let responses = try await slot.webView.callAsyncJavaScript(
        "return window.__poolSDKResponses.filter(item => item.requestId === requestID);",
        arguments: ["requestID": requestID], in: nil, contentWorld: .page)
      let replies = try XCTUnwrap(responses as? [[String: Any]])
      XCTAssertEqual(replies.count, 1)
      let reply = try XCTUnwrap(replies.first)
      XCTAssertEqual(reply["ok"] as? Bool, false)
      XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? String, "HOST_DISPOSED")
      let restored = try XCTUnwrap(
        capsules.consumeMatchingSession(pluginID: "pool-sdk-owner", serverURL: context.address.url))
      pool.activateRestoredSlot(restored.slot)
      harness.host(restored.slot)
      XCTAssertTrue(PluginNativeCapabilitiesService.latestActiveService === service)
      XCTAssertEqual(service.activePluginID, "pool-sdk-owner")
      XCTAssertEqual(service.activePluginName, "SDK Owner")
    }
  }

  /// 停驻插件的服务身份归本桥，绑定另一插件或清理空桥都不能改写它。
  func testParkedServiceIdentitySurvivesAnotherPluginBindingAndEmptyBridgeCleanup() async throws {
    let pool = PluginWebViewPool.shared
    pool.resetForSessionChange()
    let harness = try HTMLFilePoolWindow()
    registerCleanup(for: harness)
    let context = try localContext()
    let a = pool.acquire(context: context)
    harness.host(a)
    a.bindActivePlugin(id: "pool-owner-A", name: "Plugin A")
    try await waitForProductionShellReady(a, description: "owner-A-production-shell-ready")
    let serviceA = try await waitForService(pluginID: "pool-owner-A")
    XCTAssertEqual(serviceA.activePluginName, "Plugin A")

    let capsules = PluginCapsuleManager.shared
    capsules.parkSession(
      MinimizedPluginSession(
        pluginID: "pool-owner-A", pluginName: "Plugin A", surface: .dataPage,
        pluginHasPage: true, serverURL: context.address.url, slot: a,
        snapshot: .from(pluginID: "pool-owner-A", fallbackName: "Plugin A", payload: [:])))
    let b = pool.acquire(context: context)
    harness.host(b)
    b.bindActivePlugin(id: "pool-owner-B", name: "Plugin B")
    // B 尚未懒创建能力服务时，旧的 static pending/latest 绑定会在这里污染 A。
    XCTAssertEqual(serviceA.activePluginID, "pool-owner-A")
    XCTAssertEqual(serviceA.activePluginName, "Plugin A")
    let emptyBridge = PluginHostBridgeV2()
    emptyBridge.revokeTransientNativeInteractions()
    emptyBridge.cleanupNativeCapabilities()
    XCTAssertTrue(PluginNativeCapabilitiesService.latestActiveService === serviceA)

    try await waitForProductionShellReady(b, description: "owner-B-production-shell-ready")
    let serviceB = try await waitForService(pluginID: "pool-owner-B")
    XCTAssertFalse(serviceB === serviceA)
    // 同一 frame 的消息依序处理；后续 info 回包证明旧 sync 确实已经经过正式桥。
    let staleContextProbe = try await b.webView.callAsyncJavaScript(
      """
      return await new Promise(resolve => {
        const descriptor = Object.getOwnPropertyDescriptor(window, '__mpPluginHostReceive');
        const original = window.__mpPluginHostReceive;
        const timer = setTimeout(() => {
          Object.defineProperty(window, '__mpPluginHostReceive', descriptor);
          resolve(false);
        }, 5000);
        // 保留正式分派器和每个真实回包，仅透明观察本探针，不用被保护的外部 setter。
        Object.defineProperty(window, '__mpPluginHostReceive', {
          configurable: true,
          value: envelope => {
            const result = original?.(envelope);
            if (envelope?.type === 'bridge.response'
                && envelope.payload?.requestId === 'stale-context-probe') {
              clearTimeout(timer);
              Object.defineProperty(window, '__mpPluginHostReceive', descriptor);
              resolve(envelope.payload.ok === true);
            }
            return result;
          }
        });
        const send = (type, payload) => window.webkit.messageHandlers.mpPluginHostV2.postMessage({
          protocol: 'moviepilot.pluginHost', major: 2, type, payload
        });
        send('plugin.context.sync', { pluginId: 'pool-owner-A', pluginName: 'Stale A' });
        send('device.info', { requestId: 'stale-context-probe' });
      });
      """, arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(staleContextProbe as? Bool, true)
    XCTAssertEqual(serviceB.activePluginID, "pool-owner-B")
    XCTAssertEqual(serviceB.activePluginName, "Plugin B")
    b.bindActivePlugin(id: "pool-owner-B", name: "Renamed B")
    XCTAssertEqual(serviceB.activePluginName, "Renamed B")
    XCTAssertEqual(serviceA.activePluginID, "pool-owner-A")
    XCTAssertEqual(serviceA.activePluginName, "Plugin A")

    let restored = try XCTUnwrap(
      capsules.consumeMatchingSession(pluginID: "pool-owner-A", serverURL: context.address.url))
    pool.activateRestoredSlot(restored.slot)
    harness.host(restored.slot)
    restored.slot.bindActivePlugin(id: "pool-owner-A", name: "Restored A")
    let resumedService = try await waitForService(pluginID: "pool-owner-A")
    XCTAssertTrue(resumedService === serviceA)
    XCTAssertEqual(serviceA.activePluginName, "Restored A")
    XCTAssertEqual(serviceB.activePluginID, "pool-owner-B")
    XCTAssertEqual(serviceB.activePluginName, "Renamed B")
  }

  /// 仅在全新、未绑定插件的包内壳停滞于初始加载阶段时换槽一次，业务动作一律不重试。
  private func acquireReadyShell(
    in harness: HTMLFilePoolWindow, context: PluginShellSchemeHandler.SessionContext,
    description: String, file: StaticString = #filePath, line: UInt = #line
  ) async throws -> PooledPluginWebView {
    let pool = PluginWebViewPool.shared
    let slot = pool.acquire(context: context)
    harness.host(slot)
    do {
      try await waitForProductionShellReady(slot, description: description, file: file, line: line)
      return slot
    } catch HTMLFilePoolFailure.initialLoadStalled {
      try harness.discardUnpreparedSlot(slot)
      let replacement = pool.acquire(context: context)
      harness.host(replacement)
      try await waitForProductionShellReady(
        replacement, description: description + "-fresh-slot", file: file, line: line)
      return replacement
    }
  }

  /// 单独等待正式包内壳准备，记录系统冷启动状态，失败时禁止继续执行业务断言。
  private func waitForProductionShellReady(
    _ slot: PooledPluginWebView, description: String,
    file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    // CI 已实际观测 WebContent/Networking 启动约 29.5 秒；准备预算不改变 chooser 的 5 秒断言。
    let preparationBudget: TimeInterval = 45
    let started = ProcessInfo.processInfo.systemUptime
    let ready = XCTestExpectation(description: description)
    let previousTermination = slot.onProcessTerminated
    var observing = true
    var signaled = false
    var observedReady = false
    var observedTermination = slot.state == .disposed
    let finish: () -> Void = {
      guard observing, !signaled else { return }
      signaled = true
      ready.fulfill()
    }
    slot.onProcessTerminated = {
      if observing {
        observedTermination = true
        finish()
      }
      previousTermination?()
    }
    defer {
      observing = false
      slot.onProcessTerminated = previousTermination
    }
    slot.whenShellReady {
      guard observing else { return }
      observedReady = true
      finish()
    }
    if observedTermination { finish() }
    let result = await XCTWaiter.fulfillment(of: [ready], timeout: preparationBudget)
    let prepared =
      result == .completed && observedReady && !observedTermination
      && slot.isShellReady && slot.state != .disposed && slot.sessionContext != nil
    // 仅限尚未收到壳就绪信号、仍在加载首个本地文档的活动槽。加载完成后桥接失败必须报错。
    let stalled =
      result == .timedOut && !observedReady && !observedTermination
      && !slot.isShellReady && slot.state == .active && slot.sessionContext != nil
      && PluginWebViewPool.shared.currentActiveSlot === slot && slot.activePluginID.isEmpty
      && slot.webView.window != nil && slot.webView.isLoading
      && slot.webView.estimatedProgress <= 0.1
      && slot.webView.url == PluginShellSchemeHandler.entryURL
    let diagnostics: [String: Any] = [
      "initialLoadStalled": stalled,
      "phase": "production-shell-preparation",
      "description": description,
      "elapsedSeconds": ProcessInfo.processInfo.systemUptime - started,
      "budgetSeconds": preparationBudget,
      "waiterResult": String(describing: result),
      "observedShellReady": observedReady,
      "observedProcessTermination": observedTermination,
      "disposed": slot.state == .disposed,
      "shellReady": slot.isShellReady,
      "slotState": String(describing: slot.state),
      "hasSessionContext": slot.sessionContext != nil,
      "currentActiveSlot": PluginWebViewPool.shared.currentActiveSlot === slot,
      "url": slot.webView.url?.absoluteString ?? "nil",
      "isLoading": slot.webView.isLoading,
      "estimatedProgress": slot.webView.estimatedProgress,
      "hasWindow": slot.webView.window != nil,
      "prepared": prepared,
      "sourceFile": String(describing: file),
      "sourceLine": line,
    ]
    let data = try JSONSerialization.data(
      withJSONObject: diagnostics, options: [.prettyPrinted, .sortedKeys])
    let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
    attachment.name = description + "-preparation"
    attachment.lifetime = .keepAlways
    add(attachment)
    guard prepared else {
      let diagnosticText = String(decoding: data, as: UTF8.self)
      if stalled { throw HTMLFilePoolFailure.initialLoadStalled(diagnosticText) }
      throw HTMLFilePoolFailure.shellPreparationFailed(diagnosticText)
    }
  }

  /// 观察实际壳发送的 context.sync，不为测试直接创建或替换桥的服务。
  private func waitForService(pluginID: String) async throws -> PluginNativeCapabilitiesService {
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
      if let service = PluginNativeCapabilitiesService.latestActiveService,
        service.activePluginID == pluginID
      {
        return service
      }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("正式壳未创建并绑定本插件的能力服务")
    throw HTMLFilePoolFailure.navigationTimedOut
  }

  /// 空凭据仅供包内壳读取，本测试不挂载远程插件、不访问后端或持久化登录态。
  private func localContext() throws -> PluginShellSchemeHandler.SessionContext {
    .init(
      address: try ServerAddress("http://127.0.0.1:3001"), accessToken: "",
      resourceCookie: nil, locale: "zh-CN")
  }

  /// 指定真实主/子 frame 的 input 经正式 Pool delegate 激活，只观察 UIKit 呈现完成。
  private func openDocumentPicker(
    in slot: PooledPluginWebView, harness: HTMLFilePoolWindow, frameID: String = ""
  ) async throws -> UIDocumentPickerViewController {
    let presented = expectation(description: "production-pool-document-picker-presented")
    harness.presenter.onPresentationCompleted = { controller in
      XCTAssertTrue(controller is UIDocumentPickerViewController)
      presented.fulfill()
    }
    defer { harness.presenter.onPresentationCompleted = nil }
    _ = try await slot.webView.callAsyncJavaScript(
      """
      const targetDocument = frameID
        ? document.getElementById(frameID)?.contentDocument : document;
      if (!targetDocument) throw new Error('test iframe document missing');
      const old = targetDocument.getElementById('pool-file-input');
      if (old) old.remove();
      const input = targetDocument.createElement('input');
      input.id = 'pool-file-input';
      input.type = 'file';
      input.accept = '.txt';
      targetDocument.body.append(input);
      input.click();
      return null;
      """, arguments: ["frameID": frameID], in: nil, contentWorld: .page)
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

  /// 导航与物理关闭同时开始等待，匹配导航失败立即结束，保留原来的十秒与五秒预算。
  private func waitForNavigationAndClose(
    _ navigation: HTMLFilePoolNavigationObserver, picker: UIDocumentPickerViewController,
    harness: HTMLFilePoolWindow
  ) async throws {
    let close = Task { @MainActor in
      try await self.waitForPhysicalCloseAndSharedRelease(picker, harness: harness)
    }
    defer { close.cancel() }
    try await navigation.waitForFinish()
    try await close.value
  }

  /// didFinish 可能早于 DOM 完成。在原导航预算内等同一个文档就绪，超时也保留实际快照。
  private func assertFreshDocument(
    in slot: PooledPluginWebView, navigation: HTMLFilePoolNavigationObserver,
    marker: String, name: String, file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    let value = try await slot.webView.callAsyncJavaScript(
      """
      const initialState = document.readyState;
      if (initialState !== 'complete' && remainingMS > 0) {
        await new Promise(resolve => {
          const finish = () => {
            clearTimeout(timer);
            document.removeEventListener('readystatechange', check);
            resolve();
          };
          const check = () => { if (document.readyState === 'complete') finish(); };
          const timer = setTimeout(finish, remainingMS);
          document.addEventListener('readystatechange', check);
          check();
        });
      }
      return {
        initialState, readyState: document.readyState,
        markerMissing: typeof window[marker] === 'undefined',
        inputMissing: document.getElementById('pool-file-input') === null
      };
      """, arguments: ["marker": marker, "remainingMS": navigation.remaining * 1000],
      in: nil, contentWorld: .page)
    let document = try XCTUnwrap(value as? [String: Any], file: file, line: line)
    let data = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
    let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    XCTAssertEqual(document["readyState"] as? String, "complete", file: file, line: line)
    XCTAssertEqual(document["markerMissing"] as? Bool, true, file: file, line: line)
    XCTAssertEqual(document["inputMissing"] as? Bool, true, file: file, line: line)
  }

  /// 无论成功或抛错都保留真实 delegate 事件，不能用事后的 URL 快照代替完成回调。
  private func addNavigationDiagnostic(_ navigation: HTMLFilePoolNavigationObserver, name: String) {
    let attachment = XCTAttachment(
      data: navigation.diagnosticData(), uniformTypeIdentifier: "public.json")
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}

/// 只描述运行时接线测试失败，不包含用户文件或认证数据。
private enum HTMLFilePoolFailure: Error {
  case closeTimedOut
  case navigationTimedOut
  case navigationFailed(String)
  case initialLoadStalled(String)
  case shellPreparationFailed(String)
}

/// 被动记录正式 delegate 的导航实例；先记事件再绑定，避免 load 返回前回调丢失。
@MainActor
private final class HTMLFilePoolNavigationObserver {
  /// 保留实际 token 与当时 URL，旧文档的迟到完成不能满足本次等待。
  private struct Event {
    let navigation: WKNavigation?
    let phase: PooledPluginWebView.MainNavigationPhase
    let url: URL?
    let error: Error?
    let elapsed: TimeInterval
  }

  private weak var slot: PooledPluginWebView?
  private let destination: URL
  private let bindsOnCommit: Bool
  private let previous:
    (@MainActor (WKNavigation?, PooledPluginWebView.MainNavigationPhase, URL?, Error?) -> Void)?
  private var startedAt: Date?
  private var navigation: WKNavigation?
  private var provisionalNavigation: WKNavigation?
  private var events: [Event] = []
  private var result: Result<Void, Error>?
  private var continuation: CheckedContinuation<Void, Error>?
  private var timeout: Task<Void, Never>?

  /// 在发起真实 load 或 HTML POST 前安装观察，已有观察者继续接收相同事件。
  init(slot: PooledPluginWebView, destination: URL, bindsOnCommit: Bool = false) {
    self.slot = slot
    self.destination = destination
    self.bindsOnCommit = bindsOnCommit
    previous = slot.onMainNavigationObserved
    slot.onMainNavigationObserved = { [weak self, previous] token, phase, url, error in
      self?.record(token, phase: phase, url: url, error: error)
      previous?(token, phase, url, error)
    }
  }

  /// 仅此起点之后的事件属于候选，POST 的唯一目的地址在真实提交时才能绑定身份。
  func start() { startedAt = Date() }

  /// 普通 load 使用 WebKit 返回的真实 token，并重放返回前可能已到达的事件。
  func bind(_ token: WKNavigation) {
    navigation = token
    for event in events { reconcile(event) }
  }

  /// 导航和 DOM 就绪共享从发起时计算的十秒预算。
  var remaining: TimeInterval { max(0, 10 - Date().timeIntervalSince(startedAt ?? Date())) }

  /// 等待匹配 didFinish 或立即抛出匹配失败；十秒从实际发起时计算。
  func waitForFinish() async throws {
    if let result { return try result.get() }
    let remaining = self.remaining
    try await withCheckedThrowingContinuation { continuation in
      self.continuation = continuation
      timeout = Task { @MainActor [weak self] in
        do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) } catch { return }
        self?.complete(.failure(HTMLFilePoolFailure.navigationTimedOut))
      }
    }
  }

  /// 由测试 defer 恢复原观察者，取消本次超时任务，不触碰生产 delegate。
  func restore() {
    timeout?.cancel()
    slot?.onMainNavigationObserved = previous
  }

  /// 只附本地夹具导航的阶段、身份匹配与错误类型，不读取会话或认证数据。
  func diagnosticData() -> Data {
    let outcome: String
    switch result {
    case .success?: outcome = "success"
    case .failure?: outcome = "failure"
    case nil: outcome = "pending"
    }
    let observation: [String: Any] = [
      "destination": destination.absoluteString,
      "currentURL": slot?.webView.url?.absoluteString ?? "",
      "isLoading": slot?.webView.isLoading ?? false,
      "budget": 10,
      "boundNavigation": navigation != nil,
      "outcome": outcome,
      "events": events.map { event -> [String: Any] in
        let error = event.error as NSError?
        return [
          "phase": event.phase.rawValue, "elapsed": event.elapsed,
          "url": event.url?.absoluteString ?? "",
          "matchesNavigation": navigation != nil && event.navigation === navigation,
          "errorDomain": error?.domain ?? "", "errorCode": error?.code ?? 0,
        ]
      },
    ]
    return (try? JSONSerialization.data(withJSONObject: observation, options: [.sortedKeys]))
      ?? Data()
  }

  /// 先落原始事件，再尝试匹配，不能丢弃绑定 token 前的同步回调。
  private func record(
    _ token: WKNavigation?, phase: PooledPluginWebView.MainNavigationPhase,
    url: URL?, error: Error?
  ) {
    guard let startedAt else { return }
    let event = Event(
      navigation: token, phase: phase, url: url, error: error,
      elapsed: Date().timeIntervalSince(startedAt))
    events.append(event)
    if bindsOnCommit, phase == .started, url == destination {
      provisionalNavigation = token
    }
    if bindsOnCommit, navigation == nil, phase == .committed, url == destination {
      navigation = token
    }
    reconcile(event)
  }

  /// POST 只接受本次唯一目的地址的提交；提交前错误还必须由系统错误 URL 证明归属。
  private func reconcile(_ event: Event) {
    let matchesToken = navigation != nil && event.navigation === navigation
    let matchesProvisional =
      provisionalNavigation != nil && event.navigation === provisionalNavigation
    let error = event.error as NSError?
    let failingURL =
      (error?.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
      ?? (error?.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
    if let error,
      matchesToken || (bindsOnCommit && (matchesProvisional || failingURL == destination))
    {
      complete(.failure(HTMLFilePoolFailure.navigationFailed("\(error.domain):\(error.code)")))
    } else if matchesToken, event.phase == .finished {
      complete(.success(()))
    }
  }

  /// 只结算一次并唤醒当前等待，匹配失败不必耗尽十秒加载预算。
  private func complete(_ value: Result<Void, Error>) {
    guard result == nil else { return }
    result = value
    timeout?.cancel()
    continuation?.resume(with: value)
    continuation = nil
  }
}

/// 仅从真实 WebKit message 读取 frame 身份，不替换生产导航 delegate 或手造 navigation action。
@MainActor
private final class HTMLFilePoolFrameObserver: NSObject, WKScriptMessageHandler {
  var onFrame: ((WKFrameInfo) -> Void)?

  /// 把 WebKit 提供的实际 child frame 交给策略状态机边界测试。
  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    onFrame?(message.frameInfo)
  }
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

  /// 只释放本窗口尚未开始交互的冷启动槽，移出清理列表以免重复归还。
  func discardUnpreparedSlot(_ slot: PooledPluginWebView) throws {
    let index = try XCTUnwrap(ownedSlots.firstIndex { $0 === slot })
    guard slot.webView.window === window, !slot.isShellReady, slot.activePluginID.isEmpty,
      presenter.allPresentationsClosed, presenter.presentedViewController == nil
    else { throw HTMLFilePoolFailure.shellPreparationFailed("原槽不再处于初始加载阶段") }
    PluginWebViewPool.shared.release(slot, forceDispose: true)
    ownedSlots.remove(at: index)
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
