import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import UIKit
@preconcurrency import WebKit

/// 文件缓存跟随真正 WebView 寿命，归还热池或 panel 关闭不删除正在被页面读取的 URL。
@MainActor
final class PluginRuntimeWebView: WKWebView {
  let htmlFileStore = PluginHTMLFileURLStore()
}

/// 单个可热复用的本地联邦运行时 WebView 实例槽。
@MainActor
final class PooledPluginWebView: NSObject {
  /// 槽位物理存活与本次插件绑定分开，空闲复用不能复活已撤销的 HTML 请求。
  enum State: Equatable {
    case cold
    case warming
    case warmIdle
    case active
    case disposed
  }

  let webView: PluginRuntimeWebView
  let schemeHandler: PluginShellSchemeHandler
  let bridge: PluginHostBridgeV2
  var sessionContext: PluginShellSchemeHandler.SessionContext?
  var activePluginID: String = ""
  var activePluginName: String = ""
  var state: State = .cold
  var reuseCount: Int = 0
  var isShellReady: Bool = false
  var onShellReadyCallbacks: [() -> Void] = []
  var onProcessTerminated: (() -> Void)?
  private(set) var htmlFilePanel: PluginHTMLFilePanelCoordinator?
  private(set) weak var htmlFileScene: UIWindowScene?
  private var htmlFileBindingID = UUID()

  /// 延迟策略归原槽位和协调器所有，撤销必须立即结算，不能等 JS 返回才取消导航。
  private struct PendingHTMLFrameNavigation {
    let bindingID: UUID
    let panel: PluginHTMLFilePanelCoordinator
    let decisionHandler: @MainActor (WKNavigationActionPolicy) -> Void
    var task: Task<Void, Never>?
  }
  private var pendingHTMLFrameNavigations: [UUID: PendingHTMLFrameNavigation] = [:]
  #if DEBUG
    /// 正式主文档导航的只读阶段，用于关联同一个 WebKit 导航实例。
    enum MainNavigationPhase: String {
      case started
      case committed
      case finished
      case failed
      case provisionalFailure
    }

    /// 仅转发真实 delegate 事件，默认关闭，不参与导航策略或槽位状态变更。
    var onMainNavigationObserved:
      (@MainActor (WKNavigation?, MainNavigationPhase, URL?, Error?) -> Void)?

    /// 仅被动观察系统真实导航策略元数据；默认关闭，观察者不能替代或决定生产 policy。
    var onHTMLFrameNavigationPolicyObserved: (@MainActor (WKNavigationAction) -> Void)?
  #endif

  /// 槽位只保存当前绑定；旧 driver 由自己的关闭 ACK 链持有到物理结束。
  init(
    webView: PluginRuntimeWebView,
    schemeHandler: PluginShellSchemeHandler,
    bridge: PluginHostBridgeV2
  ) {
    self.webView = webView
    self.schemeHandler = schemeHandler
    self.bridge = bridge
    super.init()
  }

  /// 可见活动宿主首次激活时建立新代次，热复用或最小化恢复均不复活旧 coordinator。
  func ensureHTMLFilePanel() -> PluginHTMLFilePanelCoordinator? {
    guard #available(iOS 18.4, *), state == .active, sessionContext != nil,
      webView.window?.windowScene?.activationState == .foregroundActive
    else { return nil }
    if let htmlFilePanel { return htmlFilePanel }
    htmlFileScene = webView.window?.windowScene
    let driver = PluginHTMLFilePanelDriver(fileStore: webView.htmlFileStore) { [weak webView] in
      var responder: UIResponder? = webView
      while let current = responder {
        if let controller = current as? UIViewController { return controller }
        responder = current.next
      }
      return nil
    }
    let panel = PluginHTMLFilePanelCoordinator(
      webView: webView, environment: driver.environment,
      onBusy: { [weak bridge] in
        bridge?.onToast?(
          PluginToastPayload(level: "warning", message: L10n.text("请先关闭正在使用的相机或文件选择窗口")))
      },
      onFailure: { [weak bridge] error in
        let message =
          (error as? PluginHTMLFileURLStore.Failure)?.errorDescription
          ?? L10n.text("无法打开文件选择器，请重试")
        bridge?.onToast?(PluginToastPayload(level: "error", message: message))
      })
    htmlFilePanel = panel
    htmlFileBindingID = UUID()
    return panel
  }

  /// 同步固定真实 frame 的导航起点；异步复核 nonce 后仍只由原绑定结算待决策略。
  func prepareHTMLFrameNavigation(
    _ frame: WKFrameInfo, to destination: URL, allowsFragmentOnly: Bool,
    decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
  ) {
    guard state == .active, sessionContext != nil, let panel = htmlFilePanel else {
      decisionHandler(.cancel)
      return
    }
    let sourceURL = frame.request.url
    let identifier = UUID()
    pendingHTMLFrameNavigations[identifier] = PendingHTMLFrameNavigation(
      bindingID: htmlFileBindingID, panel: panel, decisionHandler: decisionHandler)
    let task = Task { @MainActor [weak self] in
      await panel.prepareForFrameNavigation(
        frame, from: sourceURL, to: destination, allowsFragmentOnly: allowsFragmentOnly)
      self?.finishHTMLFrameNavigation(identifier)
    }
    pendingHTMLFrameNavigations[identifier]?.task = task
  }

