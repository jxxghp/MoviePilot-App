import Foundation
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import MoviePilot

/// 原生 URL 保真与真实文档控制器生命周期回归，不启动相机或伪造文件选择结果。
final class PluginHTMLFileDriverTests: XCTestCase {
  /// 新增真实系统窗口用例统一等待正式 driver 关闭，失败清理也不另发第二次 dismissal。
  @MainActor
  private func registerCleanup(
    _ harness: HTMLFileDriverWindow, driver: PluginHTMLFilePanelDriver
  ) {
    harness.ownedDriver = driver
    addTeardownBlock { @MainActor [harness] in
      await harness.closeDriverAndDispose()
    }
  }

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

  /// 音频通配符与无相机 capture 实际呈现媒体菜单，再经正式来源分派进入视频相册。
  @MainActor
  func testAudioWildcardPresentsActualFilteredLibraryAndCloses() async throws {
    let cases: [(String, String?, Bool, PHPickerFilter)] = [
      ("audio/*", nil, false, .videos),
      ("audio/*", "USER", true, .videos),
      ("image/*,audio/*", nil, true, .any(of: [.images, .videos])),
    ]
    for (accept, capture, multiple, expectedFilter) in cases {
      let harness = try HTMLFileDriverWindow()
      let driver = PluginHTMLFilePanelDriver(
        cameraAccess: .init(
          available: { false }, mediaTypes: { [] },
          authorizeCamera: {
            XCTFail("无相机 fallback 不应申请权限")
            return false
          },
          authorizeMicrophone: {
            XCTFail("无相机 fallback 不应申请麦克风")
            return false
          }
        ), presentationSource: { harness.presenter })
      registerCleanup(harness, driver: driver)
      let menuPresented = expectation(description: "audio-source-menu-presented")
      let libraryPresented = expectation(description: "audio-real-library-presented")
      var menu: UIAlertController?
      var library: PHPickerViewController?
      harness.presenter.onPresentationCompleted = { controller in
        if let source = controller as? UIAlertController {
          menu = source
          menuPresented.fulfill()
        } else if let picker = controller as? PHPickerViewController {
          library = picker
          XCTAssertNil(menu?.presentingViewController)
          XCTAssertNil(menu?.viewIfLoaded?.window)
          libraryPresented.fulfill()
        } else {
          XCTFail("音频通配符来源必须进入真实媒体相册")
        }
      }
      let context = try PluginHTMLFileInputContext(
        payload: [
          "accept": accept, "capture": capture.map { $0 as Any } ?? NSNull(),
          "multiple": multiple, "directory": false,
        ], nonce: UUID().uuidString)
      var outcomes = 0
      driver.present(context) { _ in outcomes += 1 }
      await fulfillment(of: [menuPresented], timeout: 5)
      XCTAssertEqual(menu?.actions.count, 3, "实际不可用的相机不能出现在来源菜单")
      // 注入与 UIAlertAction 相同的正式入口，只证明真实 UIKit 转场，不声称用户已点击菜单。
      driver.selectSource(.library)
      await fulfillment(of: [libraryPresented], timeout: 5)
      let picker = try XCTUnwrap(library)
      XCTAssertTrue(harness.root.presentedViewController === picker)
      XCTAssertEqual(picker.configuration.filter, expectedFilter)
      XCTAssertEqual(picker.configuration.selectionLimit, multiple ? 0 : 1)
      XCTAssertEqual(picker.configuration.selection, .ordered)
      XCTAssertEqual(picker.configuration.preferredAssetRepresentationMode, .current)
      let closed = expectation(description: "audio-real-library-close-ack")
      driver.close {
        XCTAssertNil(picker.presentingViewController)
        XCTAssertNil(picker.viewIfLoaded?.window)
        XCTAssertNil(harness.root.presentedViewController)
        closed.fulfill()
      }
      await fulfillment(of: [closed], timeout: 5)
      XCTAssertEqual(outcomes, 0)
      await harness.closeDriverAndDispose()
    }
  }

