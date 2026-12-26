import Foundation
import MoviePilotCore
import UIKit
import XCTest

@testable import MoviePilot

/// 真实 UIKit 扫码界面与正式 serial driver 的关闭回归，只替换 AV 硬件边界。
@MainActor
final class PluginScanPresentationTests: XCTestCase {
  /// present 返回后立即关闭仍等待呈现完成，两次 close 都收到物理关闭确认且不造取消结果。
  func testImmediateCloseWaitsForActualPresentationAndAcknowledgesEveryCaller() async throws {
    let backend = ScanPresentationCaptureProbe()
    let driver = PluginScanCameraDriver(backend: backend)
    let harness = try ScanPresentationWindow()
    var outcomes: [PluginDeviceScanOutcome] = []
    let controller = PluginScanViewController(
      token: UUID(), prompt: "扫码关闭回归", driver: driver,
      onOutcome: { outcomes.append($0) })
    registerCleanup(controller: controller, backend: backend, harness: harness)
    try controller.present(from: harness.presenter)
    let first = expectation(description: "immediate-scanner-close-first-caller")
    let second = expectation(description: "immediate-scanner-close-second-caller")
    var acknowledgements: [Int] = []
    controller.close {
      acknowledgements.append(1)
      XCTAssertEqual(harness.presenter.completedPresentations, 1)
      self.assertPhysicallyClosed(controller, harness: harness)
      XCTAssertEqual(backend.operations.suffix(2), ["stop", "teardown"])
      first.fulfill()
    }
    controller.close {
      acknowledgements.append(2)
      self.assertPhysicallyClosed(controller, harness: harness)
      second.fulfill()
    }
    XCTAssertTrue(acknowledgements.isEmpty)
    await fulfillment(of: [first, second], timeout: 5)
    XCTAssertEqual(acknowledgements, [1, 2])
    XCTAssertEqual(backend.operations.filter { $0 == "stop" }.count, 1)
    XCTAssertEqual(backend.operations.filter { $0 == "teardown" }.count, 1)
    XCTAssertTrue(outcomes.isEmpty)

    // 已物理关闭的控制器也必须回应后来的清理调用，不能静默丢掉 completion。
    controller.close { acknowledgements.append(3) }
    XCTAssertEqual(acknowledgements, [1, 2, 3])
    XCTAssertTrue(outcomes.isEmpty)
  }

  /// 界面已经呈现时必须先等真实 serial stop 返回，不能提前拆 UI 或回复任一 close 调用。
  func testPresentedScannerKeepsUIUntilSerialStopAcknowledges() async throws {
    let started = expectation(description: "serial-backend-started")
    let stopBegan = expectation(description: "serial-backend-stop-entered")
    let backend = ScanPresentationCaptureProbe(
      holdStop: true, onStart: { started.fulfill() }, onStopBegan: { stopBegan.fulfill() })
    let driver = PluginScanCameraDriver(backend: backend)
    let harness = try ScanPresentationWindow()
    let presented = expectation(description: "actual-scanner-presented-before-close")
    harness.presenter.onPresentationCompleted = { presented.fulfill() }
    var outcomes: [PluginDeviceScanOutcome] = []
    let controller = PluginScanViewController(
      token: UUID(), prompt: "等待采集停止", driver: driver,
      onOutcome: { outcomes.append($0) })
    registerCleanup(controller: controller, backend: backend, harness: harness)
    try controller.present(from: harness.presenter)
    await fulfillment(of: [presented, started], timeout: 5)
    XCTAssertTrue(controller.presentingViewController === harness.presenter)
    XCTAssertTrue(controller.viewIfLoaded?.window === harness.window)
    let first = expectation(description: "serial-stopped-close-first-caller")
    let second = expectation(description: "serial-stopped-close-second-caller")
    var acknowledgements: [Int] = []
    controller.close {
      acknowledgements.append(1)
      self.assertPhysicallyClosed(controller, harness: harness)
      XCTAssertEqual(backend.operations, ["configure", "start", "stop-began", "stop", "teardown"])
      first.fulfill()
    }
    await fulfillment(of: [stopBegan], timeout: 5)
    controller.close {
      acknowledgements.append(2)
      self.assertPhysicallyClosed(controller, harness: harness)
      second.fulfill()
    }
    XCTAssertTrue(acknowledgements.isEmpty)
    XCTAssertTrue(controller.presentingViewController === harness.presenter)
    XCTAssertTrue(controller.viewIfLoaded?.window === harness.window)
    XCTAssertEqual(backend.operations, ["configure", "start", "stop-began"])
    backend.releaseStop()
    await fulfillment(of: [first, second], timeout: 5)
    XCTAssertEqual(acknowledgements, [1, 2])
    XCTAssertTrue(outcomes.isEmpty)
  }