  /// 先移除条目才回调，旧任务、重复 revoke 或重入导航均不能二次 allow/cancel。
  private func finishHTMLFrameNavigation(_ identifier: UUID) {
    guard let pending = pendingHTMLFrameNavigations.removeValue(forKey: identifier) else { return }
    let current =
      pending.bindingID == htmlFileBindingID && htmlFilePanel === pending.panel
      && state == .active && sessionContext != nil && pending.task?.isCancelled == false
    pending.decisionHandler(current ? .allow : .cancel)
  }

  /// 槽位失效同步取消每个待决策略；JS 即使仍未返回也不能阻止 WebKit 收到取消决定。
  private func cancelHTMLFrameNavigations() {
    let pending = Array(pendingHTMLFrameNavigations.values)
    pendingHTMLFrameNavigations.removeAll()
    for navigation in pending {
      navigation.task?.cancel()
      navigation.decisionHandler(.cancel)
    }
  }

  /// 立即撤销旧回包，实际权限/窗口关闭后才释放旧租约，文件缓存继续跟随 WebView。
  func revokeHTMLFilePanel() {
    let prior = htmlFilePanel
    htmlFilePanel = nil
    htmlFileScene = nil
    htmlFileBindingID = UUID()
    cancelHTMLFrameNavigations()
    prior?.cleanup()
  }

  /// 绑定当前槽位对应的联邦插件标识与显示名称，并经壳桥接同步至底层原生能力实例。
  func bindActivePlugin(id: String, name: String) {
    activePluginID = id
    activePluginName = name
    bridge.bindActivePlugin(id: id, name: name)
    whenShellReady { [weak self] in
      guard let self else { return }
      let envelope: [String: Any] = [
        "protocol": PluginHostBridgeV2.protocolName,
        "major": PluginHostBridgeV2.protocolMajor,
        "type": "plugin.context.sync",
        "payload": [
          "pluginId": id,
          "pluginName": name,
        ],
      ]
      guard let data = try? JSONSerialization.data(withJSONObject: envelope),
        let json = String(data: data, encoding: .utf8)
      else { return }
      let script =
        "window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(PluginHostBridgeV2.handlerName) && window.webkit.messageHandlers.\(PluginHostBridgeV2.handlerName).postMessage(\(json));"
      self.webView.evaluateJavaScript(script, completionHandler: nil)
    }
  }

  /// 壳完成后唤醒排队挂载，重复 ready 不消费后续绑定的回调。
  func markShellReady() {
    guard !isShellReady else { return }
    isShellReady = true
    if state == .warming {
      state = .warmIdle
    }
    let pending = onShellReadyCallbacks
    onShellReadyCallbacks.removeAll()
    for cb in pending {
      cb()
    }
  }

  /// 已就绪即执行，否则保留当前挂载的启动回调。
  func whenShellReady(_ callback: @escaping () -> Void) {
    if isShellReady {
      callback()
    } else {
      onShellReadyCallbacks.append(callback)
    }
  }
}

/// Vue 联邦插件本地预热运行时 `WKWebView` 池（Route A）：
/// - 状态机：`COLD -> WARMING -> WARM_IDLE -> ACTIVE -> DISPOSED`；
/// - 登录后空闲 1.5s 自动后台预热 1 个透明壳实例（`mp-plugin://shell/shell/plugin-shell.html`）；
/// - 每次打开不同 Vue 插件热复用已有壳实例，单实例复用上限 15 次；
/// - 响应内存告警、WebContent 进程崩溃、退出登录/切换实例自动销毁并清理态。
@MainActor
final class PluginWebViewPool: NSObject, WKNavigationDelegate, WKUIDelegate {
  static let shared = PluginWebViewPool()

  private let maxReusesPerSlot = 15
  private var idleSlot: PooledPluginWebView?
  private weak var activeSlot: PooledPluginWebView?
  private var prewarmTask: Task<Void, Never>?
  private var memoryWarningObserver: NSObjectProtocol?
  private var sceneBackgroundObserver: NSObjectProtocol?

