import Foundation

/// 扫码的稳定公共格式，不把系统标识符泄漏给插件。
public enum PluginDeviceScanFormat: String, CaseIterable, Sendable {
  case qr = "QR_CODE"
  case ean8 = "EAN_8"
  case ean13 = "EAN_13"
  case code128 = "CODE_128"
  case code39 = "CODE_39"
  case pdf417 = "PDF_417"
  case aztec = "AZTEC"
  case dataMatrix = "DATA_MATRIX"
}

/// 扫码错误保留参数、权限、系统失败及宿主释放的区别。
public struct PluginDeviceScanFailure: Error, Equatable, Sendable {
  public let code: String
  public let status: Int
  public let message: String

  /// 保存桥可以直接发送的稳定错误。
  public init(_ code: String, _ status: Int = 500, _ message: String) {
    self.code = code
    self.status = status
    self.message = message
  }
}

/// 授权或打开系统界面前严格校验的扫码参数。
public struct PluginDeviceScanOptions: Equatable, Sendable {
  public let prompt: String?

  /// Unicode codepoint 长度和空白集合与三端合同一致，显示时保留原文。
  public init(payload: [String: Any], requestID: String) throws {
    let invalid = PluginDeviceScanFailure("INVALID_REQUEST", 400, "扫码参数无效")
    guard Set(payload.keys).isSubset(of: ["requestId", "prompt"]),
      !requestID.isEmpty, requestID.utf8.count <= 128,
      requestID.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw invalid }
    if let raw = payload["requestId"] {
      guard let id = raw as? String, id == requestID else { throw invalid }
    }
    if let raw = payload["prompt"] {
      guard let text = raw as? String, (1...200).contains(text.unicodeScalars.count),
        text.unicodeScalars.contains(where: { !Self.isBlank($0.value) })
      else { throw invalid }
      prompt = text
    } else {
      prompt = nil
    }
  }

  /// 固定 Unicode White_Space 加 FEFF，避免平台 CharacterSet 版本差异。
  private static func isBlank(_ value: UInt32) -> Bool {
    (0x09...0x0D).contains(value) || (0x2000...0x200A).contains(value)
      || [0x20, 0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF]
        .contains(value)
  }
}

/// 已确认的取消或完整识别结果，不能用可选字段表达矛盾终态。
public enum PluginDeviceScanResult: Equatable, Sendable {
  case cancelled
  case scanned(value: String, format: PluginDeviceScanFormat)

  /// 只有完整的原文与已知格式才能从驱动成功进入公共协议。
  public static func completed(value: String, format: String) throws -> Self {
    guard !value.isEmpty, let known = PluginDeviceScanFormat(rawValue: format) else {
      throw PluginDeviceScanFailure("SCAN_FAILED", 500, "扫码系统没有返回有效结果")
    }
    return .scanned(value: value, format: known)
  }

  /// 在主线程桥接边界才构造 JSON，不把 Any 跨到相机队列。
  public var bridgePayload: [String: Any] {
    switch self {
    case .cancelled: return ["cancelled": true]
    case .scanned(let value, let format):
      return ["cancelled": false, "value": value, "format": format.rawValue]
    }
  }
}

/// 系统边界发送的单次扫码结局。
public enum PluginDeviceScanOutcome: Equatable, Sendable {
  case result(PluginDeviceScanResult)
  case failure(PluginDeviceScanFailure)
}

/// 所有插件实例共用的呈现与相机租约，关闭确认前继续占用资源。
@MainActor
public final class PluginDeviceInteractionCoordinator {
  public static let shared = PluginDeviceInteractionCoordinator()

  /// 不可变身份使旧关闭回调不能解锁后续请求。
  public struct Lease: Equatable, Sendable {
    public let id: UUID
    public let owner: UUID
    public let kind: String
  }
  private var pending: Lease?

  /// 独立实例供宿主或聚焦测试隔离资源范围。
  public init() {}

  /// 权限等待前保留资源；错误码由调用方法决定。
  public func acquire(owner: UUID, kind: String) -> Lease? {
    guard pending == nil else { return nil }
    let lease = Lease(id: UUID(), owner: owner, kind: kind)
    pending = lease
    return lease
  }