  /// 精确音频不带 capture 或没有相机时直接走真实文档 picker，目录始终优先于 capture。
  @MainActor
  func testExactAudioAndDirectoryPresentActualDocumentPicker() async throws {
    let cases: [(String, String?, Bool)] = [
      ("audio/mpeg", nil, false), (".mp3", nil, false),
      (".mp3", "USER", false), ("audio/*", "USER", true),
    ]
    for (accept, capture, directory) in cases {
      let harness = try HTMLFileDriverWindow()
      var availabilityChecks = 0
      let driver = PluginHTMLFilePanelDriver(
        cameraAccess: .init(
          available: {
            availabilityChecks += 1
            return directory
          }, mediaTypes: { [] },
          authorizeCamera: {
            XCTFail("文档/目录分支不能申请相机权限")
            return false
          },
          authorizeMicrophone: {
            XCTFail("文档/目录分支不能申请麦克风权限")
            return false
          }
        ), presentationSource: { harness.presenter })
      registerCleanup(harness, driver: driver)
      let presented = expectation(description: "exact-audio-or-directory-document-picker")
      var picker: UIDocumentPickerViewController?
      harness.presenter.onPresentationCompleted = { controller in
        picker = controller as? UIDocumentPickerViewController
        XCTAssertNotNil(picker)
        presented.fulfill()
      }
      let context = try PluginHTMLFileInputContext(
        payload: [
          "accept": accept, "capture": capture.map { $0 as Any } ?? NSNull(),
          "multiple": true, "directory": directory,
        ], nonce: UUID().uuidString)
      driver.present(context) { _ in XCTFail("未选择文件不能产生结果") }
      await fulfillment(of: [presented], timeout: 5)
      XCTAssertTrue(try XCTUnwrap(picker).allowsMultipleSelection)
      XCTAssertEqual(availabilityChecks, capture != nil && !directory ? 1 : 0)
      await harness.closeDriverAndDispose()
    }
  }

  /// capture 的精确音频/非媒体无交集回退必须真正走授权边界，拒绝时不能呈现模拟相机。
  @MainActor
  func testAudioAndNonmediaCapturePermissionDenialUsesCameraFallback() async throws {
    for accept in ["audio/*", "audio/mpeg", ".mp3", ".pdf"] {
      for cameraAllowed in [false, true] {
        let harness = try HTMLFileDriverWindow()
        var cameraCalls = 0
        var microphoneCalls = 0
        let driver = PluginHTMLFilePanelDriver(
          cameraAccess: .init(
            available: { true },
            mediaTypes: { [UTType.image.identifier, UTType.movie.identifier] },
            authorizeCamera: {
              cameraCalls += 1
              return cameraAllowed
            },
            authorizeMicrophone: {
              microphoneCalls += 1
              return false
            }
          ), presentationSource: { harness.presenter })
        registerCleanup(harness, driver: driver)
        let context = try PluginHTMLFileInputContext(
          payload: [
            "accept": accept, "capture": "", "multiple": false, "directory": false,
          ], nonce: UUID().uuidString)
        let denied = expectation(description: "capture-fallback-permission-denied")
        var outcomes = 0
        driver.present(context) { outcome in
          outcomes += 1
          guard case .failed(let error) = outcome else {
            XCTFail("实际拒绝授权必须报失败，不能变文档选择或用户取消")
            denied.fulfill()
            return
          }
          XCTAssertEqual(error as? PluginHTMLFileURLStore.Failure, .permissionDenied)
          denied.fulfill()
        }
        await fulfillment(of: [denied], timeout: 5)
        XCTAssertEqual(cameraCalls, 1)
        XCTAssertEqual(microphoneCalls, cameraAllowed ? 1 : 0)
        XCTAssertEqual(outcomes, 1)
        XCTAssertNil(harness.presenter.presentationStartedController)
        XCTAssertNil(harness.root.presentedViewController)
        await harness.closeDriverAndDispose()
      }
    }
  }

