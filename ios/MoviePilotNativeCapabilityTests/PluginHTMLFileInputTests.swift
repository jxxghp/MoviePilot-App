import MoviePilotCore
import UIKit
@preconcurrency import WebKit
import XCTest

@testable import MoviePilot

/// 真实 WebKit 发起原 input panel；仅替换系统选择 UI，验证文件关联与租约。
@MainActor
final class PluginHTMLFileInputTests: XCTestCase {
  /// 直接、label、程序与动态节点都必须经过 WebKit 回调，而非直接调用原生 delegate。
  func testActualInputActivationAndOriginalFileList() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let file = try harness.file("原始文件 😀.txt", bytes: Data("保留真实文件内容".utf8))
    harness.selectedURLs = [file]
    let activations = [
      "document.getElementById('file').click()",
      "document.getElementById('label').click()",
      "document.getElementById('file').showPicker()",
      "const x = document.createElement('input'); x.type = 'file'; x.id = 'dynamic'; document.body.append(x); x.click()",
      "const host = document.createElement('div'); document.body.append(host); const root = host.attachShadow({mode:'open'}); const x = document.createElement('input'); x.type = 'file'; x.id = 'shadow'; root.append(x); window.actualShadowInput = x; x.click()",
      "const host = document.createElement('div'); document.body.append(host); const root = host.attachShadow({mode:'closed'}); const x = document.createElement('input'); x.type = 'file'; x.id = 'closed'; root.append(x); window.actualShadowInput = x; x.click()",
    ]
    for (index, activation) in activations.enumerated() {
      try await harness.resetEvents()
      let expected =
        index < 3
        ? "window.originalInput"
        : index == 3 ? "document.getElementById('dynamic')" : "window.actualShadowInput"
      let result = try await harness.activate(activation, expectedInput: expected)
      XCTAssertEqual(result["name"] as? String, file.lastPathComponent, "activation \(index)")
      XCTAssertEqual(result["text"] as? String, "保留真实文件内容", "activation \(index)")
      XCTAssertEqual(result["isFile"] as? Bool, true)
      XCTAssertEqual(result["isFileList"] as? Bool, true)
      XCTAssertEqual(result["trusted"] as? Bool, true)
      XCTAssertEqual(result["sameInput"] as? Bool, true)
      XCTAssertEqual(result["connected"] as? Bool, true)
      XCTAssertEqual(result["originalPreserved"] as? Bool, true)
      XCTAssertEqual(harness.panelCount, index + 1)
      XCTAssertEqual(harness.contexts.count, index + 1)
    }
  }

  /// exact frame 读取原节点的当时属性；多个节点不能通过 activeElement 猜关联。
  func testRealInputMetadataAndMultipleFiles() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let first = try harness.file("第一份.txt", bytes: Data("A".utf8))
    let second = try harness.file("第二份.txt", bytes: Data("B".utf8))
    harness.selectedURLs = [first, second]
    try await harness.evaluateVoid(
      "const x = document.getElementById('file'); x.multiple = true; x.accept = '.txt,text/plain'; x.setAttribute('capture', 'environment')"
    )
    let result = try await harness.activate("document.getElementById('file').click()")
    XCTAssertEqual(result["count"] as? Int, 2)
    XCTAssertEqual(
      result["names"] as? [String], [first.lastPathComponent, second.lastPathComponent])
    let context = try XCTUnwrap(harness.contexts.last)
    XCTAssertEqual(context.accept, ".txt,text/plain")
    XCTAssertEqual(context.capture, "environment")
    XCTAssertTrue(context.multiple)
    XCTAssertFalse(context.directory)
  }

  /// 大于设备桥 Base64 上限的文件和零字节由 WebKit URL 导入，不制造占位 File。
  func testLargeAndEmptyFilesUseActualWebKitBytes() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    var bytes = Data(repeating: 0x5A, count: 16 * 1024 * 1024 + 31)
    bytes[0] = 0x11
    bytes[bytes.count - 1] = 0xEE
    let large = try harness.file("超过桥上限.bin", bytes: bytes)
    let empty = try harness.file("空文件.txt", bytes: Data())
    harness.selectedURLs = [large, empty]
    try await harness.evaluateVoid("document.getElementById('file').multiple = true")
    let result = try await harness.activate("document.getElementById('file').click()")
    XCTAssertEqual(result["sizes"] as? [Int], [bytes.count, 0])
    XCTAssertEqual(result["firstByte"] as? Int, 0x11)
    XCTAssertEqual(result["lastByte"] as? Int, 0xEE)
    XCTAssertEqual(result["middleByte"] as? Int, 0x5A)
    XCTAssertEqual(
      result["names"] as? [String], [large.lastPathComponent, empty.lastPathComponent])
  }

  /// HTML 关闭确认前不能打开 scanner；清理旧 panel 不能提前解锁或消费迟到文件。
  func testPanelCleanupWaitsForActualCloseAcknowledgement() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    harness.holdPresentation = true
    harness.holdClose = true
    let opened = expectation(description: "actual-webkit-panel")
    harness.onPresent = { opened.fulfill() }
    try await harness.evaluateVoid("document.getElementById('file').click()")
    await fulfillment(of: [opened], timeout: 5)
    XCTAssertNil(harness.gate.acquire(owner: UUID(), kind: "scan"))
    harness.coordinator.cleanup()
    XCTAssertNil(harness.gate.acquire(owner: UUID(), kind: "scan"))
    harness.pendingSelection?(.selected([try harness.file("迟到.txt", bytes: Data([1]))]))
    XCTAssertNil(harness.gate.acquire(owner: UUID(), kind: "scan"))
    harness.pendingClose?()
    let next = try await harness.acquireAfterClose()
    harness.pendingClose?()
    XCTAssertTrue(harness.gate.owns(next))
    harness.gate.release(next)
  }

  /// scanner 已占资源时，在原浏览器激活点明确拒绝第二个 HTML chooser。
  func testScannerLeaseRejectsSecondActualPanel() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let lease = try XCTUnwrap(harness.gate.acquire(owner: UUID(), kind: "scan"))
    defer { harness.gate.release(lease) }
    let called = expectation(description: "busy-input-rejected")
    harness.onBusy = { called.fulfill() }
    try await harness.evaluateVoid("document.getElementById('file').click()")
    await fulfillment(of: [called], timeout: 5)
    XCTAssertEqual(harness.contexts.count, 0)
    XCTAssertEqual(harness.panelCount, 0)
    XCTAssertTrue(harness.gate.owns(lease))
  }

  /// 同 frame 的嵌套 B 激活不能用 A 的 nonce 冒充原 input，也不能遗留已取消的 A。
  func testNestedInputCannotConsumeAnotherInputContext() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let released = expectation(description: "prevented-reservation-released")
    harness.onReservationReleased = { released.fulfill() }
    try await harness.evaluateVoid(
      "const a = document.getElementById('file'); a.accept = 'image/*'; const b = document.createElement('input'); b.type = 'file'; b.accept = 'video/*'; document.body.append(b); a.addEventListener('click', event => { b.click(); event.preventDefault(); }, {once:true}); a.click()"
    )
    await fulfillment(of: [released], timeout: 5)
    XCTAssertGreaterThan(harness.busyCount, 0)
    XCTAssertEqual(harness.panelCount, 0)
    XCTAssertTrue(harness.contexts.isEmpty)
    let next = try XCTUnwrap(harness.gate.acquire(owner: UUID(), kind: "scan"))
    harness.gate.release(next)
  }

  /// 嵌套 B 被拒绝后，未取消的 A 仍须把真实文件交给自己的原节点。
  func testNestedBusyInputPreservesOriginalSelection() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let file = try harness.file("外层.txt", bytes: Data("outer".utf8))
    harness.selectedURLs = [file]
    try await harness.evaluateVoid(
      "const a = document.getElementById('file'); a.accept = '.txt'; const b = document.createElement('input'); b.type = 'file'; b.accept = 'video/*'; b.id = 'nested'; document.body.append(b); a.addEventListener('click', () => b.click(), {once:true})"
    )
    let result = try await harness.activate("window.originalInput.click()")
    XCTAssertEqual(result["sameInput"] as? Bool, true)
    XCTAssertEqual(result["text"] as? String, "outer")
    XCTAssertEqual(harness.contexts.last?.accept, ".txt")
    XCTAssertEqual(harness.panelCount, 1)
    XCTAssertEqual(harness.busyCount, 1)
    let nestedCount = try await harness.webView.callAsyncJavaScript(
      "return document.getElementById('nested').files.length;", arguments: [:], in: nil,
      contentWorld: .page)
    XCTAssertEqual(nestedCount as? Int, 0)
  }

  /// label 的转发 click 被业务取消时，label 默认动作本身不能留下永久预占。
  func testPreventedLabelForwardingReleasesReservation() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let released = expectation(description: "label-forwarding-released")
    harness.onReservationReleased = { released.fulfill() }
    try await harness.evaluateVoid(
      "window.originalInput.addEventListener('click', event => event.preventDefault(), {once:true}); document.getElementById('label').click()"
    )
    await fulfillment(of: [released], timeout: 5)
    XCTAssertEqual(harness.panelCount, 0)
    let next = try XCTUnwrap(harness.gate.acquire(owner: UUID(), kind: "scan"))
    harness.gate.release(next)
  }

  /// 被业务 preventDefault 的激活不能遗留预留；保留浏览器默认事件顺序。
  func testPreventedActivationDoesNotLeaveReservation() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let released = expectation(description: "prevented-reservation-released")
    harness.onReservationReleased = { released.fulfill() }
    try await harness.evaluateVoid(
      "const x = document.getElementById('file'); x.addEventListener('click', e => e.preventDefault(), {once:true}); x.click()"
    )
    // 只排空实际脚本微任务，不按超时猜测某个原生窗口已经关闭。
    try await harness.drainDispatch()
    await fulfillment(of: [released], timeout: 5)
    XCTAssertEqual(harness.panelCount, 0)
    let lease = try XCTUnwrap(harness.gate.acquire(owner: UUID(), kind: "scan"))
    harness.gate.release(lease)
  }

  /// 默认动作执行前类型或 disabled 已变更时，不能为未打开的窗口永久占用租约。
  func testInvalidatedActivationReleasesUnattachedReservation() async throws {
    for mutation in ["x.type = 'text'", "x.disabled = true"] {
      let harness = try await HTMLFilePanelHarness(directoryID: UUID())
      defer { harness.dispose() }
      let released = expectation(description: "invalidated-input-released")
      harness.onReservationReleased = { released.fulfill() }
      try await harness.evaluateVoid(
        "const x = document.getElementById('file'); x.addEventListener('click', () => { \(mutation); }, {once:true}); x.click()"
      )
      await fulfillment(of: [released], timeout: 5)
      XCTAssertEqual(harness.panelCount, 0)
      let lease = try XCTUnwrap(harness.gate.acquire(owner: UUID(), kind: "scan"))
      harness.gate.release(lease)
    }
  }

  /// 子 frame 保留自己的真实节点与 accept，不能从主 frame 的 input 推断参数。
  func testIframePanelUsesItsOwnInput() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let file = try harness.file("子页面.txt", bytes: Data("child".utf8))
    harness.selectedURLs = [file]
    try await harness.installIframe()
    let result = try await harness.activate(
      "document.getElementById('frame').contentWindow.document.getElementById('child').click()",
      expectedInput:
        "document.getElementById('frame').contentWindow.document.getElementById('child')")
    XCTAssertEqual(result["sameInput"] as? Bool, true)
    XCTAssertEqual(result["text"] as? String, "child")
    XCTAssertEqual(harness.contexts.last?.accept, ".txt")
    let count = try await harness.webView.callAsyncJavaScript(
      "return window.originalInput.files.length", arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(count as? Int, 0)
  }
}

