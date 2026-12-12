import Foundation
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import MoviePilot

/// 原生 URL 保真与真实文档控制器生命周期回归，不启动相机或伪造文件选择结果。
final class PluginHTMLFileDriverTests: XCTestCase {
  /// 正式 driver 实际呈现文档 picker，并且只有 UIKit dismissal 完成后才能确认关闭。
  @MainActor
  func testActualDocumentPickerCloseAcknowledgesAfterDismissal() async throws {
    let harness = try HTMLFileDriverWindow()
    let driver = PluginHTMLFilePanelDriver(presentationSource: { harness.presenter })
    defer {
      driver.close {}
      harness.dispose()
    }
    let presented = expectation(description: "actual-document-picker-presented")
    harness.presenter.onPresentationCompleted = { controller in
      XCTAssertTrue(controller is UIDocumentPickerViewController)
      presented.fulfill()
    }
    let context = try PluginHTMLFileInputContext(
      payload: [
        "accept": ".txt", "capture": NSNull(), "multiple": false, "directory": false,
      ], nonce: "actual-document-picker")
    var outcomes = 0
    driver.present(context) { _ in outcomes += 1 }
    await fulfillment(of: [presented], timeout: 5)
    let picker = try XCTUnwrap(
      harness.root.presentedViewController as? UIDocumentPickerViewController)
    XCTAssertTrue(picker.presentingViewController === harness.root)
    XCTAssertTrue(picker.viewIfLoaded?.window === harness.window)
    XCTAssertFalse(picker.isBeingPresented)
    XCTAssertFalse(picker.allowsMultipleSelection)

    let closed = expectation(description: "actual-document-picker-dismissal-ack")
    var acknowledgements = 0
    driver.close {
      acknowledgements += 1
      XCTAssertNil(harness.root.presentedViewController)
      XCTAssertNil(harness.presenter.presentedViewController)
      XCTAssertNil(picker.presentingViewController)
      XCTAssertNil(picker.viewIfLoaded?.window)
      closed.fulfill()
    }
    await fulfillment(of: [closed], timeout: 5)
    XCTAssertEqual(acknowledgements, 1)
    XCTAssertEqual(outcomes, 0)
  }

  /// present 返回后立即 close；真实转场尚未完成时不能提前确认关闭。
  @MainActor
  func testImmediateDocumentPickerCloseWaitsForPresentationTransitionCleanup() async throws {
    let harness = try HTMLFileDriverWindow()
    let driver = PluginHTMLFilePanelDriver(presentationSource: { harness.presenter })
    defer {
      driver.close {}
      harness.dispose()
    }
    let context = try PluginHTMLFileInputContext(
      payload: [
        "accept": ".txt", "capture": NSNull(), "multiple": false, "directory": false,
      ], nonce: "immediately-closed-document-picker")
    let closed = expectation(description: "immediate-close-waits-for-actual-uikit-cleanup")
    var acknowledgements = 0
    var outcomes = 0
    driver.present(context) { _ in outcomes += 1 }
    driver.close {
      acknowledgements += 1
      // 保留原控制器引用，在 ACK 时检查其真正的 UIKit 关联已全部拆除。
      let picker =
        harness.presenter.presentationStartedController as? UIDocumentPickerViewController
      XCTAssertNotNil(picker)
      XCTAssertNil(harness.root.presentedViewController)
      XCTAssertNil(harness.presenter.presentedViewController)
      XCTAssertNil(picker?.presentingViewController)
      XCTAssertNil(picker?.viewIfLoaded?.window)
      XCTAssertEqual(picker?.isBeingPresented, false)
      XCTAssertEqual(picker?.isBeingDismissed, false)
      closed.fulfill()
    }
    XCTAssertEqual(acknowledgements, 0, "UIKit 呈现仍在等待，不能把尚无 presenting 关联当作已关闭")
    await fulfillment(of: [closed], timeout: 5)
    XCTAssertEqual(acknowledgements, 1)
    XCTAssertEqual(outcomes, 0)
  }