  /// 抛错或断言失败也先解开硬件等待，再等待正式 close 与物理窗口拆除，禁止重复 dismiss。
  private func registerCleanup(
    controller: PluginScanViewController, backend: ScanPresentationCaptureProbe,
    harness: ScanPresentationWindow, file: StaticString = #filePath, line: UInt = #line
  ) {
    harness.retainForCleanup(controller)
    addTeardownBlock {
      try await harness.dispose(backend: backend, file: file, line: line)
    }
  }

  /// ACK 时检查真实 UIKit 关联与窗口已拆除，而非仅记录调用过 dismiss。
  private func assertPhysicallyClosed(
    _ controller: PluginScanViewController, harness: ScanPresentationWindow,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertNil(harness.presenter.presentedViewController, file: file, line: line)
    XCTAssertNil(controller.presentingViewController, file: file, line: line)
    XCTAssertNil(controller.viewIfLoaded?.window, file: file, line: line)
    XCTAssertFalse(controller.isBeingPresented, file: file, line: line)
    XCTAssertFalse(controller.isBeingDismissed, file: file, line: line)
  }
}

/// 独立前台窗口保留原 key window，真实呈现扫码器但不申请相机权限或改用户会话。
@MainActor
private final class ScanPresentationWindow {
  let window: UIWindow
  let presenter: ScanPresentationObserver
  private weak var previousKeyWindow: UIWindow?
  private var ownedController: PluginScanViewController?

  /// 只借用已有前台 scene，所有 UI 都由 UIKit 的正式 present/dismiss 执行。
  init() throws {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first {
        $0.activationState == .foregroundActive
      })
    previousKeyWindow = scene.windows.first { $0.isKeyWindow }
    window = UIWindow(windowScene: scene)
    presenter = ScanPresentationObserver()
    window.rootViewController = presenter
    window.windowLevel = .alert + 1
    window.makeKeyAndVisible()
    presenter.view.layoutIfNeeded()
  }

  /// 控制器只保留在主执行器窗口内，Sendable teardown 不直接捕获 UIKit 控制器。
  func retainForCleanup(_ controller: PluginScanViewController) {
    precondition(ownedController == nil || ownedController === controller)
    ownedController = controller
  }

  /// 只在捕获停止、正式关闭 ACK 与实际 UIKit 关联全部结束后隐藏独占窗口，超时不强制解锁。
  func dispose(
    backend: ScanPresentationCaptureProbe,
    file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    backend.releaseStop()
    let controller = try XCTUnwrap(ownedController, file: file, line: line)
    presenter.onPresentationCompleted = nil
    var acknowledged = false
    controller.close { acknowledged = true }
    let failureDeadline = Date().addingTimeInterval(10)
    var reportedFailure = false
    while true {
      if acknowledged, presenter.allPresentationsClosed,
        controller.presentingViewController == nil, controller.viewIfLoaded?.window == nil,
        !controller.isBeingPresented, !controller.isBeingDismissed
      {
        break
      }
      if !reportedFailure, Date() >= failureDeadline {
        XCTFail(
          "扫码测试的正式关闭或真实 UIKit 转场未结束；继续等待物理关闭，不把残留状态带入下一用例",
          file: file, line: line)
        reportedFailure = true
      }
      // 超时只记录证据，整个 runner 的时间上限负责最终报告，不额外 dismiss 或伪造 ACK。
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    window.isHidden = true
    window.rootViewController = nil
    ownedController = nil
    if let previousKeyWindow, !previousKeyWindow.isHidden { previousKeyWindow.makeKey() }
  }
}

