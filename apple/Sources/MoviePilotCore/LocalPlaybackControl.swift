import Foundation

/// 清单和控制响应的公共字段。兼容手机的蛇形解码器及电视的原始键名。
public struct LocalPlaybackLease: Decodable, Sendable {
  public let state: String
  public let remainingMs: Int
  public let reason: String?
  public var issued = ContinuousClock.now

  private enum CodingKeys: String, CodingKey {
    case state, reason, remainingMs
    case raw = "remaining_ms"
  }

  /// 缺失时长视为无效凭证，不能退化为普通会话。
  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    state = try fields.decode(String.self, forKey: .state)
    remainingMs =
      try fields.decodeIfPresent(Int.self, forKey: .remainingMs)
      ?? fields.decode(Int.self, forKey: .raw)
    reason = try fields.decodeIfPresent(String.self, forKey: .reason)
  }
}

/// 独立于进度补报的在线会话。使用跨系统休眠的连续时钟，长轮询只接受终态。
@MainActor
public final class LocalPlaybackControl {
  private struct Reply: Decodable {
    let success: Bool
    let data: LocalPlaybackLease?
  }

  private let request: URLRequest
  private let session: URLSession
  private let position: () -> Int
  private let terminate: (String?) -> Void
  private var sequence = 0
  private var ended = false
  private var paused = false
  private var expires = ContinuousClock.now
  private var reason: String?
  private var expiry: Task<Void, Never>?
  private var renewal: Task<Void, Never>?
  private var monitor: Task<Void, Never>?
  private var transition: Task<Void, Never>?

  /// 使用清单所属账号的请求模板，禁止切换用户后复用全局凭据。
  public init(
    request: URLRequest, session: URLSession, position: @escaping () -> Int,
    terminate: @escaping (String?) -> Void
  ) {
    self.request = request
    self.session = session
    self.position = position
    self.terminate = terminate
  }

  /// 开始监听前检查下载和解码清单是否已用尽首笔授权。
  public func start(_ lease: LocalPlaybackLease) -> Bool {
    guard apply(lease, sent: lease.issued) else { return false }
    monitor = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, self.validate() else { return }
        let result = await self.send(self.request)
        if result?.state == "stopped" {
          self.deny(result?.reason)
          return
        }
        try? await Task.sleep(for: .milliseconds(250))
      }
    }
    return true
  }

  /// 恢复前同步复核，避免切回前台时在定时器前播放旧缓冲。
  @discardableResult
  public func validate() -> Bool {
    guard !ended else { return false }
    guard paused || ContinuousClock.now < expires else {
      deny(reason)
      return false
    }
    return true
  }

  /// 暂停不再延长当前授权，保留撤销监听。
  public func pause() {
    guard validate(), !paused else { return }
    paused = true
    renewal?.cancel()
    expiry?.cancel()
    let cmd = command("pause")
    transition = Task { [weak self] in
      guard let self else { return }
      let receipt = await self.send(cmd)
      if receipt?.state != "paused" { self.deny(receipt?.reason) }
    }
  }

  /// 必须先收到恢复回执再启动真实解码器。
  public func resume(_ play: @escaping () -> Void) {
    guard validate() else { return }
    guard paused else {
      play()
      return
    }
    let previous = transition
    let cmd = command("resume")
    let serial = sequence
    transition = Task { [weak self] in
      await previous?.value
      guard let self, !self.ended, serial == self.sequence else { return }
      let sent = ContinuousClock.now
      let receipt = await self.send(cmd)
      guard !self.ended, serial == self.sequence else { return }
      guard let receipt, receipt.state == "playing" else {
        self.deny(receipt?.reason)
        return
      }
      self.paused = false
      if self.apply(receipt, sent: sent) { play() }
    }
  }

  /// 先使迟到回调失效，再尽力结算服务器会话。
  public func close() {
    guard !ended else { return }
    ended = true
    expiry?.cancel()
    renewal?.cancel()
    monitor?.cancel()
    transition?.cancel()
    let cmd = command("stop")
    Task { [session] in _ = try? await session.data(for: cmd) }
  }

  /// 保证管理员撤销、过期、认证失效并发时只清理一次。
  private func deny(_ message: String?) {
    guard !ended else { return }
    close()
    terminate(message)
  }

  /// 一次性独立截止任务不等待任何网络请求。
  private func apply(_ receipt: LocalPlaybackLease, sent: ContinuousClock.Instant) -> Bool {
    guard !ended, ["ready", "playing"].contains(receipt.state),
      (1...15000).contains(receipt.remainingMs)
    else {
      deny(receipt.reason)
      return false
    }
    reason = receipt.reason
    expires = sent.advanced(by: .milliseconds(receipt.remainingMs))
    guard validate() else { return false }
    expiry?.cancel()
    expiry = Task { [weak self, expires] in
      do { try await Task.sleep(until: expires, clock: .continuous) } catch { return }
      self?.validate()
    }
    renewal?.cancel()
    renew(after: min(5000, max(500, receipt.remainingMs / 2)))
    return true
  }

  /// 网络错误只在原期限内重试，迟到响应不得复活暂停或终止的会话。
  private func renew(after ms: Int) {
    renewal = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(ms)) } catch { return }
      guard let self, !self.paused, self.validate() else { return }
      let sent = ContinuousClock.now
      let receipt = await self.send(self.command("renew"))
      guard !Task.isCancelled, !self.paused, self.validate() else { return }
      guard let receipt else {
        self.renew(after: 1000)
        return
      }
      _ = self.apply(receipt, sent: sent)
    }
  }

  /// 每个会话使用独立递增序号，媒体位置只用于展示。
  private func command(_ action: String) -> URLRequest {
    sequence += 1
    var cmd = request
    cmd.httpMethod = "POST"
    cmd.timeoutInterval = 4
    cmd.setValue("application/json", forHTTPHeaderField: "Content-Type")
    cmd.httpBody = try? JSONSerialization.data(withJSONObject: [
      "action": action, "sequence": sequence, "position_ms": max(0, position()),
    ])
    return cmd
  }

  /// 长轮询和续租均只接收当前宿主返回的成功响应。
  private func send(_ cmd: URLRequest) async -> LocalPlaybackLease? {
    guard let (data, raw) = try? await session.data(for: cmd), !Task.isCancelled, !ended,
      let http = raw as? HTTPURLResponse
    else { return nil }
    if [401, 403, 404].contains(http.statusCode) {
      deny(nil)
      return nil
    }
    guard http.statusCode == 200, let reply = try? JSONDecoder().decode(Reply.self, from: data),
      reply.success
    else { return nil }
    return reply.data
  }
}