  /// 菜单已经开始真实消失时 close 只等待原转场，不得提前 ACK 或迟到呈现第二个 picker。
  @MainActor
  func testMenuSourceDismissalOverlappingCloseWaitsForOriginalTransition() async throws {
    for alreadyDismissing in [false, true] {
      let harness = try HTMLFileDriverWindow()
      let driver = PluginHTMLFilePanelDriver(presentationSource: { harness.presenter })
      defer {
        driver.close {}
        harness.dispose()
      }
      let presented = expectation(description: "actual-source-menu-presented")
      var presentations = 0
      harness.presenter.onPresentationCompleted = { controller in
        presentations += 1
        XCTAssertTrue(controller is UIAlertController)
        if presentations == 1 { presented.fulfill() }
      }
      let context = try PluginHTMLFileInputContext(
        payload: [
          "accept": "image/*", "capture": NSNull(), "multiple": false, "directory": false,
        ], nonce: "source-menu-close-overlap")
      var outcomes = 0
      driver.present(context) { _ in outcomes += 1 }
      await fulfillment(of: [presented], timeout: 5)
      let menu = try XCTUnwrap(harness.root.presentedViewController as? UIAlertController)
      var expectedClosures: [XCTestExpectation] = []
      if alreadyDismissing {
        // 注入“UIKit 已开始自动关闭”的时序，仍执行真实转场而非伪造 completion。
        let originalDismissal = expectation(description: "original-uikit-menu-dismissal")
        menu.dismiss(animated: true) { originalDismissal.fulfill() }
        expectedClosures.append(originalDismissal)
      }
      // 与真实 UIAlertAction 共用来源入口，仍由 UIKit 执行或完成第一次实际 dismissal。
      driver.selectSource(.documents)
      XCTAssertTrue(menu.isBeingDismissed)
      let closed = expectation(description: "source-menu-original-dismissal-ack")
      expectedClosures.append(closed)
      var acknowledgements = 0
      driver.close {
        acknowledgements += 1
        XCTAssertNil(harness.root.presentedViewController)
        XCTAssertNil(harness.presenter.presentedViewController)
        XCTAssertNil(menu.presentingViewController)
        XCTAssertNil(menu.viewIfLoaded?.window)
        XCTAssertFalse(menu.isBeingDismissed)
        XCTAssertEqual(presentations, 1)
        XCTAssertTrue(harness.presenter.presentationStartedController === menu)
        closed.fulfill()
      }
      XCTAssertEqual(acknowledgements, 0, "close 必须加入原菜单消失转场，不能再 dismiss 后提前确认")
      await fulfillment(of: expectedClosures, timeout: 5)
      XCTAssertEqual(acknowledgements, 1)
      XCTAssertEqual(outcomes, 0)
      XCTAssertEqual(presentations, 1)
    }
  }

  /// 正常菜单选择同样等待第一段真实消失，再呈现文档 picker，避免修复把来源动作丢掉。
  @MainActor
  func testMenuDocumentSourcePresentsAfterActualMenuDismissal() async throws {
    let harness = try HTMLFileDriverWindow()
    let driver = PluginHTMLFilePanelDriver(presentationSource: { harness.presenter })
    defer {
      driver.close {}
      harness.dispose()
    }
    let menuPresented = expectation(description: "normal-source-menu-presented")
    let pickerPresented = expectation(description: "document-source-picker-presented")
    var menu: UIAlertController?
    var picker: UIDocumentPickerViewController?
    harness.presenter.onPresentationCompleted = { controller in
      if let source = controller as? UIAlertController {
        menu = source
        menuPresented.fulfill()
      } else if let selected = controller as? UIDocumentPickerViewController {
        picker = selected
        XCTAssertNil(menu?.presentingViewController)
        XCTAssertNil(menu?.viewIfLoaded?.window)
        XCTAssertEqual(menu?.isBeingDismissed, false)
        pickerPresented.fulfill()
      } else {
        XCTFail("来源菜单必须只衔接所选择的文档 picker")
      }
    }
    let context = try PluginHTMLFileInputContext(
      payload: [
        "accept": "image/*", "capture": NSNull(), "multiple": false, "directory": false,
      ], nonce: "normal-document-source")
    var outcomes = 0
    driver.present(context) { _ in outcomes += 1 }
    await fulfillment(of: [menuPresented], timeout: 5)
    driver.selectSource(.documents)
    await fulfillment(of: [pickerPresented], timeout: 5)
    XCTAssertNotNil(picker)
    XCTAssertTrue(harness.root.presentedViewController === picker)
    let closed = expectation(description: "document-source-picker-close-ack")
    driver.close {
      XCTAssertNil(harness.root.presentedViewController)
      XCTAssertNil(picker?.presentingViewController)
      XCTAssertNil(picker?.viewIfLoaded?.window)
      closed.fulfill()
    }
    await fulfillment(of: [closed], timeout: 5)
    XCTAssertEqual(outcomes, 0)
  }