/// 只记录实际 UIKit 呈现 completion 到达，不替换动画或提前回调生产控制器。
@MainActor
private final class ScanPresentationObserver: UIViewController {
  private(set) var completedPresentations = 0
  var onPresentationCompleted: (() -> Void)?
  private var pendingPresentations = 0
  private var ownedPresentations: [UIViewController] = []

  /// 仅有 present 的调用记录不足以判断结束，真实 completion 与所有 UIKit 拆除条件须同时满足。
  var allPresentationsClosed: Bool {
    pendingPresentations == 0 && presentedViewController == nil
      && ownedPresentations.allSatisfy { controller in
        controller.presentingViewController == nil && controller.viewIfLoaded?.window == nil
          && !controller.isBeingPresented && !controller.isBeingDismissed
      }
  }

  /// super 的真实 completion 到达后才记录，随后透传原回调让控制器推进关闭状态机。
  override func present(
    _ viewControllerToPresent: UIViewController, animated flag: Bool,
    completion: (() -> Void)? = nil
  ) {
    ownedPresentations.append(viewControllerToPresent)
    pendingPresentations += 1
    super.present(viewControllerToPresent, animated: flag) { [weak self] in
      self?.completedPresentations += 1
      self?.pendingPresentations -= 1
      self?.onPresentationCompleted?()
      completion?()
    }
  }
}

/// 可阻塞 stop 的 AV 边界；配置、启动、停止和拆除仍全部运行在正式 driver 的串行队列。
private final class ScanPresentationCaptureProbe: PluginScanCaptureBackend, @unchecked Sendable {
  private let lock = NSLock()
  private let stopGate = DispatchSemaphore(value: 0)
  private let holdStop: Bool
  private let onStart: @Sendable () -> Void
  private let onStopBegan: @Sendable () -> Void
  private var queue: DispatchQueue?
  private var stored: [String] = []
  private var stopReleased = false

  /// 仅可控系统 stop 返回时机，不模拟控制器的呈现、关闭或结果状态机。
  init(
    holdStop: Bool = false, onStart: @escaping @Sendable () -> Void = {},
    onStopBegan: @escaping @Sendable () -> Void = {}
  ) {
    self.holdStop = holdStop
    self.onStart = onStart
    self.onStopBegan = onStopBegan
  }

  /// 主线程只读锁保护的操作快照，不能直接访问相机串行队列的可变数组。
  var operations: [String] {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  /// 正式 driver 负责队列隔离，硬件替身不申请权限、创建相机或产生伪造识别结果。
  func configure(
    queue: DispatchQueue, event: @escaping @Sendable (PluginScanCaptureEvent) -> Void
  ) throws -> [PluginDeviceScanFormat] {
    self.queue = queue
    record("configure")
    return [.qr]
  }

  /// 无 session 预览仍走正式 attach/start 握手，不能用黑屏当成实际相机验收。
  var previewSource: PluginScanPreviewSource { PluginScanPreviewSource(session: nil) }

  /// 实际 serial driver 在 ready 后调用，测试用此边界确认捕获已启动。
  func start() throws {
    record("start")
    onStart()
  }

  /// 等待仅发生在相机私有队列，用真实 driver 的 stop 返回决定 UI 是否可关闭。
  func stop() {
    record("stop-began")
    onStopBegan()
    if holdStop { stopGate.wait() }
    record("stop")
  }

  /// stop 后的拆除顺序由正式 driver 决定，本替身只记录事实。
  func teardown() { record("teardown") }

  /// 失败清理可重复调用，不因测试断言失败留下被阻塞的相机队列。
  func releaseStop() {
    lock.lock()
    let shouldRelease = !stopReleased
    stopReleased = true
    lock.unlock()
    if shouldRelease { stopGate.signal() }
  }

  /// 每个硬件方法都验证由同一 serial queue 调用，再写入独立快照。
  private func record(_ operation: String) {
    if let queue { dispatchPrecondition(condition: .onQueue(queue)) }
    lock.lock()
    stored.append(operation)
    lock.unlock()
  }
}