  /// 必须在驱动停止和界面关闭均确认后调用，重复旧回调不会释放新租约。
  public func release(_ lease: Lease) {
    guard pending == lease else { return }
    pending = nil
  }

  /// 判断指定身份仍然拥有物理资源，而非只判断某个请求是否存在。
  public func owns(_ lease: Lease) -> Bool { pending == lease }
}

/// 正式 UIKit 服务和主机回归共用的权限、归属与单次结算处理器。
@MainActor
public final class PluginDeviceScanHandler {
  /// 系统边界全部在主线程调用；相机驱动自行串行执行阻塞工作。
  public struct Environment {
    public let available: () -> Bool
    public let authorize: () async throws -> Bool
    public let present:
      (
        UUID, PluginDeviceScanOptions,
        @escaping @MainActor @Sendable (PluginDeviceScanOutcome) -> Void
      ) throws -> Void
    public let close: (UUID, @escaping @MainActor @Sendable () -> Void) -> Void

    /// 注入真实系统或可控测试边界，不替换处理器自己的生命周期规则。
    public init(
      available: @escaping () -> Bool, authorize: @escaping () async throws -> Bool,
      present:
        @escaping (
          UUID, PluginDeviceScanOptions,
          @escaping @MainActor @Sendable (PluginDeviceScanOutcome) -> Void
        ) throws -> Void,
      close: @escaping (UUID, @escaping @MainActor @Sendable () -> Void) -> Void
    ) {
      self.available = available
      self.authorize = authorize
      self.present = present
      self.close = close
    }
  }

  /// 每次请求独占身份及回包资格，关闭期间继续持有租约。
  private struct Request {
    let id: UUID
    let requestID: String
    let options: PluginDeviceScanOptions
    let lease: PluginDeviceInteractionCoordinator.Lease
    var closing = false
    var replied = false
    var outcome: PluginDeviceScanOutcome?
    var authorizing = false
    var physicallyClosed = false
  }
  private let owner = UUID()
  private let environment: Environment
  private let interactions: PluginDeviceInteractionCoordinator
  private let reply: (String, PluginDeviceScanOutcome) -> Void
  private var request: Request?
  private var task: Task<Void, Never>?

  /// 固定本宿主的系统边界和响应出口。
  public init(
    environment: Environment, interactions: PluginDeviceInteractionCoordinator,
    reply: @escaping (String, PluginDeviceScanOutcome) -> Void
  ) {
    self.environment = environment
    self.interactions = interactions
    self.reply = reply
  }

  /// 校验、占位、授权并呈现；权限晚到不能复活已关闭的请求。
  public func start(requestID: String, payload: [String: Any]) {
    do {
      let options = try PluginDeviceScanOptions(payload: payload, requestID: requestID)
      guard environment.available() else {
        throw PluginDeviceScanFailure("UNSUPPORTED", 501, "当前设备没有可用扫码相机")
      }
      guard request == nil, let lease = interactions.acquire(owner: owner, kind: "scan") else {
        throw PluginDeviceScanFailure("SCAN_BUSY", 409, "已有打开或正在关闭的相机或选择器")
      }
      let current = Request(id: UUID(), requestID: requestID, options: options, lease: lease)
      request = current
      task = Task { @MainActor [weak self] in
        guard let self else { return }
        guard self.isActive(current.id), !Task.isCancelled else { return }
        self.request?.authorizing = true
        let allowed: Bool
        do {
          allowed = try await self.environment.authorize()
        } catch {
          self.authorizationReturned(current.id)
          guard self.isActive(current.id), !Task.isCancelled else { return }
          self.receive(
            current.id,
            .failure(error as? PluginDeviceScanFailure ?? .init("SCAN_FAILED", 500, "无法申请扫码权限")))
          return
        }
        self.authorizationReturned(current.id)
        guard self.isActive(current.id), !Task.isCancelled else { return }
        guard allowed else {
          self.receive(current.id, .failure(.init("PERMISSION_DENIED", 403, "未获得相机权限")))
          return
        }
        do {
          try self.environment.present(current.id, options) { [weak self] outcome in
            self?.receive(current.id, outcome)
          }
        } catch {
          self.receive(
            current.id,
            .failure(
              error as? PluginDeviceScanFailure
                ?? .init("SCAN_FAILED", 500, "无法启动扫码界面")))
        }
      }
    } catch {
      reply(
        requestID,
        .failure(error as? PluginDeviceScanFailure ?? .init("SCAN_FAILED", 500, "扫码失败")))
    }
  }