  /// 祖先已有 modal 时拒绝从子控制器另开文档 picker，清理不得关闭不属于 driver 的 modal。
  @MainActor
  func testAncestorModalRejectsDocumentPickerWithoutDismissingOwner() async throws {
    let harness = try HTMLFileDriverWindow(nestedPresenter: true)
    let driver = PluginHTMLFilePanelDriver(presentationSource: { harness.presenter })
    defer {
      driver.close {}
      harness.dispose()
    }
    let blocker = UIViewController()
    // overFullScreen 保留底层 child 的 window，避免仅靠 view.window 检查误判为已覆盖祖先。
    blocker.modalPresentationStyle = .overFullScreen
    let blockedPresentation = expectation(description: "ancestor-modal-actually-presented")
    harness.root.present(blocker, animated: false) { blockedPresentation.fulfill() }
    await fulfillment(of: [blockedPresentation], timeout: 5)
    XCTAssertTrue(harness.root.presentedViewController === blocker)
    XCTAssertTrue(harness.presenter.parent === harness.root)
    XCTAssertTrue(harness.presenter.viewIfLoaded?.window === harness.window)
    // UIKit 的 presentedViewController 也可返回最近祖先的 modal，不能假设 child 此时为 nil。
    XCTAssertTrue(harness.presenter.presentedViewController === blocker)

    let context = try PluginHTMLFileInputContext(
      payload: [
        "accept": ".txt", "capture": NSNull(), "multiple": false, "directory": false,
      ], nonce: "ancestor-blocked-document-picker")
    let failed = expectation(description: "ancestor-modal-rejects-driver-presentation")
    var outcomes = 0
    driver.present(context) { outcome in
      outcomes += 1
      guard case .failed(let error) = outcome else {
        XCTFail("祖先 modal 阻塞必须明确失败，不能伪装为用户取消")
        failed.fulfill()
        return
      }
      XCTAssertEqual(error as? PluginHTMLFileURLStore.Failure, .missingRepresentation)
      failed.fulfill()
    }
    await fulfillment(of: [failed], timeout: 5)
    XCTAssertEqual(outcomes, 1)
    XCTAssertTrue(harness.root.presentedViewController === blocker)
    XCTAssertTrue(harness.presenter.presentedViewController === blocker)

    let closed = expectation(description: "blocked-driver-close-preserves-ancestor-modal")
    driver.close {
      XCTAssertTrue(harness.root.presentedViewController === blocker)
      XCTAssertTrue(blocker.presentingViewController === harness.root)
      closed.fulfill()
    }
    await fulfillment(of: [closed], timeout: 5)
    let ownerClosed = expectation(description: "test-owned-ancestor-modal-dismissed")
    blocker.dismiss(animated: false) { ownerClosed.fulfill() }
    await fulfillment(of: [ownerClosed], timeout: 5)
    XCTAssertNil(harness.root.presentedViewController)
  }

  /// 真 driver 在 Task 尚未开始时清理不会再申请权限，麦克风已开始时则等待实际返回。
  @MainActor
  func testCameraPermissionCleanupWaitsForActualMicrophoneReturn() async throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let presenter = UIViewController()
    window.rootViewController = presenter
    window.isHidden = false
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    let context = try PluginHTMLFileInputContext(
      payload: [
        "accept": "video/*", "capture": "environment", "multiple": false, "directory": false,
      ], nonce: "permissions")
    var cameraCalls = 0
    var microphoneCalls = 0
    let beforeStartClosed = expectation(description: "cancelled-before-system-prompt")
    let cancelled = PluginHTMLFilePanelDriver(
      cameraAccess: .init(
        available: { true }, mediaTypes: { [UTType.movie.identifier] },
        authorizeCamera: {
          cameraCalls += 1
          return true
        },
        authorizeMicrophone: {
          microphoneCalls += 1
          return true
        }
      ), presentationSource: { presenter })
    cancelled.present(context) { _ in XCTFail("取消的请求不能回传选择结果") }
    cancelled.close { beforeStartClosed.fulfill() }
    await fulfillment(of: [beforeStartClosed], timeout: 2)
    XCTAssertEqual(cameraCalls, 0)
    XCTAssertEqual(microphoneCalls, 0)

