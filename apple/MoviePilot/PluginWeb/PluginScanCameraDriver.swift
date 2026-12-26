@preconcurrency import AVFoundation
import Foundation
import MoviePilotCore
import UIKit

/// 相机原生事件仅复制值类型，AVMetadataObject 和 Notification 不跨执行器。
enum PluginScanCaptureEvent: Sendable {
  case completed(value: String, nativeFormat: String)
  case failed(PluginDeviceScanFailure)
  case interrupted
}

/// 仅在配置完成至开始采集的握手阶段连接预览；裸 session 不公开给控制器。
/// session 只在相机串行队列修改；主线程 attach/detach 与该队列通过确认回调互斥。
final class PluginScanPreviewSource: @unchecked Sendable {
  private let session: AVCaptureSession?

  /// 测试可使用无 session 预览，生产始终绑定正式捕获会话。
  init(session: AVCaptureSession?) { self.session = session }

  /// 配置事务已提交且 driver 尚未开始采集时连接主线程 layer。
  @MainActor func attach(to layer: AVCaptureVideoPreviewLayer) { layer.session = session }
}

/// 系统调用边界在正式串行 driver 内执行，测试只替换硬件而不替换时序。
protocol PluginScanCaptureBackend: AnyObject {
  /// 原子配置输入、输出、格式交集以及事件观察者。
  func configure(
    queue: DispatchQueue, event: @escaping @Sendable (PluginScanCaptureEvent) -> Void
  ) throws -> [PluginDeviceScanFormat]
  /// 配置提交后提供预览连接来源。
  var previewSource: PluginScanPreviewSource { get }
  /// 同步启动并验证采集状态，失败保留为明确错误。
  func start() throws
  /// 同步停止，返回时相机采集已结束。
  func stop()
  /// 撤销 delegate 和观察者并拆除输入输出。
  func teardown()
}

/// Swift6 的队列隔离适配器：所有可变状态均仅在同一私有 serial queue 访问。
/// unchecked 仅用于封装不具 Sendable 声明的 AVFoundation，禁止外部直接操作 backend。
final class PluginScanCameraDriver: @unchecked Sendable {
  private let queue: DispatchQueue
  private let backend: any PluginScanCaptureBackend
  private var closed = false
  private var prepared = false
  private var completed = false
  private var callback: (@Sendable (PluginDeviceScanOutcome) -> Void)?

  /// 正式与测试使用同一调度器，后者可注入可控 AV 边界。
  init(
    backend: any PluginScanCaptureBackend = PluginAVCaptureScanBackend(),
    queue: DispatchQueue = DispatchQueue(label: "org.moviepilot.plugin.scan", qos: .userInitiated)
  ) {
    self.backend = backend
    self.queue = queue
  }

  /// 配置与关闭严格串行，UI 收到 ready 后须先连接预览再调用 start。
  func prepare(
    ready:
      @escaping @MainActor @Sendable (PluginScanPreviewSource, [PluginDeviceScanFormat]) -> Void,
    event: @escaping @Sendable (PluginDeviceScanOutcome) -> Void
  ) {
    queue.async { [self] in
      guard !closed, !prepared else { return }
      callback = event
      do {
        let formats = try backend.configure(queue: queue) { [weak self] event in
          self?.enqueue(event)
        }
        prepared = true
        let source = backend.previewSource
        Task { @MainActor in ready(source, formats) }
      } catch { emit(.failure(Self.failure(error))) }
    }
  }

  /// 预览已连接后在同一队列启动，不在 MainActor 执行阻塞系统调用。
  func start() {
    queue.async { [self] in
      guard prepared, !closed, !completed else { return }
      do { try backend.start() } catch { emit(.failure(Self.failure(error))) }
    }
  }

  /// 停止 ACK 先于主线程关闭预览及界面；重复关闭仍返回确认。
  func close(completion: @escaping @MainActor @Sendable () -> Void) {
    queue.async { [self] in
      if !closed {
        closed = true
        callback = nil
        backend.stop()
        backend.teardown()
      }
      Task { @MainActor in completion() }
    }
  }

