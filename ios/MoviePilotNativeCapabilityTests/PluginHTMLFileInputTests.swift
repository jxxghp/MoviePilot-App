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

  /// 原节点的目录属性让 WebKit 递归导入真实根目录，保留相对路径与零字节文件。
  func testDirectoryInputPreservesActualRelativePathsAndBytes() async throws {
    for multiple in [false, true] {
      let harness = try await HTMLFilePanelHarness(directoryID: UUID())
      defer { harness.dispose() }
      let root = try harness.folder("选择目录 😀")
      let expectedFiles = [
        "\(root.lastPathComponent)/根文件.txt": Data("根目录内容".utf8),
        "\(root.lastPathComponent)/二层/子文件 😀.bin": Data([0x00, 0x7F, 0xFF]),
        "\(root.lastPathComponent)/二层/空文件.txt": Data(),
      ]
      for (path, bytes) in expectedFiles {
        _ = try harness.file(path, bytes: bytes)
      }
      harness.selectedURLs = [root]
      try await harness.evaluateVoid(
        "window.originalInput.setAttribute('webkitdirectory', ''); window.originalInput.multiple = \(multiple)"
      )
      let result = try await harness.activate("window.originalInput.click()")
      let entries = try XCTUnwrap(result["entries"] as? [[String: Any]])
      XCTAssertEqual(entries.count, expectedFiles.count)
      // 递归遍历顺序由 WebKit 和文件系统决定，只要求真实相对路径集合完整。
      XCTAssertEqual(
        Set(entries.compactMap { $0["relativePath"] as? String }), Set(expectedFiles.keys))
      for entry in entries {
        let path = try XCTUnwrap(entry["relativePath"] as? String)
        let expected = try XCTUnwrap(expectedFiles[path])
        XCTAssertEqual(entry["size"] as? Int, expected.count, path)
        XCTAssertEqual(entry["bytes"] as? [Int], expected.map { Int($0) }, path)
        XCTAssertEqual(entry["isFile"] as? Bool, true, path)
      }
      XCTAssertEqual(result["sameInput"] as? Bool, true)
      XCTAssertEqual(result["isFileList"] as? Bool, true)
      XCTAssertEqual(result["trusted"] as? Bool, true)
      XCTAssertEqual(result["originalPreserved"] as? Bool, true)
      XCTAssertEqual(harness.contexts.last?.directory, true)
      XCTAssertEqual(harness.contexts.last?.multiple, multiple)
      XCTAssertEqual(harness.panelCount, 1)
      XCTAssertEqual(harness.nativeCompletionCount, 1)
      let next = try await harness.acquireAfterClose()
      harness.gate.release(next)
    }
  }

  /// 不清空 value 重选同一 URL 或取消时，观察浏览器真实终态并保留原 FileList 内容。
  func testRepeatedSameFileAndCancellationPreserveOriginalFileList() async throws {
    let harness = try await HTMLFilePanelHarness(directoryID: UUID())
    defer { harness.dispose() }
    let text = "同一个原始文件 😀"
    let file = try harness.file("重复选择.txt", bytes: Data(text.utf8))
    harness.selectedURLs = [file]
    let first = try await harness.activate("window.originalInput.click()")
    let initialValue = try XCTUnwrap(first["value"] as? String)
    XCTAssertTrue(initialValue.hasSuffix(file.lastPathComponent))
    XCTAssertEqual(first["event"] as? String, "change")
    for cancelSelection in [false, true] {
      harness.cancelSelection = cancelSelection
      // 只清观察记录，保留同一个 input、value 和 WebKit FileList。
      try await harness.evaluateVoid("window.events = []")
      let result = try await harness.activate(
        "window.originalInput.click()", acceptedEvents: ["change", "cancel"])
      let event = try XCTUnwrap(result["event"] as? String)
      XCTContext.runActivity(named: "\(cancelSelection ? "显式取消" : "重选同一 URL")：WebKit \(event)") {
        activity in
        let observation = XCTAttachment(string: "真实 WebKit 终态：\(event)")
        observation.lifetime = .keepAlways
        activity.add(observation)
      }
      XCTAssertTrue(["change", "cancel"].contains(event))
      XCTAssertEqual(result["count"] as? Int, 1)
      XCTAssertEqual(result["names"] as? [String], [file.lastPathComponent])
      XCTAssertEqual(result["sizes"] as? [Int], [Data(text.utf8).count])
      XCTAssertEqual(result["text"] as? String, text)
      XCTAssertEqual(result["value"] as? String, initialValue)
      XCTAssertEqual(result["sameInput"] as? Bool, true)
      XCTAssertEqual(result["isFile"] as? Bool, true)
      XCTAssertEqual(result["isFileList"] as? Bool, true)
      XCTAssertEqual(result["trusted"] as? Bool, true)
      XCTAssertEqual(result["originalPreserved"] as? Bool, true)
      let next = try await harness.acquireAfterClose()
      harness.gate.release(next)
    }
    XCTAssertEqual(harness.panelCount, 3)
    XCTAssertEqual(harness.contexts.count, 3)
    XCTAssertEqual(harness.nativeCompletionCount, 3)
  }

  /// 相似但不相等的 mp-plugin 主机不能取得原生选择 UI 或占用受控 shell 的资源门。
  func testUntrustedPluginHostCannotPresentActualPanel() async throws {
    let harness = try await HTMLFilePanelHarness(
      directoryID: UUID(), host: "shell.untrusted.invalid")
    defer { harness.dispose() }
    harness.selectedURLs = [try harness.file("禁止导入.txt", bytes: Data("untrusted".utf8))]
    let panel = expectation(description: "untrusted-actual-panel-rejected")
    harness.onPanel = { panel.fulfill() }
    try await harness.evaluateVoid("window.originalInput.click()")
    await fulfillment(of: [panel], timeout: 5)
    try await harness.drainDispatch()
    XCTAssertEqual(harness.promptStatuses, ["unsupported"])
    XCTAssertTrue(harness.contexts.isEmpty)
    XCTAssertEqual(harness.panelCount, 1)
    XCTAssertEqual(harness.nativeCompletionCount, 1)
    let count = try await harness.webView.callAsyncJavaScript(
      "return window.originalInput.files.length", arguments: [:], in: nil, contentWorld: .page)
    XCTAssertEqual(count as? Int, 0)
    let next = try XCTUnwrap(harness.gate.acquire(owner: UUID(), kind: "scan"))
    harness.gate.release(next)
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

  /// 激活时移除或最初已脱离文档的原 input，必须经真实释放或 WK completion 结束预占。
  func testDetachedInputActivationReachesNativeTerminalAndReleasesLease() async throws {
    for initiallyDetached in [false, true] {
      let harness = try await HTMLFilePanelHarness(directoryID: UUID())
      defer { harness.dispose() }
      harness.selectedURLs = [try harness.file("脱离节点.txt", bytes: Data("detached".utf8))]
      let terminal = expectation(description: "detached-input-native-terminal")
      var observedTerminals: [String] = []
      let observeTerminal: (String) -> Void = { outcome in
        observedTerminals.append(outcome)
        if observedTerminals.count == 1 { terminal.fulfill() }
      }
      harness.onReservationReleased = { observeTerminal("released") }
      harness.onNativeCompletion = { observeTerminal("completion") }
      let setup =
        initiallyDetached
        ? "const x = document.createElement('input'); x.type = 'file';"
        : "const x = window.originalInput; x.addEventListener('click', () => x.remove(), {once:true});"
      try await harness.evaluateVoid(setup + " window.detachedInput = x; x.click()")
      await fulfillment(of: [terminal], timeout: 5)
      XCTAssertTrue(harness.promptStatuses.contains("reserved"))
      XCTAssertFalse(observedTerminals.isEmpty)
      let connected = try await harness.webView.callAsyncJavaScript(
        "return window.detachedInput.isConnected", arguments: [:], in: nil, contentWorld: .page)
      XCTAssertEqual(connected as? Bool, false)
      // DOM 结果可能不再冒泡；仅正式原生终态之后才验证资源门，不能靠排空队列解锁。
      let next = try await harness.acquireAfterClose()
      harness.gate.release(next)
      XCTContext.runActivity(
        named:
          "\(initiallyDetached ? "最初 detached" : "click 中移除")：\(observedTerminals.joined(separator: ","))"
      ) { activity in
        let observation = XCTAttachment(
          string: "真实原生终态：\(observedTerminals.joined(separator: ","))")
        observation.lifetime = .keepAlways
        activity.add(observation)
      }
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
  var cancelSelection = false
  var contexts: [PluginHTMLFileInputContext] = []
  var promptStatuses: [String] = []
  var panelCount = 0
  var nativeCompletionCount = 0
  var busyCount = 0
  var holdPresentation = false
  var holdClose = false
  var onPresent: (() -> Void)?
  var onPanel: (() -> Void)?
  var onNativeCompletion: (() -> Void)?
  var onBusy: (() -> Void)?
  var onReservationReleased: (() -> Void)?
  var pendingSelection: ((PluginHTMLFilePanelCoordinator.Outcome) -> Void)?
  var pendingClose: (() -> Void)?
  private(set) var coordinator: PluginHTMLFilePanelCoordinator!

  /// 仅 UI 和 URL 由测试提供，页面激活、prompt、原生 panel 关联仍由 WebKit 完成。
  init(directoryID: UUID, host: String = PluginShellSchemeHandler.host) async throws {
    let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("MoviePilotHTMLFileTests", isDirectory: true)
    directory = root.appendingPathComponent(directoryID.uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.setURLSchemeHandler(
      HTMLFileFixtureSchemeHandler(directory: directory, host: host),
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
            callback(self.cancelSelection ? .cancelled : .selected(self.selectedURLs))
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
      webView.load(URLRequest(url: URL(string: "mp-plugin://\(host)/index.html")!))
    }
  }

  /// 创建真正的 URL 文件以交给 WebKit，测试结束只删独占任务目录。
  func file(_ name: String, bytes: Data) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try bytes.write(to: url)
    return url
  }

  /// 创建可交给系统目录选择结果的真实根目录，不预先展开或制造文件列表。
  func folder(_ name: String) throws -> URL {
    let url = directory.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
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
    <script>for (const type of ['change','cancel']) document.getElementById('child').addEventListener(type, event => parent.onActualFileOutcome?.({type:event.type,target:event.target,isTrusted:event.isTrusted}));</script>
    """.write(to: child, atomically: true, encoding: .utf8)
    _ = try await webView.callAsyncJavaScript(
      "return await new Promise((resolve,reject) => { const frame = document.createElement('iframe'); frame.id = 'frame'; frame.onload = () => resolve(null); frame.onerror = reject; frame.src = 'child.html'; document.body.append(frame); });",
      arguments: [:], in: nil, contentWorld: .page)
  }

  /// 真实浏览器终态包含可信事件与 File 对象；重复选择可接受 change 或 cancel，不派发事件。
  func activate(
    _ script: String, expectedInput: String = "window.originalInput",
    acceptedEvents: [String] = ["change"]
  ) async throws -> [String: Any] {
    let body = """
      return await new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('actual file terminal event missing')), 5000);
        window.onActualFileOutcome = async (event) => {
          if (!acceptedEvents.includes(event.type)) return;
          try {
            const input = event.target;
            const files = input.files;
            const first = files[0];
            const head = first ? new Uint8Array(await first.slice(0, 1).arrayBuffer()) : [];
            const tail = first ? new Uint8Array(await first.slice(-1).arrayBuffer()) : [];
            const middle = first ? new Uint8Array(await first.slice(1024, 1025).arrayBuffer()) : [];
            const text = first && first.size < 1024 ? await first.text() : null;
            const entries = await Promise.all(Array.from(files, async file => ({
              name:file.name, relativePath:file.webkitRelativePath, size:file.size,
              isFile:file instanceof input.ownerDocument.defaultView.File,
              bytes:file.size < 1024 ? Array.from(new Uint8Array(await file.arrayBuffer())) : null
            })));
            clearTimeout(timer);
            resolve({event:event.type, value:input.value, name:first?.name, text, entries, count:files.length, names:Array.from(files,x=>x.name),
              sizes:Array.from(files,x=>x.size), isFile:first instanceof input.ownerDocument.defaultView.File, isFileList:files instanceof input.ownerDocument.defaultView.FileList,
              sameInput:input === (\(expectedInput)), connected:input.isConnected, originalPreserved:window.originalInput === document.getElementById('file'),
              trusted:event.isTrusted, firstByte:head[0]??null, lastByte:tail[0]??null, middleByte:middle[0]??null});
          } catch (error) { clearTimeout(timer); reject(error); }
        };
        try { \(script); } catch (error) { clearTimeout(timer); reject(error); }
      });
      """
    let value = try await webView.callAsyncJavaScript(
      body, arguments: ["acceptedEvents": acceptedEvents], in: nil, contentWorld: .page)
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
      let status = payload["status"] as? String
    {
      promptStatuses.append(status)
      if status == "released" { onReservationReleased?() }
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
    coordinator.openPanel(parameters: parameters, frame: frame) { [weak self] urls in
      completionHandler(urls)
      self?.nativeCompletionCount += 1
      self?.onNativeCompletion?()
    }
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

  /// 捕获 shadow DOM 时沿 composedPath 读取真实 input；仅观察浏览器 change/cancel。
  private static let page = """
    <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
    <input type="file" id="file"><label for="file" id="label">选择</label>
    <script>
    window.events = [];
    window.originalInput = document.getElementById('file');
    // 沿真实事件路径保留原 input，取消与重复选择也交由 WebKit 决定。
    function observe(event) {
      const input = event.composedPath().find(x => x instanceof HTMLInputElement && x.type === 'file');
      if (!input) return;
      window.events.push(event.type);
      if (window.onActualFileOutcome) window.onActualFileOutcome({type:event.type,target:input,isTrusted:event.isTrusted});
    }
    document.addEventListener('change', observe, true);
    document.addEventListener('cancel', observe, true);
    const originalAttach = Element.prototype.attachShadow;
    Element.prototype.attachShadow = function(init) {
      const root = Reflect.apply(originalAttach,this,[init]);
      root.addEventListener('change',observe,true);
      root.addEventListener('cancel',observe,true);
      return root;
    };
    </script>
    """
}

/// 无凭据的独占 HTML 夹具；默认同源，也可提供不可信主机来验证正式来源策略。
@MainActor
private final class HTMLFileFixtureSchemeHandler: NSObject, WKURLSchemeHandler {
  private let directory: URL
  private let host: String

  /// 仅为指定测试主机读取独占目录中的两个页面；正式 coordinator 继续使用默认来源策略。
  init(directory: URL, host: String) {
    self.directory = directory
    self.host = host
    super.init()
  }

  /// 页面按真正虚拟源响应，iframe 的默认事件和安全源均由 WebKit 决定。
  func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
    guard let url = urlSchemeTask.request.url, url.host == host,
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