    let microphoneStarted = expectation(description: "actual-driver-microphone-boundary")
    var microphone: CheckedContinuation<Bool, Never>?
    var closed = false
    var outcomes = 0
    let active = PluginHTMLFilePanelDriver(
      cameraAccess: .init(
        available: { true }, mediaTypes: { [UTType.movie.identifier] },
        authorizeCamera: {
          cameraCalls += 1
          return true
        },
        authorizeMicrophone: {
          microphoneCalls += 1
          return await withCheckedContinuation { continuation in
            microphone = continuation
            microphoneStarted.fulfill()
          }
        }
      ), presentationSource: { presenter })
    active.present(context) { _ in outcomes += 1 }
    await fulfillment(of: [microphoneStarted], timeout: 2)
    active.close { closed = true }
    XCTAssertFalse(closed)
    microphone?.resume(returning: true)
    microphone = nil
    for _ in 0..<100 { await Task.yield() }
    XCTAssertTrue(closed)
    XCTAssertEqual(outcomes, 0)
    XCTAssertEqual(cameraCalls, 1)
    XCTAssertEqual(microphoneCalls, 1)
    XCTAssertNil(presenter.presentedViewController)

    let denied = PluginHTMLFilePanelDriver(
      cameraAccess: .init(
        available: { true }, mediaTypes: { [UTType.movie.identifier] },
        authorizeCamera: { true }, authorizeMicrophone: { false }
      ), presentationSource: { presenter })
    let failure = expectation(description: "microphone-denied-is-failure")
    denied.present(context) { outcome in
      guard case .failed(let error) = outcome else {
        XCTFail("拒绝权限不能伪装为取消")
        return
      }
      XCTAssertEqual(error as? PluginHTMLFileURLStore.Failure, .permissionDenied)
      failure.fulfill()
    }
    await fulfillment(of: [failure], timeout: 2)
    denied.close {}
  }

  /// 内部元数据必须保留 JSON 布尔类型，数值 0/1 不能伪装开关。
  func testContextRejectsNumericBooleans() throws {
    let valid: [String: Any] = [
      "accept": " .PdF, image/png ", "capture": NSNull(), "multiple": true, "directory": false,
    ]
    XCTAssertEqual(
      try PluginHTMLFileInputContext(payload: valid, nonce: "owner").accept, " .PdF, image/png ")
    for name in ["multiple", "directory"] {
      var malformed = valid
      malformed[name] = 1
      XCTAssertThrowsError(try PluginHTMLFileInputContext(payload: malformed, nonce: "owner"))
    }
  }

  /// 文档过滤保留精确 MIME/扩展组合，未知提示不吞掉原来可浏览的文件。
  func testAcceptAndDirectoryOptionsPreserveHints() throws {
    /// 以真实 JSON 字段构造选项，避免绕过上下文校验。
    func options(_ accept: String, directory: Bool = false) throws -> PluginHTMLFilePanelOptions {
      PluginHTMLFilePanelOptions(
        context: try .init(
          payload: [
            "accept": accept, "capture": "environment", "multiple": true, "directory": directory,
          ], nonce: "owner"))
    }
    let exact = try options(".pdf,image/png")
    XCTAssertEqual(exact.contentTypes, [.pdf, .png])
    XCTAssertTrue(exact.allowsImages)
    XCTAssertFalse(exact.allowsMovies)
    XCTAssertEqual(exact.context.capture, "environment")
    XCTAssertTrue(exact.context.multiple)
    let wildcard = try options("video/*")
    XCTAssertEqual(wildcard.contentTypes, [.movie])
    XCTAssertFalse(wildcard.allowsImages)
    XCTAssertTrue(wildcard.allowsMovies)
    let unknown = try options("malformed")
    XCTAssertEqual(unknown.contentTypes, [.item])
    XCTAssertTrue(unknown.hasUnknownAccept)
    XCTAssertEqual(try options(".txt", directory: true).contentTypes, [.folder])
  }

  /// 超过桥上限的 MOV 与零字节保留实际磁盘内容，文档 URL 不改写。
  func testProviderCopyPreservesLargeMOVAndZeroBytes() throws {
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let directory = caches.appendingPathComponent("MoviePilotHTMLDriverTests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PluginHTMLFileURLStore(root: directory.appendingPathComponent("owned"))
    let movie = directory.appendingPathComponent("真实 录像.MOV")
    let zero = directory.appendingPathComponent("零字节.txt")
    let count = 16 * 1024 * 1024 + 17
    var data = Data(repeating: 0x35, count: count)
    data[0] = 0xA5
    data[count - 1] = 0xFF
    try data.write(to: movie)
    try Data().write(to: zero)
    let copy = try store.copyProviderFile(movie)
    XCTAssertEqual(copy.lastPathComponent, movie.lastPathComponent)
    XCTAssertEqual(copy.pathExtension, "MOV")
    XCTAssertEqual(try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize, count)
    let input = try FileHandle(forReadingFrom: copy)
    defer { try? input.close() }
    XCTAssertEqual(try input.read(upToCount: 1), Data([0xA5]))
    try input.seek(toOffset: UInt64(count - 1))
    XCTAssertEqual(try input.read(upToCount: 1), Data([0xFF]))
    let emptyCopy = try store.copyProviderFile(zero)
    XCTAssertEqual(try emptyCopy.resourceValues(forKeys: [.fileSizeKey]).fileSize, 0)
    XCTAssertEqual(try store.retainDocument(movie), movie)
    try FileManager.default.removeItem(at: movie)
    XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
  }
}