/// 用独立窗口与内存页面保留实际 WebKit 安全、事件和 FileList 路径。
@MainActor
private final class HTMLFilePanelHarness: NSObject, WKUIDelegate, WKNavigationDelegate {
  let gate = PluginDeviceInteractionCoordinator()
  let webView: WKWebView
  private let window: UIWindow
  private let directory: URL
  private var navigation: CheckedContinuation<Void, any Error>?
  var selectedURLs: [URL] = []
  var contexts: [PluginHTMLFileInputContext] = []
  var panelCount = 0
  var busyCount = 0
  var holdPresentation = false
  var holdClose = false
  var onPresent: (() -> Void)?
  var onPanel: (() -> Void)?
  var onBusy: (() -> Void)?
  var onReservationReleased: (() -> Void)?
  var pendingSelection: ((PluginHTMLFilePanelCoordinator.Outcome) -> Void)?
  var pendingClose: (() -> Void)?
  private(set) var coordinator: PluginHTMLFilePanelCoordinator!

  /// 仅 UI 和 URL 由测试提供，页面激活、prompt、原生 panel 关联仍由 WebKit 完成。
  init(directoryID: UUID) async throws {
    let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("MoviePilotHTMLFileTests", isDirectory: true)
    directory = root.appendingPathComponent(directoryID.uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.setURLSchemeHandler(
      HTMLFileFixtureSchemeHandler(directory: directory),
      forURLScheme: PluginShellSchemeHandler.scheme)
    configuration.userContentController.addUserScript(
      WKUserScript(
        source: PluginHTMLFileInputTracker.source, injectionTime: .atDocumentStart,
        forMainFrameOnly: false, in: .page))
    webView = WKWebView(
      frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    window = UIWindow(windowScene: scene)
    super.init()
    coordinator = PluginHTMLFilePanelCoordinator(
      webView: webView, interactions: gate,
      environment: .init(
        present: { [weak self] context, callback in
          guard let self else { return }
          self.contexts.append(context)
          self.onPresent?()
          if self.holdPresentation {
            self.pendingSelection = callback
          } else {
            callback(.selected(self.selectedURLs))
          }
        },
        close: { [weak self] callback in
          guard let self else { return }
          if self.holdClose { self.pendingClose = callback } else { callback() }
        }),
      onBusy: { [weak self] in
        self?.busyCount += 1
        self?.onBusy?()
      })
    let controller = UIViewController()
    controller.view = webView
    window.rootViewController = controller
    window.windowLevel = .alert + 1
    window.isHidden = false
    webView.uiDelegate = self
    webView.navigationDelegate = self
    let page = directory.appendingPathComponent("index.html")
    try Self.page.write(to: page, atomically: true, encoding: .utf8)
    try await withCheckedThrowingContinuation { continuation in
      navigation = continuation
      webView.load(URLRequest(url: URL(string: "mp-plugin://shell/index.html")!))
    }
  }

  /// 创建真正的 URL 文件以交给 WebKit，测试结束只删独占任务目录。
  func file(_ name: String, bytes: Data) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try bytes.write(to: url)
    return url
  }

  /// 每次实际选择前清事件与 value，以允许重复选择同一文件。
  func resetEvents() async throws {
    try await evaluateVoid(
      "window.events = []; document.querySelectorAll('input[type=file]').forEach(x => x.value = '')"
    )
  }

  /// 子页面仍由 WKUserScript 的 all-frame documentStart 安装，不在测试里手调 tracker。
  func installIframe() async throws {
    let child = directory.appendingPathComponent("child.html")
    try """
    <!doctype html><input type="file" id="child" accept=".txt">
    <script>document.getElementById('child').addEventListener('change', event => parent.onActualFileChange?.({target:event.target,isTrusted:event.isTrusted}));</script>
    """.write(to: child, atomically: true, encoding: .utf8)
    _ = try await webView.callAsyncJavaScript(
      "return await new Promise((resolve,reject) => { const frame = document.createElement('iframe'); frame.id = 'frame'; frame.onload = () => resolve(null); frame.onerror = reject; frame.src = 'child.html'; document.body.append(frame); });",
      arguments: [:], in: nil, contentWorld: .page)
  }

  /// 真实文件 change promise 包含可信事件和 WebKit File 对象，不手动派发事件。
  func activate(_ script: String, expectedInput: String = "window.originalInput") async throws
    -> [String: Any]
  {
    let body = """
      return await new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('actual file change missing')), 5000);
        window.onActualFileChange = async (event) => {
          try {
            const input = event.target;
            const files = input.files;
            const first = files[0];
            const head = first ? new Uint8Array(await first.slice(0, 1).arrayBuffer()) : [];
            const tail = first ? new Uint8Array(await first.slice(-1).arrayBuffer()) : [];
            const middle = first ? new Uint8Array(await first.slice(1024, 1025).arrayBuffer()) : [];
            const text = first && first.size < 1024 ? await first.text() : null;
            clearTimeout(timer);
            resolve({name:first?.name, text, count:files.length, names:Array.from(files,x=>x.name),
              sizes:Array.from(files,x=>x.size), isFile:first instanceof input.ownerDocument.defaultView.File, isFileList:files instanceof input.ownerDocument.defaultView.FileList,
              sameInput:input === (\(expectedInput)), connected:input.isConnected, originalPreserved:window.originalInput === document.getElementById('file'),
              trusted:event.isTrusted, firstByte:head[0]??null, lastByte:tail[0]??null, middleByte:middle[0]??null});
          } catch (error) { clearTimeout(timer); reject(error); }
        };
        try { \(script); } catch (error) { clearTimeout(timer); reject(error); }
      });
      """
    let value = try await webView.callAsyncJavaScript(
      body, arguments: [:], in: nil, contentWorld: .page)
    return try XCTUnwrap(value as? [String: Any])
  }

  /// 普通脚本不触碰 delegate，等待 WebKit 自己执行同步 prompt 和默认动作。
  func evaluateVoid(_ script: String) async throws {
    _ = try await webView.callAsyncJavaScript(
      script + "; return null;", arguments: [:], in: nil, contentWorld: .page)
  }

  /// 两轮消息只排空观察脚本的事件派发队列，不把时间流逝当物理关闭证据。
  func drainDispatch() async throws {
    _ = try await webView.callAsyncJavaScript(
      "return await new Promise(resolve => { const c = new MessageChannel(); let turns = 0; c.port1.onmessage = () => { if (++turns === 2) { c.port1.close(); c.port2.close(); resolve(null); } else c.port2.postMessage(null); }; c.port2.postMessage(null); });",
      arguments: [:], in: nil, contentWorld: .page)
  }

  /// 物理关闭后仍等待正式 coordinator 清除 exact-frame 引用的实际 ACK。
  func acquireAfterClose() async throws -> PluginDeviceInteractionCoordinator.Lease {
    for _ in 0..<200 {
      if let lease = gate.acquire(owner: UUID(), kind: "scan") { return lease }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw NSError(
      domain: "HTMLFilePanelTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "实际关闭 ACK 未释放资源"])
  }

  /// 只消费保留 prompt；普通页面 prompt 保持取消语义，避免测试弹窗。
  func webView(
    _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
    defaultText: String?, initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping @MainActor @Sendable (String?) -> Void
  ) {
    let response = coordinator.handlePrompt(prompt, defaultText: defaultText, frame: frame)
    if let response, let data = response.data(using: .utf8),
      let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      payload["status"] as? String == "released"
    {
      onReservationReleased?()
    }
    completionHandler(response)
  }

  /// 真实 WebKit callback 统计，可证明测试没有直接调用 coordinator.openPanel。
  @available(iOS 18.4, *)
  func webView(
    _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
    initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
  ) {
    panelCount += 1
    onPanel?()
    coordinator.openPanel(parameters: parameters, frame: frame, completion: completionHandler)
  }

  /// 内存页面加载结束后才允许测试激活输入。
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    self.navigation?.resume()
    self.navigation = nil
  }

  /// 页面失败必须让测试失败，不能等待空页面再把结果写成未找到 input。
  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: any Error
  ) {
    self.navigation?.resume(throwing: error)
    self.navigation = nil
  }

  /// 销毁只涉及专用窗口、WebView 和 UUID 目录，保留 App 现有会话与设备状态。
  func dispose() {
    coordinator.cleanup()
    pendingClose?()
    window.isHidden = true
    window.rootViewController = nil
    webView.uiDelegate = nil
    webView.navigationDelegate = nil
    webView.stopLoading()
    try? FileManager.default.removeItem(at: directory)
  }

  /// 捕获 shadow DOM 时沿 composedPath 读取真实 input；仅观察真实 change。
  private static let page = """
    <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
    <input type="file" id="file"><label for="file" id="label">选择</label>
    <script>
    window.events = [];
    window.originalInput = document.getElementById('file');
    function observe(event) {
      const input = event.composedPath().find(x => x instanceof HTMLInputElement && x.type === 'file');
      if (!input) return;
      window.events.push(event.type);
      if (window.onActualFileChange) window.onActualFileChange({target:input,isTrusted:event.isTrusted});
    }
    document.addEventListener('change', observe, true);
    const originalAttach = Element.prototype.attachShadow;
    Element.prototype.attachShadow = function(init) {
      const root = Reflect.apply(originalAttach,this,[init]);
      root.addEventListener('change',observe,true);
      return root;
    };
    </script>
    """
}

/// 无凭据的同源 HTML 夹具；与正式插件使用相同 scheme/host，不放宽 WebKit 文件源策略。
@MainActor
private final class HTMLFileFixtureSchemeHandler: NSObject, WKURLSchemeHandler {
  private let directory: URL

  /// 仅允许读取当前测试独占目录中的两个 HTML 页面，不提供任意磁盘资源。
  init(directory: URL) {
    self.directory = directory
    super.init()
  }

  /// 页面按真正虚拟源响应，iframe 的默认事件和安全源均由 WebKit 决定。
  func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
    guard let url = urlSchemeTask.request.url, url.host == "shell",
      ["/index.html", "/child.html"].contains(url.path)
    else {
      urlSchemeTask.didFailWithError(URLError(.unsupportedURL))
      return
    }
    do {
      let data = try Data(contentsOf: directory.appendingPathComponent(url.lastPathComponent))
      urlSchemeTask.didReceive(
        URLResponse(
          url: url, mimeType: "text/html", expectedContentLength: data.count,
          textEncodingName: "utf-8"))
      urlSchemeTask.didReceive(data)
      urlSchemeTask.didFinish()
    } catch {
      urlSchemeTask.didFailWithError(error)
    }
  }

  /// HTML 同步读取已结束，没有异步任务或鉴权请求需要撤回。
  func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
