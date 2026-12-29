import Foundation

/// 受限流式 HTTP 传输错误，仅描述协议与体积边界，不携带任何响应正文或凭据。
public enum BoundedHTTPError: Error, Equatable, Sendable {
  case responseTooLarge
  case invalidResponse
}

/// 收到 HTTP 响应头后由调用方决定的正文消费策略。
public enum BoundedHTTPHeaderAction: Sendable {
  /// 严格限制正文上限；声明或实际接收超出 `maxBytes` 时立即取消任务并抛出 `.responseTooLarge`。
  case allow(maxBytes: Int)
  /// 仅读取前 `maxBytes` 字节用于错误/拦截嗅探，达到上限即主动取消底层连接并返回已收集前缀。
  case allowPrefix(maxBytes: Int)
  /// 立即拒绝响应并取消任务，不消费任何正文。
  case reject(any Error)
}

/// 收到流式 HTTP 响应头后的分块消费策略。
public enum BoundedHTTPStreamAction: Sendable {
  /// 允许按原生分块持续交付正文给调用方。
  case allow
  /// 仅收集前 `maxBytes` 字节后结束流（供 403/网关拦截辨识），不向上游产出常规分块。
  case collectPrefix(maxBytes: Int)
  /// 立即拒绝响应并终止任务。
  case reject(any Error)
}

/// 受限分块传输返回的正文与响应头快照。
public struct BoundedHTTPResponse: Sendable {
  public let data: Data
  public let response: HTTPURLResponse

  public init(data: Data, response: HTTPURLResponse) {
    self.data = data
    self.response = response
  }
}

/// 流式分块传输的初始打开结果。
public enum BoundedHTTPStreamOpenResult: Sendable {
  /// 已通过响应头校验，进入分块流式消费。
  case stream(HTTPURLResponse, AsyncThrowingStream<Data, any Error>)
  /// 按响应头策略仅收集了受限前缀（例如 403 错误体）。
  case prefix(HTTPURLResponse, Data)
}

/// 基于 `URLSessionDataDelegate` 的分块有界 HTTP 读取器：
/// - 以 Foundation 原生分块回调累积字节，消除 `for try await byte in bytes` 逐字节协程切换开销；
/// - 在响应头阶段与每个分块到达时严格执行 `maximumBytes` 上限并在超限时立即 `cancel()` 底层任务；
/// - 支持任务取消联动与可选禁止重定向，确保跨源/同源凭据边界不变。
public enum BoundedHTTPTransfer {
  /// 以简单上限模式拉取受限响应，适用于已完成前置鉴权、只需限制体积的请求。
  public static func fetch(
    session: URLSession,
    request: URLRequest,
    maximumBytes: Int,
    refuseRedirects: Bool = false
  ) async throws -> BoundedHTTPResponse {
    try await fetch(
      session: session,
      request: request,
      refuseRedirects: refuseRedirects
    ) { _ in .allow(maxBytes: maximumBytes) }
  }

  /// 以分块回调方式执行 HTTP 请求，并在响应头到达时按 `headerPolicy` 决定允许、截断前缀或立即拒绝。
  public static func fetch(
    session: URLSession,
    request: URLRequest,
    refuseRedirects: Bool = false,
    headerPolicy: @escaping @Sendable (HTTPURLResponse) -> BoundedHTTPHeaderAction
  ) async throws -> BoundedHTTPResponse {
    try Task.checkCancellation()
    let delegate: BoundedHTTPDataDelegate =
      refuseRedirects
      ? BoundedHTTPNoRedirectDataDelegate(headerPolicy: headerPolicy)
      : BoundedHTTPDataDelegate(headerPolicy: headerPolicy)
    let task = session.dataTask(with: request)
    task.delegate = delegate
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        delegate.start(task: task, continuation: continuation)
      }
    } onCancel: {
      delegate.cancelFromTask()
    }
  }

  /// 以原生分块回调方式打开持续流式 HTTP 响应（如 SSE），避免逐字节 async 迭代并完整保留空行与 UTF-8 跨块边界。
  public static func openChunkStream(
    session: URLSession,
    request: URLRequest,
    refuseRedirects: Bool = false,
    headerPolicy: @escaping @Sendable (HTTPURLResponse) -> BoundedHTTPStreamAction
  ) async throws -> BoundedHTTPStreamOpenResult {
    try Task.checkCancellation()
    let delegate: BoundedHTTPStreamDelegate =
      refuseRedirects
      ? BoundedHTTPNoRedirectStreamDelegate(headerPolicy: headerPolicy)
      : BoundedHTTPStreamDelegate(headerPolicy: headerPolicy)
    let task = session.dataTask(with: request)
    task.delegate = delegate
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        delegate.start(task: task, openContinuation: continuation)
      }
    } onCancel: {
      delegate.cancelFromTask()
    }
  }
}