  /// 监听原宿主场景与内存事件，后台化不允许遗留 HTML 系统交互。
  private override init() {
    super.init()
    memoryWarningObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.handleMemoryWarning()
      }
    }
    sceneBackgroundObserver = NotificationCenter.default.addObserver(
      forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] notification in
      let scene = notification.object as? UIScene
      MainActor.assumeIsolated {
        guard let self, let active = self.activeSlot,
          active.htmlFileScene === scene
        else { return }
        active.revokeHTMLFilePanel()
      }
    }
  }

  /// 登录后空闲 1.5 秒预热 1 个 `WKWebView` 壳，做到点开插件零冷启动延迟。
  func scheduleIdlePrewarm(delaySeconds: Double = 1.5) {
    guard idleSlot == nil else { return }
    prewarmTask?.cancel()
    prewarmTask = Task { [weak self] in
      if delaySeconds > 0 {
        try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
      }
      guard !Task.isCancelled, let self else { return }
      if self.idleSlot == nil {
        let slot = self.createWarmingSlot()
        self.idleSlot = slot
      }
    }
  }

  /// 借出 1 个本地运行时 `WKWebView` 槽，优先复用已预热的空闲槽。
  func acquire(context: PluginShellSchemeHandler.SessionContext) -> PooledPluginWebView {
    let slot: PooledPluginWebView
    if let warm = idleSlot, warm.state == .warmIdle || warm.state == .warming {
      idleSlot = nil
      slot = warm
    } else {
      slot = createWarmingSlot()
    }
    slot.state = .active
    slot.reuseCount += 1
    slot.sessionContext = context
    slot.schemeHandler.updateSessionContext(context)
    slot.bridge.updateSessionContext(context)
    activeSlot = slot
    return slot
  }

  /// 返回当前前台活跃的 `PooledPluginWebView` 槽（供原生能力读取插件标识兜底）。
  var currentActiveSlot: PooledPluginWebView? {
    activeSlot
  }

  /// 胶囊恢复不经过 acquire，需重新登记前台身份，不能沿用另一个插件的槽位。
  func activateRestoredSlot(_ slot: PooledPluginWebView) {
    guard slot.state != .disposed else { return }
    slot.state = .active
    activeSlot = slot
  }

  /// 归还 `WKWebView` 槽：先发送 `plugin.unmount` 并中断所有在途请求与会话上下文，符合配额则回池复用。
  func release(_ slot: PooledPluginWebView, forceDispose: Bool = false) {
    slot.revokeHTMLFilePanel()
    slot.bridge.sendUnmount()
    slot.bridge.abortAllInFlightRequests()
    slot.bridge.cleanupNativeCapabilities()
    slot.bridge.clearCallbacks()
    slot.bridge.updateSessionContext(nil)
    slot.schemeHandler.cancelAllRequests()
    slot.schemeHandler.updateSessionContext(nil)
    slot.sessionContext = nil
    slot.activePluginID = ""
    slot.activePluginName = ""
    slot.onProcessTerminated = nil
    slot.onShellReadyCallbacks.removeAll()
    if activeSlot === slot {
      activeSlot = nil
    }

    let canRecycle =
      !forceDispose
      && slot.state != .disposed
      && slot.isShellReady
      && slot.reuseCount < maxReusesPerSlot
      && idleSlot == nil

    if canRecycle {
      slot.state = .warmIdle
      slot.webView.removeFromSuperview()
      slot.bridge.onShellReady = { [weak slot] in
        slot?.markShellReady()
      }
      idleSlot = slot
    } else {
      disposeSlot(slot)
      scheduleIdlePrewarm(delaySeconds: 1.5)
    }
  }

  /// 退出登录、令牌失效或切换服务实例时彻底销毁池中槽并清空当前上下文。
  func resetForSessionChange() {
    PluginCapsuleManager.shared.closeAndRelease()
    prewarmTask?.cancel()
    prewarmTask = nil
    if let idle = idleSlot {
      idleSlot = nil
      disposeSlot(idle)
    }
    if let active = activeSlot {
      active.revokeHTMLFilePanel()
      active.bridge.abortAllInFlightRequests()
      active.bridge.cleanupNativeCapabilities()
      active.bridge.updateSessionContext(nil)
      active.schemeHandler.cancelAllRequests()
      active.schemeHandler.updateSessionContext(nil)
      active.sessionContext = nil
      active.activePluginID = ""
      active.activePluginName = ""
      active.state = .disposed
    }
  }

  /// 内存告警只销毁空闲槽，活跃槽由页面自身生命周期收口。
  private func handleMemoryWarning() {
    if let idle = idleSlot {
      idleSlot = nil
      disposeSlot(idle)
    }
  }

  /// 首次导航前安装 all-frame tracker，低系统版本继续 WebKit 原有选择流程。
  private func createWarmingSlot() -> PooledPluginWebView {
    let schemeHandler = PluginShellSchemeHandler()
    let bridge = PluginHostBridgeV2()

    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.allowsInlineMediaPlayback = true
    config.mediaTypesRequiringUserActionForPlayback = []
    if UIDevice.current.userInterfaceIdiom == .phone {
      config.defaultWebpagePreferences.preferredContentMode = .mobile
    }
    config.setURLSchemeHandler(schemeHandler, forURLScheme: PluginShellSchemeHandler.scheme)
    config.userContentController.add(
      WeakPluginHostBridgeV2Handler(bridge),
      name: PluginHostBridgeV2.handlerName
    )
    if #available(iOS 18.4, *) {
      config.userContentController.addUserScript(
        WKUserScript(
          source: PluginHTMLFileInputTracker.source, injectionTime: .atDocumentStart,
          forMainFrameOnly: false, in: .page))
    }

    let initialBounds = UIScreen.main.bounds
    let initialFrame =
      initialBounds.width > 0 && initialBounds.height > 0
      ? initialBounds
      : CGRect(x: 0, y: 0, width: 390, height: 844)
    let webView = PluginRuntimeWebView(frame: initialFrame, configuration: config)
    webView.navigationDelegate = self
    webView.uiDelegate = self
    // Layer 1：彻底透明背景，包括回弹露底（underPageBackgroundColor）与滚动容器，透出底层原生流光背景。
    webView.isOpaque = false
    webView.backgroundColor = .clear
    webView.scrollView.backgroundColor = .clear
    webView.underPageBackgroundColor = .clear
    webView.scrollView.contentInsetAdjustmentBehavior = .never
    webView.scrollView.keyboardDismissMode = .interactive

    bridge.webView = webView
    let slot = PooledPluginWebView(webView: webView, schemeHandler: schemeHandler, bridge: bridge)
    slot.state = .warming
    bridge.onShellReady = { [weak slot] in
      slot?.markShellReady()
    }

    webView.load(URLRequest(url: PluginShellSchemeHandler.entryURL))
    return slot
  }

  /// 销毁先撤销原生交互，再取消网络和停止页面，迟到 ACK 不接管后续槽。
  private func disposeSlot(_ slot: PooledPluginWebView) {
    slot.revokeHTMLFilePanel()
    slot.state = .disposed
    slot.bridge.abortAllInFlightRequests()
    slot.bridge.cleanupNativeCapabilities()
    slot.bridge.clearCallbacks()
    slot.bridge.updateSessionContext(nil)
    slot.schemeHandler.cancelAllRequests()
    slot.schemeHandler.updateSessionContext(nil)
    slot.sessionContext = nil
    slot.activePluginID = ""
    slot.activePluginName = ""
    slot.webView.stopLoading()
    slot.webView.configuration.userContentController.removeScriptMessageHandler(
      forName: PluginHostBridgeV2.handlerName)
    slot.webView.navigationDelegate = nil
    slot.webView.uiDelegate = nil
    slot.webView.removeFromSuperview()
  }

  // MARK: - WKUIDelegate（仅对可信虚拟源 mp-plugin:// 放行网页标准麦克风/相机捕获权限）

  /// 按实际 WebView 身份路由，保活但不可见的旧页面不能借用当前前台宿主。
  private func slot(for webView: WKWebView) -> PooledPluginWebView? {
    if let active = activeSlot, active.webView === webView { return active }
    if let parked = PluginCapsuleManager.shared.currentSession?.slot,
      parked.webView === webView
    {
      return parked
    }
    return nil
  }

  /// 只接收 tracker 的保留 prompt，普通网页 prompt 保持原来未提供对话框的取消行为。
  func webView(
    _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
    defaultText: String?, initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping @MainActor @Sendable (String?) -> Void
  ) {
    guard
      let action = PluginHTMLFilePanelCoordinator.promptAction(prompt, defaultText: defaultText),
      let slot = slot(for: webView)
    else {
      completionHandler(nil)
      return
    }
    let panel = slot.htmlFilePanel ?? (action == "acquire" ? slot.ensureHTMLFilePanel() : nil)
    completionHandler(panel?.handlePrompt(prompt, defaultText: defaultText, frame: frame))
  }

  /// WebKit 提供权威 frame 与系统参数，只有同一绑定的预留能启动真实系统选择器。
  @available(iOS 18.4, *)
  func webView(
    _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
    initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
  ) {
    guard let slot = slot(for: webView), slot.state == .active,
      slot.webView.window?.windowScene?.activationState == .foregroundActive,
      let panel = slot.htmlFilePanel
    else {
      completionHandler(nil)
      return
    }
    panel.openPanel(parameters: parameters, frame: frame, completion: completionHandler)
  }

  /// 标准媒体权限仍限定可信虚拟源，HTML chooser 使用独立的系统交互协调器。
  func webView(
    _ webView: WKWebView,
    requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType,
    decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
  ) {
    if origin.protocol.lowercased() == PluginShellSchemeHandler.scheme {
      decisionHandler(.grant)
    } else {
      decisionHandler(.deny)
    }
  }

  // MARK: - WKNavigationDelegate

  #if DEBUG
    /// 只读记录提交前的真实导航身份，便于把 POST 的早期失败归到本次请求。
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
      slot(for: webView)?.onMainNavigationObserved?(navigation, .started, webView.url, nil)
    }

    /// 提交回调只供测试绑定真实 POST 的导航身份，不改变正式页面生命周期。
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
      slot(for: webView)?.onMainNavigationObserved?(navigation, .committed, webView.url, nil)
    }

    /// 完成回调保留 WebKit 的原始导航身份，避免用 URL 与 isLoading 推断文档已经完成。
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      slot(for: webView)?.onMainNavigationObserved?(navigation, .finished, webView.url, nil)
    }

    /// 已提交导航失败同样只读转发，观察者不能改变生产恢复与 chooser 行为。
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
      slot(for: webView)?.onMainNavigationObserved?(navigation, .failed, webView.url, error)
    }

    /// 提交前失败保留错误的原始身份，测试可立即结束本次导航而不是等待加载超时。
    func webView(
      _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
      withError error: Error
    ) {
      slot(for: webView)?.onMainNavigationObserved?(
        navigation, .provisionalFailure, webView.url, error)
    }
  #endif

  /// 只有普通 GET 导航可按 URL 判断 hash 保留，reload、表单及带 body 的请求都可能换文档。
  private func allowsHTMLFragmentNavigation(_ action: WKNavigationAction) -> Bool {
    guard action.navigationType == .linkActivated || action.navigationType == .other else {
      return false
    }
    let request = action.request
    return (request.httpMethod ?? "GET").uppercased() == "GET"
      && request.httpBody == nil && request.httpBodyStream == nil
  }

  /// 主文档换页撤销绑定，子 frame 仅在原 nonce 证明归属后撤销；跨源外链仍交系统浏览器。
  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.cancel)
      return
    }
    // 主框架仅允许加载本机虚拟源壳页，任何外链或跨源导航全部交由系统浏览器打开。
    if url.scheme?.lowercased() == PluginShellSchemeHandler.scheme {
      let allowsFragmentOnly = allowsHTMLFragmentNavigation(navigationAction)
      if navigationAction.targetFrame?.isMainFrame == true {
        var candidate = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var previous = webView.url.flatMap {
          URLComponents(url: $0, resolvingAgainstBaseURL: false)
        }
        let fragmentChanged = candidate?.fragment != previous?.fragment
        candidate?.fragment = nil
        previous?.fragment = nil
        if !(allowsFragmentOnly && fragmentChanged && candidate?.url == previous?.url) {
          slot(for: webView)?.revokeHTMLFilePanel()
        }
      } else if let target = navigationAction.targetFrame,
        let slot = slot(for: webView), slot.htmlFilePanel != nil
      {
        #if DEBUG
          slot.onHTMLFrameNavigationPolicyObserved?(navigationAction)
        #endif
        slot.prepareHTMLFrameNavigation(
          target, to: url, allowsFragmentOnly: allowsFragmentOnly,
          decisionHandler: decisionHandler)
        return
      }
      decisionHandler(.allow)
      return
    }
    if navigationAction.navigationType == .linkActivated,
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    {
      UIApplication.shared.open(url)
    }
    decisionHandler(.cancel)
  }

  /// WebContent 已终止就立即撤销原生交互，不等待用户重新加载页面。
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    if let idle = idleSlot, idle.webView === webView {
      idleSlot = nil
      disposeSlot(idle)
      return
    }
    if let terminated = slot(for: webView) {
      let callback = terminated.onProcessTerminated
      terminated.state = .disposed
      terminated.revokeHTMLFilePanel()
      terminated.bridge.cleanupNativeCapabilities()
      if PluginCapsuleManager.shared.isSlotParked(terminated) {
        PluginCapsuleManager.shared.closeAndRelease()
      }
      callback?()
    }
  }
}