  /// 原生授权等待仍占有旧请求；撤销后的迟到 camera/mic 同意只完成关闭而不呈现相机。
  @MainActor
  func testAudioCaptureLatePermissionAfterRevocationAcknowledgesExactlyOnce() async throws {
    for waitingForCamera in [true, false] {
      let harness = try HTMLFileDriverWindow()
      let permission = HTMLFilePermissionGate()
      let started = expectation(description: "audio-capture-permission-started")
      var cameraCalls = 0
      var microphoneCalls = 0
      let driver = PluginHTMLFilePanelDriver(
        cameraAccess: .init(
          available: { true },
          mediaTypes: { [UTType.image.identifier, UTType.movie.identifier] },
          authorizeCamera: {
            cameraCalls += 1
            return waitingForCamera ? await permission.wait { started.fulfill() } : true
          },
          authorizeMicrophone: {
            microphoneCalls += 1
            return await permission.wait { started.fulfill() }
          }
        ), presentationSource: { harness.presenter })
      harness.permissionCleanup = { permission.release(true) }
      registerCleanup(harness, driver: driver)
      let context = try PluginHTMLFileInputContext(
        payload: [
          "accept": waitingForCamera ? ".mp3" : "audio/*", "capture": "USER",
          "multiple": false, "directory": false,
        ], nonce: UUID().uuidString)
      var outcomes = 0
      driver.present(context) { _ in outcomes += 1 }
      await fulfillment(of: [started], timeout: 5)
      let closed = expectation(description: "audio-permission-real-return-close-acks")
      closed.expectedFulfillmentCount = 2
      var acknowledgements: [Int] = []
      driver.close {
        acknowledgements.append(1)
        closed.fulfill()
      }
      driver.close {
        acknowledgements.append(2)
        closed.fulfill()
      }
      XCTAssertTrue(acknowledgements.isEmpty, "权限尚未返回，重复 close 也不能提前确认")
      permission.release(true)
      await fulfillment(of: [closed], timeout: 5)
      XCTAssertEqual(acknowledgements, [1, 2])
      XCTAssertEqual(cameraCalls, 1)
      XCTAssertEqual(microphoneCalls, waitingForCamera ? 0 : 1)
      XCTAssertEqual(outcomes, 0)
      XCTAssertNil(harness.presenter.presentationStartedController)
      XCTAssertNil(harness.root.presentedViewController)
      await harness.closeDriverAndDispose()
    }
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
    let audioWildcard = try options("audio/*")
    XCTAssertEqual(audioWildcard.contentTypes, [.movie])
    XCTAssertFalse(audioWildcard.allowsImages)
    XCTAssertTrue(audioWildcard.allowsMovies)
    for accept in ["audio/mpeg", ".mp3"] {
      let exactAudio = try options(accept)
      XCTAssertEqual(exactAudio.contentTypes, [.mp3])
      XCTAssertFalse(exactAudio.allowsImages)
      XCTAssertFalse(exactAudio.allowsMovies)
    }
    XCTAssertEqual(try options("audio/*,.mp3,audio/*").contentTypes, [.movie, .mp3])
    let unknown = try options("malformed")
    XCTAssertEqual(unknown.contentTypes, [.item])
    XCTAssertTrue(unknown.hasUnknownAccept)
    XCTAssertEqual(try options(".txt", directory: true).contentTypes, [.folder])
    XCTAssertEqual(try options("audio/*", directory: true).contentTypes, [.folder])
  }