  /// 宿主失效立即撤销回包资格并返回旧 ID；实际释放仍等待系统关闭确认。
  public func cleanup() {
    guard let current = request else { return }
    if current.closing {
      if !current.replied {
        request?.replied = true
        reply(current.requestID, .failure(.init("HOST_DISPOSED", 410, "插件宿主已释放扫码请求")))
      }
      return
    }
    finish(current, outcome: .failure(.init("HOST_DISPOSED", 410, "插件宿主已释放扫码请求")), immediate: true)
  }

  /// 真正进入后台属于系统中断，不能把授权弹窗造成的 inactive 当用户取消。
  public func interrupt() {
    guard let current = request, !current.closing else { return }
    receive(current.id, .failure(.init("SCAN_INTERRUPTED", 409, "扫码因系统中断而结束")))
  }

  /// 单一请求只接受一次终态；驱动重复帧或旧 callback 不影响下一次请求。
  private func receive(_ id: UUID, _ outcome: PluginDeviceScanOutcome) {
    guard let current = request, current.id == id, !current.closing else { return }
    finish(current, outcome: outcome, immediate: false)
  }

  /// 逻辑撤权先于物理关闭；只有 stop 和 dismiss 完成才开放下一次交互。
  private func finish(_ current: Request, outcome: PluginDeviceScanOutcome, immediate: Bool) {
    request?.closing = true
    request?.outcome = outcome
    request?.replied = immediate
    task?.cancel()
    task = nil
    if immediate { reply(current.requestID, outcome) }
    environment.close(current.id) { [self] in
      guard request?.id == current.id else { return }
      request?.physicallyClosed = true
      releaseIfClosed(current.id)
    }
  }

  /// 系统权限窗口不能主动关闭，实际授权回调返回才结束其物理交互占用。
  private func authorizationReturned(_ id: UUID) {
    guard request?.id == id else { return }
    request?.authorizing = false
    releaseIfClosed(id)
  }

  /// 相机、UI 和系统权限三者都确认关闭后，才释放租约并发送尚未结算的终态。
  private func releaseIfClosed(_ id: UUID) {
    guard let finished = request, finished.id == id, finished.closing,
      finished.physicallyClosed, !finished.authorizing
    else { return }
    interactions.release(finished.lease)
    request = nil
    if !finished.replied, let result = finished.outcome { reply(finished.requestID, result) }
  }

  /// 在每个异步边界重新核对逻辑身份和资源租约。
  private func isActive(_ id: UUID) -> Bool {
    guard let current = request else { return false }
    return current.id == id && !current.closing && interactions.owns(current.lease)
  }

  /// 无副作用能力报告；未配置相机时所有格式准确标为 conditional。
  public static func capabilityReport(
    available: Bool, permission: String, probedFormats: Set<PluginDeviceScanFormat>? = nil
  ) -> [String: Any] {
    var formats: [String: String] = [:]
    for format in PluginDeviceScanFormat.allCases {
      formats[format.rawValue] =
        !available
        ? "unavailable"
        : probedFormats.map { $0.contains(format) ? "supported" : "unsupported" } ?? "conditional"
    }
    var limitations = ["SINGLE_SCAN", "HTML_CHOOSER_SCENE_MODAL_GUARD_ONLY"]
    if !available { limitations.append("CAMERA_UNAVAILABLE") }
    if available && probedFormats == nil { limitations.append("FORMATS_NOT_PROBED") }
    if available && ["denied", "restricted"].contains(permission) {
      limitations.append("CAMERA_PERMISSION_DENIED")
    }
    return [
      "support": available ? "partial" : "unavailable",
      "parameters": ["prompt": available ? "supported" : "unavailable"],
      "permission": available ? permission : "unsupported",
      "resultObservation": available ? "direct" : "none", "formats": formats,
      "limitations": limitations,
    ]
  }
}