/// 胶囊内联快捷动作语义分类。
enum PluginCapsuleInlineActionKind: Equatable {
  case previous
  case playPause
  case next
  case heart
  case repeatOne
  case repeatAll
  case shuffle
  case lyrics
  case generic
}

/// 最小化悬浮胶囊上的单个插件快捷按钮定义。
struct PluginCapsuleActionItem: Identifiable, Equatable {
  let id: String
  let label: String
  let icon: String?
  let active: Bool
  let destructive: Bool

  /// 根据 `id` 与 `icon` 识别内联播控按钮类型。
  var inlineKind: PluginCapsuleInlineActionKind {
    let combined = "\(id) \(icon ?? "")".lowercased()
    if combined.contains("prev") || combined.contains("skip-previous")
      || combined.contains("step-backward")
    {
      return .previous
    }
    if combined.contains("play") || combined.contains("pause") || combined.contains("toggle") {
      return .playPause
    }
    if combined.contains("next") || combined.contains("skip-next")
      || combined.contains("step-forward")
    {
      return .next
    }
    if combined.contains("heart") || combined.contains("like") || combined.contains("fav") {
      return .heart
    }
    if combined.contains("repeat-one") || combined.contains("repeat_one")
      || combined.contains("repeat-once") || combined.contains("repeat_once")
      || combined.contains("loop-one") || combined.contains("loop_one")
    {
      return .repeatOne
    }
    if combined.contains("repeat") || combined.contains("loop") {
      return .repeatAll
    }
    if combined.contains("shuffle") || combined.contains("random") {
      return .shuffle
    }
    if combined.contains("lyric") || combined.contains("lrc") {
      return .lyrics
    }
    return .generic
  }