  /// 通知可来自任意系统线程，统一送回持有 session 的队列。
  private func enqueue(_ event: PluginScanCaptureEvent) {
    queue.async { [self] in
      guard !closed, !completed else { return }
      switch event {
      case .completed(let value, let nativeFormat):
        do {
          guard let format = PluginAVCaptureScanBackend.format(nativeFormat) else {
            throw PluginDeviceScanFailure("SCAN_FAILED", 500, "扫码系统返回未知格式")
          }
          emit(.result(try .completed(value: value, format: format.rawValue)))
        } catch { emit(.failure(Self.failure(error))) }
      case .failed(let failure): emit(.failure(failure))
      case .interrupted:
        emit(.failure(.init("SCAN_INTERRUPTED", 409, "扫码因相机或系统中断而结束")))
      }
    }
  }

  /// 第一次终态撤销后续帧资格，物理资源由 close 独立确认。
  private func emit(_ outcome: PluginDeviceScanOutcome) {
    dispatchPrecondition(condition: .onQueue(queue))
    guard !closed, !completed else { return }
    completed = true
    callback?(outcome)
  }

  /// 不把系统 NSError 的敏感 userInfo 作为桥接文案公开。
  static func failure(_ error: any Error) -> PluginDeviceScanFailure {
    if let failure = error as? PluginDeviceScanFailure { return failure }
    let native = error as NSError
    if native.domain == AVFoundationErrorDomain {
      if native.code == AVError.Code.applicationIsNotAuthorizedToUseDevice.rawValue {
        return .init("PERMISSION_DENIED", 403, "未获得相机权限")
      }
      if [
        AVError.Code.deviceAlreadyUsedByAnotherSession.rawValue,
        AVError.Code.deviceInUseByAnotherApplication.rawValue,
        AVError.Code.deviceLockedForConfigurationByAnotherProcess.rawValue,
      ].contains(native.code) {
        return .init("SCAN_BUSY", 409, "相机正在被其它程序使用")
      }
      if native.code == AVError.Code.deviceWasDisconnected.rawValue {
        return .init("SCAN_INTERRUPTED", 409, "扫码相机已断开")
      }
    }
    return .init("SCAN_FAILED", 500, "扫码系统启动或运行失败")
  }
}