/// 独占前台 scene 的任务窗口；结束时恢复原 key window，不修改 App 实例或权限。
@MainActor
private final class HTMLFileDriverWindow {
  let window: UIWindow
  let root: HTMLFileDriverPresentationObserver
  let presenter: HTMLFileDriverPresentationObserver
  private let previousKeyWindow: UIWindow?

  /// 可选子控制器让祖先阻塞测试保持真实 UIKit containment 与可见 view/window。
  init(nestedPresenter: Bool = false) throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first {
        $0.activationState == .foregroundActive
      })
    previousKeyWindow = scene.windows.first { $0.isKeyWindow }
    window = UIWindow(windowScene: scene)
    root = HTMLFileDriverPresentationObserver()
    presenter = nestedPresenter ? HTMLFileDriverPresentationObserver() : root
    window.rootViewController = root
    window.windowLevel = .alert + 1
    if nestedPresenter {
      root.addChild(presenter)
      presenter.view.frame = root.view.bounds
      presenter.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      root.view.addSubview(presenter.view)
      presenter.didMove(toParent: root)
    }
    window.makeKeyAndVisible()
    root.view.layoutIfNeeded()
  }

  /// 仅清理本任务窗口；正常测试在调用前已经等待各自真实 dismissal ACK。
  func dispose() {
    presenter.onPresentationCompleted = nil
    root.onPresentationCompleted = nil
    root.dismiss(animated: false)
    window.isHidden = true
    window.rootViewController = nil
    if let previousKeyWindow, !previousKeyWindow.isHidden { previousKeyWindow.makeKey() }
  }
}

/// 仅记录真实 UIKit present 的原控制器及 completion，保留动画和系统展示过程。
@MainActor
private final class HTMLFileDriverPresentationObserver: UIViewController {
  private(set) var presentationStartedController: UIViewController?
  var onPresentationCompleted: ((UIViewController) -> Void)?

  /// 先保留原控制器引用，再透传到 super；completion 只记录实际展示完成，不伪造 delegate。
  override func present(
    _ viewControllerToPresent: UIViewController, animated flag: Bool,
    completion: (() -> Void)? = nil
  ) {
    presentationStartedController = viewControllerToPresent
    super.present(viewControllerToPresent, animated: flag) { [weak self] in
      completion?()
      self?.onPresentationCompleted?(viewControllerToPresent)
    }
  }
}