  /// 返回同步更新 `active` 标记后的副本。
  func withActive(_ nextActive: Bool) -> PluginCapsuleActionItem {
    PluginCapsuleActionItem(
      id: id,
      label: label,
      icon: icon,
      active: nextActive,
      destructive: destructive
    )
  }
}

/// 联邦插件最小化胶囊实时展示模型。
struct PluginCapsuleSnapshot: Equatable {
  var pluginID: String
  var pluginName: String
  var title: String
  var subtitle: String
  var capsuleTitle: String?
  var capsuleArtist: String?
  var statusText: String
  var iconURL: String?
  var mode: String  // "jump" | "mini"
  var isPlaying: Bool
  var edgeSnapThresholdDp: Int
  var actions: [PluginCapsuleActionItem]

  var isMiniWindowMode: Bool {
    mode.lowercased() == "mini" || !actions.isEmpty
  }

  /// 胶囊主标题：优先展示插件显式提供的短标题 `capsuleTitle`，否则回退完整 `title`。
  var displayTitle: String {
    capsuleTitle?.nonEmptyOrNil ?? title
  }

  /// 胶囊副标题：优先展示插件显式提供的短副标题 `capsuleArtist`，否则回退 `subtitle` 或 `statusText`。
  var displaySubtitle: String {
    capsuleArtist?.nonEmptyOrNil ?? (subtitle.isEmpty ? statusText : subtitle)
  }