/// 分块有界响应收集代理，通过单锁状态机保证 `CheckedContinuation` 严格只恢复一次。
private class BoundedHTTPDataDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private let headerPolicy: @Sendable (HTTPURLResponse) -> BoundedHTTPHeaderAction
  private var continuation: CheckedContinuation<BoundedHTTPResponse, any Error>?
  private var task: URLSessionDataTask?
  private var cancelled = false
  private var response: HTTPURLResponse?
  private var data = Data()
  private var maxBytes = 0
  private var stopAtLimit = false

  init(headerPolicy: @escaping @Sendable (HTTPURLResponse) -> BoundedHTTPHeaderAction) {
    self.headerPolicy = headerPolicy
  }

  func start(
    task: URLSessionDataTask,
    continuation: CheckedContinuation<BoundedHTTPResponse, any Error>
  ) {
    let shouldCancel: Bool = lock.withLock {
      if cancelled {
        return true
      }
      self.task = task
      self.continuation = continuation
      return false
    }
    if shouldCancel {
      task.cancel()
      continuation.resume(throwing: CancellationError())
      return
    }
    task.resume()
  }

  func cancelFromTask() {
    let (capturedContinuation, capturedTask): (
      CheckedContinuation<BoundedHTTPResponse, any Error>?, URLSessionDataTask?
    ) = lock.withLock {
      cancelled = true
      let cont = continuation
      continuation = nil
      let running = task
      task = nil
      return (cont, running)
    }
    capturedTask?.cancel()
    capturedContinuation?.resume(throwing: CancellationError())
  }

  private func finish(_ result: Result<BoundedHTTPResponse, any Error>, cancelTask: Bool = false) {
    let (capturedContinuation, capturedTask): (
      CheckedContinuation<BoundedHTTPResponse, any Error>?, URLSessionDataTask?
    ) = lock.withLock {
      let cont = continuation
      continuation = nil
      let running = task
      if cancelTask {
        task = nil
      }
      return (cont, running)
    }
    if cancelTask {
      capturedTask?.cancel()
    }
    capturedContinuation?.resume(with: result)
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    guard let http = response as? HTTPURLResponse else {
      completionHandler(.cancel)
      finish(.failure(BoundedHTTPError.invalidResponse), cancelTask: true)
      return
    }
    let action = headerPolicy(http)
    switch action {
    case .allow(let limit):
      if http.expectedContentLength > Int64(limit) {
        completionHandler(.cancel)
        finish(.failure(BoundedHTTPError.responseTooLarge), cancelTask: true)
        return
      }
      let active: Bool = lock.withLock {
        guard continuation != nil, !cancelled else { return false }
        self.response = http
        self.maxBytes = max(0, limit)
        self.stopAtLimit = false
        if http.expectedContentLength > 0 {
          self.data.reserveCapacity(Int(min(http.expectedContentLength, 1_048_576)))
        }
        return true
      }
      completionHandler(active ? .allow : .cancel)

    case .allowPrefix(let limit):
      let active: Bool = lock.withLock {
        guard continuation != nil, !cancelled else { return false }
        self.response = http
        self.maxBytes = max(0, limit)
        self.stopAtLimit = true
        self.data.reserveCapacity(min(max(0, limit), 4_096))
        return true
      }
      completionHandler(active ? .allow : .cancel)

    case .reject(let error):
      completionHandler(.cancel)
      finish(.failure(error), cancelTask: true)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
    enum Step {
      case keepGoing
      case finishedPrefix(BoundedHTTPResponse)
      case overflow
    }
    let step: Step = lock.withLock {
      guard continuation != nil, !cancelled else { return .keepGoing }
      if stopAtLimit {
        let remaining = max(0, maxBytes - data.count)
        if remaining > 0 {
          data.append(chunk.prefix(remaining))
        }
        if data.count >= maxBytes, let http = response {
          let payload = BoundedHTTPResponse(data: data, response: http)
          data = Data()
          return .finishedPrefix(payload)
        }
        return .keepGoing
      }
      if data.count + chunk.count > maxBytes {
        data = Data()
        return .overflow
      }
      data.append(chunk)
      return .keepGoing
    }
    switch step {
    case .keepGoing:
      break
    case .finishedPrefix(let payload):
      finish(.success(payload), cancelTask: true)
    case .overflow:
      finish(.failure(BoundedHTTPError.responseTooLarge), cancelTask: true)
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if let error {
      if (error as? URLError)?.code == .cancelled {
        finish(.failure(CancellationError()))
      } else {
        finish(.failure(error))
      }
      return
    }
    let outcome: Result<BoundedHTTPResponse, any Error> = lock.withLock {
      guard let http = response else {
        return .failure(BoundedHTTPError.invalidResponse)
      }
      let payload = BoundedHTTPResponse(data: data, response: http)
      data = Data()
      return .success(payload)
    }
    finish(outcome)
  }
}

/// 拒绝任意 HTTP 重定向的受限分块代理，保证凭据不随跳转外泄。
private final class BoundedHTTPNoRedirectDataDelegate: BoundedHTTPDataDelegate,
  @unchecked Sendable
{
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

/// 流式分块代理（供 SSE 使用），通过 `AsyncThrowingStream<Data, Error>` 实时推送每个原生分块。
private class BoundedHTTPStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private let headerPolicy: @Sendable (HTTPURLResponse) -> BoundedHTTPStreamAction
  private var openContinuation: CheckedContinuation<BoundedHTTPStreamOpenResult, any Error>?
  private var streamContinuation: AsyncThrowingStream<Data, any Error>.Continuation?
  private var task: URLSessionDataTask?
  private var cancelled = false
  private var response: HTTPURLResponse?
  private var prefixData = Data()
  private var prefixLimit: Int?

  init(headerPolicy: @escaping @Sendable (HTTPURLResponse) -> BoundedHTTPStreamAction) {
    self.headerPolicy = headerPolicy
  }

  func start(
    task: URLSessionDataTask,
    openContinuation: CheckedContinuation<BoundedHTTPStreamOpenResult, any Error>
  ) {
    let shouldCancel: Bool = lock.withLock {
      if cancelled { return true }
      self.task = task
      self.openContinuation = openContinuation
      return false
    }
    if shouldCancel {
      task.cancel()
      openContinuation.resume(throwing: CancellationError())
      return
    }
    task.resume()
  }

  func cancelFromTask() {
    let (openCont, streamCont, running): (
      CheckedContinuation<BoundedHTTPStreamOpenResult, any Error>?,
      AsyncThrowingStream<Data, any Error>.Continuation?,
      URLSessionDataTask?
    ) = lock.withLock {
      cancelled = true
      let oc = openContinuation
      openContinuation = nil
      let sc = streamContinuation
      streamContinuation = nil
      let t = task
      task = nil
      return (oc, sc, t)
    }
    running?.cancel()
    openCont?.resume(throwing: CancellationError())
    streamCont?.finish(throwing: CancellationError())
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    guard let http = response as? HTTPURLResponse else {
      completionHandler(.cancel)
      failOpen(BoundedHTTPError.invalidResponse)
      return
    }
    switch headerPolicy(http) {
    case .allow:
      var createdStreamContinuation: AsyncThrowingStream<Data, any Error>.Continuation?
      let stream = AsyncThrowingStream<Data, any Error> { cont in
        createdStreamContinuation = cont
      }
      let openCont: CheckedContinuation<BoundedHTTPStreamOpenResult, any Error>? = lock.withLock {
        guard !cancelled, let oc = openContinuation else { return nil }
        openContinuation = nil
        self.response = http
        self.streamContinuation = createdStreamContinuation
        return oc
      }
      guard let openCont else {
        completionHandler(.cancel)
        createdStreamContinuation?.finish(throwing: CancellationError())
        return
      }
      createdStreamContinuation?.onTermination = { [weak self] _ in
        self?.cancelFromTask()
      }
      completionHandler(.allow)
      openCont.resume(returning: .stream(http, stream))

    case .collectPrefix(let limit):
      let active: Bool = lock.withLock {
        guard !cancelled, openContinuation != nil else { return false }
        self.response = http
        self.prefixLimit = max(0, limit)
        self.prefixData.reserveCapacity(min(max(0, limit), 4_096))
        return true
      }
      completionHandler(active ? .allow : .cancel)

    case .reject(let error):
      completionHandler(.cancel)
      failOpen(error)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
    enum Delivery {
      case stream(AsyncThrowingStream<Data, any Error>.Continuation, Data)
      case prefixDone(
        CheckedContinuation<BoundedHTTPStreamOpenResult, any Error>,
        HTTPURLResponse,
        Data,
        URLSessionDataTask?
      )
      case none
    }
    let delivery: Delivery = lock.withLock {
      guard !cancelled else { return .none }
      if let streamCont = streamContinuation {
        return .stream(streamCont, chunk)
      }
      if let limit = prefixLimit, let openCont = openContinuation, let http = response {
        let remaining = max(0, limit - prefixData.count)
        if remaining > 0 {
          prefixData.append(chunk.prefix(remaining))
        }
        if prefixData.count >= limit {
          openContinuation = nil
          let captured = prefixData
          prefixData = Data()
          let running = task
          task = nil
          return .prefixDone(openCont, http, captured, running)
        }
      }
      return .none
    }
    switch delivery {
    case .stream(let cont, let data):
      cont.yield(data)
    case .prefixDone(let openCont, let http, let captured, let running):
      running?.cancel()
      openCont.resume(returning: .prefix(http, captured))
    case .none:
      break
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let (openCont, streamCont, prefixResult): (
      CheckedContinuation<BoundedHTTPStreamOpenResult, any Error>?,
      AsyncThrowingStream<Data, any Error>.Continuation?,
      (HTTPURLResponse, Data)?
    ) = lock.withLock {
      let oc = openContinuation
      openContinuation = nil
      let sc = streamContinuation
      streamContinuation = nil
      self.task = nil
      let prefix: (HTTPURLResponse, Data)? =
        if error == nil, let http = response, prefixLimit != nil {
          (http, prefixData)
        } else {
          nil
        }
      prefixData = Data()
      return (oc, sc, prefix)
    }

    if let openCont {
      if let error {
        if (error as? URLError)?.code == .cancelled {
          openCont.resume(throwing: CancellationError())
        } else {
          openCont.resume(throwing: error)
        }
      } else if let prefixResult {
        openCont.resume(returning: .prefix(prefixResult.0, prefixResult.1))
      } else {
        openCont.resume(throwing: BoundedHTTPError.invalidResponse)
      }
    }
    if let streamCont {
      if let error {
        if (error as? URLError)?.code == .cancelled {
          streamCont.finish(throwing: CancellationError())
        } else {
          streamCont.finish(throwing: error)
        }
      } else {
        streamCont.finish()
      }
    }
  }

  private func failOpen(_ error: any Error) {
    let (openCont, running): (
      CheckedContinuation<BoundedHTTPStreamOpenResult, any Error>?, URLSessionDataTask?
    ) = lock.withLock {
      let oc = openContinuation
      openContinuation = nil
      let t = task
      task = nil
      return (oc, t)
    }
    running?.cancel()
    openCont?.resume(throwing: error)
  }
}

/// 拒绝任意 HTTP 重定向的流式分块代理。
private final class BoundedHTTPNoRedirectStreamDelegate: BoundedHTTPStreamDelegate,
  @unchecked Sendable
{
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