  /// 有效 capture 方向只按 ASCII user 归一化，原属性和精确文件类型仍无损保留。
  func testCaptureDirectionAndCameraTypesPreserveRawInputHints() throws {
    let available = [UTType.image.identifier, UTType.movie.identifier]
    let cases: [(String?, PluginHTMLFilePanelOptions.CaptureDirection?)] = [
      (nil, nil), ("user", .user), ("USER", .user), ("UsEr", .user),
      ("", .environment), ("unknown", .environment), (" user ", .environment),
      ("uſer", .environment),
    ]
    for (capture, direction) in cases {
      let context = try PluginHTMLFileInputContext(
        payload: [
          "accept": ".mp3", "capture": capture.map { $0 as Any } ?? NSNull(),
          "multiple": false, "directory": false,
        ], nonce: "raw-capture-direction")
      let options = PluginHTMLFilePanelOptions(context: context)
      XCTAssertEqual(options.context.capture, capture)
      XCTAssertEqual(options.captureDirection, direction)
      XCTAssertEqual(options.contentTypes, [.mp3])
      XCTAssertEqual(options.cameraMediaTypes(available: available), available)
      XCTAssertEqual(
        options.cameraDevice(frontAvailable: true, rearAvailable: true),
        direction == .user ? .front : .rear)
      XCTAssertEqual(options.cameraDevice(frontAvailable: true, rearAvailable: false), .front)
      XCTAssertEqual(options.cameraDevice(frontAvailable: false, rearAvailable: true), .rear)
      XCTAssertNil(options.cameraDevice(frontAvailable: false, rearAvailable: false))
    }
    for (accept, expected) in [
      ("audio/*", [UTType.movie.identifier]),
      ("image/*,audio/*", available), ("image/png", [UTType.image.identifier]),
      (".pdf", available),
    ] {
      let context = try PluginHTMLFileInputContext(
        payload: [
          "accept": accept, "capture": "", "multiple": false, "directory": false,
        ], nonce: "actual-camera-types")
      XCTAssertEqual(
        PluginHTMLFilePanelOptions(context: context).cameraMediaTypes(available: available),
        expected)
      XCTAssertEqual(
        PluginHTMLFilePanelOptions(context: context).cameraMediaTypes(available: []), [])
    }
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
  var ownedDriver: PluginHTMLFilePanelDriver?
  var permissionCleanup: (() -> Void)?
  private var disposed = false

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
    hideWindow()
  }

  /// 先归还注入的授权 callback，再等真实 driver ACK 和 UIKit 关联拆除，最后仅隐藏自有窗口。
  func closeDriverAndDispose() async {
    guard !disposed else { return }
    permissionCleanup?()
    permissionCleanup = nil
    if let ownedDriver {
      await withCheckedContinuation { continuation in
        ownedDriver.close { continuation.resume() }
      }
    }
    XCTAssertNil(root.presentedViewController)
    XCTAssertNil(presenter.presentedViewController)
    XCTAssertNil(presenter.presentationStartedController?.presentingViewController)
    XCTAssertNil(presenter.presentationStartedController?.viewIfLoaded?.window)
    ownedDriver = nil
    presenter.onPresentationCompleted = nil
    root.onPresentationCompleted = nil
    hideWindow()
  }

  /// 已完成物理清理后恢复原 key window；不再发起任何 dismissal 或强制解锁。
  private func hideWindow() {
    disposed = true
    window.isHidden = true
    window.rootViewController = nil
    if let previousKeyWindow, !previousKeyWindow.isHidden { previousKeyWindow.makeKey() }
  }
}

/// 只控制权限回调的时序，不假造 UIImagePicker 相机能力或系统授权弹窗。
@MainActor
private final class HTMLFilePermissionGate {
  private var continuation: CheckedContinuation<Bool, Never>?

  /// 保留真实 driver 正等待的授权边界，通知测试后必须由 release 明确返回。
  func wait(onStart: () -> Void) async -> Bool {
    await withCheckedContinuation { continuation in
      self.continuation = continuation
      onStart()
    }
  }

  /// 失败清理与正常回归共用同一次返回，重复调用不产生第二次授权结果。
  func release(_ granted: Bool) {
    let pending = continuation
    continuation = nil
    pending?.resume(returning: granted)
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