  private static func normalizeSnapThreshold(_ raw: Any?) -> Int? {
    guard let num = (raw as? NSNumber)?.intValue else { return nil }
    return min(max(num, 0), 72)
  }

  /// 同步更新动作数组中播放控制项的 `active` 状态。
  static func syncPlayActions(
    _ items: [PluginCapsuleActionItem],
    isPlaying: Bool
  ) -> [PluginCapsuleActionItem] {
    items.map { item in
      item.inlineKind == .playPause ? item.withActive(isPlaying) : item
    }
  }

  static func from(
    pluginID: String,
    fallbackName: String,
    payload: [String: Any]
  ) -> PluginCapsuleSnapshot {
    let resolvedName =
      (payload["pluginName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      .nonEmptyOrNil ?? (fallbackName.isEmpty ? pluginID : fallbackName)
    let resolvedTitle =
      (payload["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      .nonEmptyOrNil ?? resolvedName
    let actions = parseActions(payload["actions"])
    let rawMode = (payload["mode"] as? String)?.lowercased()
    let mode: String
    if rawMode == "mini" || rawMode == "jump", let rawMode {
      mode = rawMode
    } else {
      mode = actions.isEmpty ? "jump" : "mini"
    }
    let resolvedPlaying =
      (payload["isPlaying"] as? Bool)
      ?? actions.first(where: { $0.inlineKind == .playPause })?.active
      ?? false
    let snapThreshold =
      normalizeSnapThreshold(payload["edgeSnapThresholdDp"] ?? payload["snapThresholdDp"]) ?? 24
    return PluginCapsuleSnapshot(
      pluginID: pluginID,
      pluginName: resolvedName,
      title: resolvedTitle,
      subtitle: (payload["subtitle"] as? String) ?? "",
      capsuleTitle: (payload["capsuleTitle"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines
      ).nonEmptyOrNil,
      capsuleArtist: (payload["capsuleArtist"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines
      ).nonEmptyOrNil,
      statusText: (payload["statusText"] as? String) ?? "",
      iconURL: (payload["iconUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        .nonEmptyOrNil,
      mode: mode,
      isPlaying: resolvedPlaying,
      edgeSnapThresholdDp: snapThreshold,
      actions: syncPlayActions(actions, isPlaying: resolvedPlaying)
    )
  }

  mutating func mergePatch(_ payload: [String: Any]) {
    if let nextTitle = (payload["title"] as? String)?.trimmingCharacters(
      in: .whitespacesAndNewlines
    ).nonEmptyOrNil {
      title = nextTitle
    }
    if let nextSub = payload["subtitle"] as? String {
      subtitle = nextSub
    }
    if payload.index(forKey: "capsuleTitle") != nil {
      capsuleTitle =
        (payload["capsuleTitle"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines
        ).nonEmptyOrNil
    }
    if payload.index(forKey: "capsuleArtist") != nil {
      capsuleArtist =
        (payload["capsuleArtist"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines
        ).nonEmptyOrNil
    }
    if let nextStatus = payload["statusText"] as? String {
      statusText = nextStatus
    }
    if let nextIcon = (payload["iconUrl"] as? String)?.trimmingCharacters(
      in: .whitespacesAndNewlines
    ).nonEmptyOrNil {
      iconURL = nextIcon
    }
    if let nextMode = (payload["mode"] as? String)?.lowercased(),
      nextMode == "jump" || nextMode == "mini"
    {
      mode = nextMode
    }
    if let nextSnap = Self.normalizeSnapThreshold(
      payload["edgeSnapThresholdDp"] ?? payload["snapThresholdDp"]
    ) {
      edgeSnapThresholdDp = nextSnap
    }
    var nextActions = actions
    if payload["actions"] != nil {
      nextActions = Self.parseActions(payload["actions"])
    }
    if let explicitPlaying = payload["isPlaying"] as? Bool {
      isPlaying = explicitPlaying
    } else if payload["actions"] != nil,
      let inferred = nextActions.first(where: { $0.inlineKind == .playPause })?.active
    {
      isPlaying = inferred
    }
    actions = Self.syncPlayActions(nextActions, isPlaying: isPlaying)
  }

  private static func parseActions(_ raw: Any?) -> [PluginCapsuleActionItem] {
    guard let list = raw as? [[String: Any]] else { return [] }
    return list.compactMap { item in
      guard
        let id = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
          .nonEmptyOrNil
      else { return nil }
      let label =
        (item["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        ?? (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        ?? id
      let icon = (item["icon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        .nonEmptyOrNil
      let active = (item["active"] as? Bool) ?? false
      let destructive = (item["destructive"] as? Bool) ?? false
      return PluginCapsuleActionItem(
        id: id, label: label, icon: icon, active: active, destructive: destructive)
    }
  }
}

extension String {
  fileprivate var nonEmptyOrNil: String? {
    isEmpty ? nil : self
  }
}

/// 保活中的最小化联邦插件会话（持有未卸载的实时 `PooledPluginWebView`）。
@MainActor
final class MinimizedPluginSession: Identifiable {
  let id: String
  let pluginID: String
  let pluginName: String
  let surface: NativeVuePluginWebContainer.Surface
  let pluginHasPage: Bool
  let serverURL: URL
  let slot: PooledPluginWebView
  var snapshot: PluginCapsuleSnapshot

  init(
    pluginID: String,
    pluginName: String,
    surface: NativeVuePluginWebContainer.Surface,
    pluginHasPage: Bool,
    serverURL: URL,
    slot: PooledPluginWebView,
    snapshot: PluginCapsuleSnapshot
  ) {
    self.id = "\(pluginID):\(UUID().uuidString)"
    self.pluginID = pluginID
    self.pluginName = pluginName
    self.surface = surface
    self.pluginHasPage = pluginHasPage
    self.serverURL = serverURL
    self.slot = slot
    self.snapshot = snapshot
  }
}

/// iOS 联邦插件最小化紧凑单行胶囊保活管理器：
/// 最小化时不销毁 `WKWebView` 与 Vue 实例，支持同源鉴权封面拉取及原生音频播放态实时联动。
@MainActor
final class PluginCapsuleManager: ObservableObject {
  static let shared = PluginCapsuleManager()

  @Published private(set) var currentSession: MinimizedPluginSession?
  @Published var isMiniCardExpanded: Bool = false
  @Published var restoreRequestNonce: Int = 0
  @Published private(set) var iconCacheRevision: Int = 0

  private var iconCache: [String: UIImage] = [:]
  private var inflightIconKeys: Set<String> = []
  private let iconURLSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 15
    config.httpCookieAcceptPolicy = .never
    config.httpShouldSetCookies = false
    return URLSession(configuration: config)
  }()

  private init() {}

  func isSlotParked(_ slot: PooledPluginWebView) -> Bool {
    currentSession?.slot === slot
  }

  /// 生成实例隔离的胶囊封面内存缓存键。
  private func makeIconCacheKey(serverURL: URL, rawIconURL: String?) -> String? {
    guard let trimmed = rawIconURL?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else { return nil }
    return "\(serverURL.absoluteString)|\(trimmed)"
  }

  /// 读取当前保活会话已缓存的圆形封面图。
  func cachedIcon(for session: MinimizedPluginSession) -> UIImage? {
    guard
      let key = makeIconCacheKey(serverURL: session.serverURL, rawIconURL: session.snapshot.iconURL)
    else { return nil }
    return iconCache[key]
  }

  /// 异步加载胶囊封面图：对 `/...` 相对受保护路径或同源地址自动附加会话凭据请求。
  func ensureIconLoaded(for session: MinimizedPluginSession) {
    guard let raw = session.snapshot.iconURL?.trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.isEmpty,
      let key = makeIconCacheKey(serverURL: session.serverURL, rawIconURL: raw)
    else { return }
    if iconCache[key] != nil || inflightIconKeys.contains(key) {
      return
    }

    let resolvedURL: URL?
    let attachAuth: Bool
    let ctx = session.slot.sessionContext
    if raw.hasPrefix("/") {
      var base = session.serverURL.absoluteString
      while base.hasSuffix("/") { base.removeLast() }
      resolvedURL = URL(string: base + raw)
      attachAuth = true
    } else if let parsed = URL(string: raw),
      let scheme = parsed.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    {
      resolvedURL = parsed
      if let ctx {
        attachAuth = ctx.address.contains(parsed)
      } else {
        attachAuth = parsed.host?.lowercased() == session.serverURL.host?.lowercased()
      }
    } else {
      resolvedURL = nil
      attachAuth = false
    }

    guard let targetURL = resolvedURL else { return }
    inflightIconKeys.insert(key)

    var request = URLRequest(url: targetURL)
    if attachAuth {
      if let ctx {
        request.setValue("Bearer \(ctx.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(ctx.locale, forHTTPHeaderField: "X-MoviePilot-Locale")
        if let cookie = ctx.resourceCookie {
          request.setValue("\(cookie.name)=\(cookie.value)", forHTTPHeaderField: "Cookie")
        }
        CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: ctx.address)
      } else if let auth = try? session.slot.bridge.nativeSession?.playbackAuthorization() {
        request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
        CloudflareAccessCredentialRegistry.shared.applyHeaders(to: &request, for: auth.address)
      }
    }

    let urlSession = iconURLSession
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.inflightIconKeys.remove(key) }
      guard let (data, resp) = try? await urlSession.data(for: request),
        let http = resp as? HTTPURLResponse,
        (200..<300).contains(http.statusCode),
        let image = UIImage(data: data)
      else { return }
      if self.iconCache.count >= 24, let firstKey = self.iconCache.keys.first {
        self.iconCache.removeValue(forKey: firstKey)
      }
      self.iconCache[key] = image
      self.iconCacheRevision += 1
    }
  }

  /// 最小化保留页面、文件缓存与音频，只撤销不可见宿主的相机、扫码和选择器。
  func parkSession(_ session: MinimizedPluginSession) {
    if let existing = currentSession, existing.slot !== session.slot {
      PluginWebViewPool.shared.release(existing.slot)
    }
    session.slot.revokeHTMLFilePanel()
    session.slot.bridge.revokeTransientNativeInteractions()
    session.slot.webView.removeFromSuperview()
    session.slot.activePluginID = session.pluginID
    session.slot.activePluginName = session.pluginName
    currentSession = session
    isMiniCardExpanded = false
    ensureIconLoaded(for: session)

    session.slot.bridge.onCapsuleUpdate = { [weak self, weak session] patch in
      guard let self, let session, self.currentSession === session else { return }
      session.snapshot.mergePatch(patch)
      self.ensureIconLoaded(for: session)
      self.objectWillChange.send()
    }
    session.slot.bridge.onPluginRestore = { [weak self, weak session] reqId in
      guard let self, let session, self.currentSession === session else { return }
      session.slot.bridge.sendSimpleResponse(requestId: reqId, data: ["restored": true])
      self.requestRestore()
    }
    session.slot.bridge.onPluginClose = { [weak self, weak session] in
      guard let self, let session, self.currentSession === session else { return }
      self.closeAndRelease()
    }
  }

  func updateActiveSnapshot(_ patch: [String: Any]) {
    guard let currentSession else { return }
    currentSession.snapshot.mergePatch(patch)
    ensureIconLoaded(for: currentSession)
    objectWillChange.send()
  }

  /// 当原生音频播放状态变化或调用 `setNowPlaying` 时，实时联动活跃胶囊的播放状态与曲目封面，并保留专用短标题。
  func syncAudioPlaybackState(
    pluginID: String,
    isPlaying: Bool,
    title: String? = nil,
    subtitle: String? = nil,
    capsuleTitle: String? = nil,
    capsuleArtist: String? = nil,
    iconURL: String? = nil
  ) {
    guard let currentSession else { return }
    if !pluginID.isEmpty,
      currentSession.pluginID.caseInsensitiveCompare(pluginID) != .orderedSame
    {
      return
    }
    var next = currentSession.snapshot
    let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
    let cleanSub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
    let cleanCapTitle = capsuleTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
    let cleanCapArtist = capsuleArtist?.trimmingCharacters(in: .whitespacesAndNewlines)
      .nonEmptyOrNil
    let trackChanged = cleanTitle != nil && cleanTitle != next.title
    if let cleanTitle {
      next.title = cleanTitle
    }
    if let cleanSub {
      next.subtitle = cleanSub
    }
    if let cleanCapTitle {
      next.capsuleTitle = cleanCapTitle
    } else if trackChanged {
      next.capsuleTitle = nil
    }
    if let cleanCapArtist {
      next.capsuleArtist = cleanCapArtist
    } else if trackChanged {
      next.capsuleArtist = nil
    }
    if let iconURL = iconURL?.trimmingCharacters(in: .whitespacesAndNewlines), !iconURL.isEmpty {
      next.iconURL = iconURL
    }
    next.isPlaying = isPlaying
    next.actions = PluginCapsuleSnapshot.syncPlayActions(next.actions, isPlaying: isPlaying)
    if next != currentSession.snapshot {
      currentSession.snapshot = next
      ensureIconLoaded(for: currentSession)
      objectWillChange.send()
    }
  }

  /// 只恢复同插件同实例且进程仍存活的页面，已失效胶囊必须走全新挂载。
  func consumeMatchingSession(pluginID: String, serverURL: URL) -> MinimizedPluginSession? {
    guard let cur = currentSession,
      cur.pluginID.caseInsensitiveCompare(pluginID) == .orderedSame,
      cur.serverURL.absoluteString == serverURL.absoluteString
    else { return nil }
    guard cur.slot.state != .disposed else {
      closeAndRelease()
      return nil
    }
    currentSession = nil
    isMiniCardExpanded = false
    return cur
  }

  func dispatchAction(_ actionID: String) {
    currentSession?.slot.bridge.sendCapsuleAction(id: actionID)
  }

  func requestRestore() {
    guard currentSession != nil else { return }
    isMiniCardExpanded = false
    restoreRequestNonce += 1
  }

  func closeAndRelease() {
    guard let cur = currentSession else { return }
    currentSession = nil
    isMiniCardExpanded = false
    PluginWebViewPool.shared.release(cur.slot)
  }
}