/// 真正的 AVCapture metadata 适配器；所有方法和 delegate 都由单一相机队列调用。
final class PluginAVCaptureScanBackend: NSObject, PluginScanCaptureBackend,
  AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable
{
  private let session = AVCaptureSession()
  private let output = AVCaptureMetadataOutput()
  private var observers: [NSObjectProtocol] = []
  private var event: (@Sendable (PluginScanCaptureEvent) -> Void)?
  private var queue: DispatchQueue?
  private let makeInput: () throws -> AVCaptureDeviceInput

  /// 输入工厂允许注入真实配置失败，默认从实际视频设备创建输入。
  init(
    makeInput: @escaping () throws -> AVCaptureDeviceInput = {
      guard let device = PluginAVCaptureScanBackend.camera() else {
        throw PluginDeviceScanFailure("UNSUPPORTED", 501, "当前设备没有可用扫码相机")
      }
      return try AVCaptureDeviceInput(device: device)
    }
  ) {
    self.makeInput = makeInput
    super.init()
  }

  /// 查询只发现硬件，不申请权限、创建 capture input 或启动 session。
  static func camera() -> AVCaptureDevice? {
    AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
      ?? AVCaptureDevice.default(for: .video)
  }

  /// 八格式固定映射，与代码内容无关，EAN13 不剥除 UPC 前导零。
  static let types: [(AVMetadataObject.ObjectType, PluginDeviceScanFormat)] = [
    (.qr, .qr), (.ean8, .ean8), (.ean13, .ean13), (.code128, .code128), (.code39, .code39),
    (.pdf417, .pdf417), (.aztec, .aztec), (.dataMatrix, .dataMatrix),
  ]

  /// 映射只接受已定义原生类型，不返回 native identifier。
  static func format(_ native: String) -> PluginDeviceScanFormat? {
    types.first { $0.0.rawValue == native }?.1
  }

  /// 只有系统报告可用的类型才允许传给会抛 ObjC 异常的 setter。
  static func enabledTypes(_ available: [AVMetadataObject.ObjectType])
    -> [AVMetadataObject.ObjectType]
  {
    types.map(\.0).filter(available.contains)
  }

  /// 配置事务始终 commit，失败由 driver 统一 stop/teardown，而非静默黑屏。
  func configure(
    queue: DispatchQueue, event: @escaping @Sendable (PluginScanCaptureEvent) -> Void
  ) throws -> [PluginDeviceScanFormat] {
    dispatchPrecondition(condition: .onQueue(queue))
    self.queue = queue
    self.event = event
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    let input = try makeInput()
    guard session.canAddInput(input) else {
      throw PluginDeviceScanFailure("SCAN_FAILED", 500, "无法配置扫码相机输入")
    }
    session.addInput(input)
    guard session.canAddOutput(output) else {
      throw PluginDeviceScanFailure("SCAN_FAILED", 500, "无法配置扫码识别输出")
    }
    session.addOutput(output)
    let enabled = Self.enabledTypes(output.availableMetadataObjectTypes)
    guard !enabled.isEmpty else {
      throw PluginDeviceScanFailure("UNSUPPORTED", 501, "相机没有可用扫码格式")
    }
    output.setMetadataObjectsDelegate(self, queue: queue)
    output.metadataObjectTypes = enabled
    observe()
    return enabled.compactMap { Self.format($0.rawValue) }
  }

  /// 完成配置后将引用封装进只允许主线程连接的预览来源。
  var previewSource: PluginScanPreviewSource { PluginScanPreviewSource(session: session) }

  /// startRunning 是阻塞方法，仅在配置已提交的专用队列执行。
  func start() throws {
    session.startRunning()
    guard !session.isInterrupted else {
      throw PluginDeviceScanFailure("SCAN_INTERRUPTED", 409, "扫码相机受到系统中断")
    }
    guard session.isRunning else {
      throw PluginDeviceScanFailure("SCAN_FAILED", 500, "无法启动扫码相机")
    }
  }

  /// 系统返回即表示采集已停止，不能把异步 stop 调用本身当确认。
  func stop() { session.stopRunning() }

  /// 先撤销回调，再成对提交拆除事务，释放所有设备输入。
  func teardown() {
    output.setMetadataObjectsDelegate(nil, queue: nil)
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    event = nil
    session.beginConfiguration()
    for input in session.inputs { session.removeInput(input) }
    for output in session.outputs { session.removeOutput(output) }
    session.commitConfiguration()
  }

  /// 运行错误与真实 interruption 均有明确事件，不自动复活已结束的 scanner。
  private func observe() {
    let callback = event
    observers.append(
      NotificationCenter.default.addObserver(
        forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
      ) { notification in
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
        let failure = PluginScanCameraDriver.failure(error ?? NSError(domain: "Scan", code: -1))
        callback?(.failed(failure))
      })
    observers.append(
      NotificationCenter.default.addObserver(
        forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil
      ) { _ in callback?(.interrupted) })
  }

  /// 没有码的普通帧继续扫描；只复制第一份可读非空码，后续由 driver 去重。
  func metadataOutput(
    _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    if let queue { dispatchPrecondition(condition: .onQueue(queue)) }
    for case let object as AVMetadataMachineReadableCodeObject in metadataObjects {
      guard let value = object.stringValue, !value.isEmpty else { continue }
      event?(.completed(value: value, nativeFormat: object.type.rawValue))
      break
    }
  }
}
