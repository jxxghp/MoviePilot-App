import AVFoundation
import Foundation
import MoviePilotAPI
import MoviePilotCore
import MoviePilotSession
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 按当前认证会话作用域常驻的智能助手对话状态存储：关闭弹窗时保持 SSE 流与消息队列存活，再次打开或切回历史会话时无缝恢复；登出/切服自动重置。
@MainActor
final class NativeAgentChatStore: ObservableObject {
  private static var current: NativeAgentChatStore?

  /// 复用当前认证作用域的存储，切换作用域时撤销旧请求。
  static func shared(for session: NativeSession) -> NativeAgentChatStore {
    if let existing = current, existing.session.scope == session.scope {
      return existing
    }
    current?.cancelTasks()
    let created = NativeAgentChatStore(session: session)
    current = created
    return created
  }

  /// 登出时撤销所有常驻请求并释放共享状态。
  static func resetAll() {
    current?.cancelTasks()
    current = nil
  }

  let session: NativeSession

  @Published fileprivate var activeSessionID: String
  @Published fileprivate var messages: [NativeAgentMessage] = []
  @Published fileprivate var sessions: [NativeAgentSessionSummary] = []
  @Published fileprivate var commands: [NativeAgentCommandItem] = []
  @Published var isSending = false
  @Published fileprivate var isLoadingInitialSession = true
  @Published fileprivate var isLoadingSessions = false
  @Published fileprivate var hasOlderSessions = false
  @Published fileprivate var failedSessionPage: Int?
  @Published fileprivate var feedback: NativeAgentFeedback?
  @Published fileprivate var restoredDraft: String?
  @Published fileprivate var processingStatus: String?
  @Published fileprivate var pendingSessionIDs: [String] = []
  @Published fileprivate var isLoadingHistory = false
  @Published fileprivate var isReadOnlySession = false
  @Published fileprivate var canContinueChannel = false

  private var sendTasks: [String: Task<Void, Never>] = [:]
  private var isRestoringProcessing = false
  private var processingRecoveryNeeded = false
  private var processingCheckFailed = false
  private var presentationActive = false
  private var presentationEpoch = UUID()
  @Published fileprivate var protectedDeliveries: [AgentConversationProtectedDelivery] = []
  private var processingPollTask: Task<Void, Never>?
  private var processingPollOwner: UUID?
  private var processingPollInFlight = false
  private var processingPollEpoch = UUID()
  private var contentRevision: UInt64 = 0
  private var manualHistoryOwner: UUID?
  private var parkedPendingRows: [String: [NativeAgentMessage]] = [:]
  private var parkedOrder: [String] = []
  private var pendingCallbacks: Set<String> = []
  private var pendingStops: [UUID: String] = [:]
  private var pendingStopKnownProcessing: [UUID: Bool] = [:]
  private var sessionAliases = AgentConversationSessionAliases()
  private var hasBootstrapped = false
  private static let sessionPageSize = 30
  private var nextSessionPage = 2
  private var sessionListRevision = 0
  private var conversation: AgentConversationAdapter
  private var historyRequestID = UUID()
  private var conversationGeneration = UUID()
  private var recoveryRequired = false
  private var historyVersion: Bool?
  private var negotiation: Task<Bool, Error>?
  private var preparing: Task<AgentHistorySnapshot, Error>?
  private var newConversation = true
  private var receiptAttempts = 0
  @Published fileprivate var historyRetryAvailable = false

  /// 创建指定认证作用域的会话状态。
  private init(session: NativeSession) {
    self.session = session
    let sessionID = "ios-\(UUID().uuidString.prefix(12).lowercased())"
    activeSessionID = sessionID
    conversation = AgentConversationAdapter(
      scopeID: "\(session.scope.instanceID.uuidString)|\(session.scope.userID)",
      sessionID: sessionID)
  }

  private var lastSessionStorageKey: String {
    "nativeV2.agent.lastSession|\(session.scope.instanceID.uuidString)|\(session.scope.userID)"
  }

  /// 取消认证作用域内的请求，并使迟到流和历史响应失效；停止同会话时保留未确认行归属。
  func cancelTasks(invalidateConversation: Bool = true, clearParked: Bool = true) {
    revokeProcessingPoll()
    conversation.cancelRequests(messages: &messages)
    preparing?.cancel()
    preparing = nil
    receiptAttempts = 0
    historyRetryAvailable = false
    if invalidateConversation && clearParked {
      negotiation?.cancel()
      negotiation = nil
      historyVersion = nil
      conversation.invalidate()
      messages = []
      restoredDraft = nil
    }
    conversationGeneration = UUID()
    historyRequestID = UUID()
    canContinueChannel = false
    presentationEpoch = UUID()
    contentRevision &+= 1
    manualHistoryOwner = nil
    isLoadingHistory = false
    pendingCallbacks.removeAll()
    for task in sendTasks.values { task.cancel() }
    sendTasks.removeAll()
    isRestoringProcessing = false
    processingRecoveryNeeded = false
    processingCheckFailed = false
    protectedDeliveries = []
    if clearParked {
      parkedPendingRows.removeAll()
      parkedOrder.removeAll()
      pendingSessionIDs = []
    }
    refreshActivity()
  }

  /// 撤销旧查询的提交资格；已发 HTTP 仍占有唯一 flight，直到实际返回才由原任务释放。
  private func revokeProcessingPoll() {
    processingPollEpoch = UUID()
    if !processingPollInFlight { processingPollTask?.cancel() }
  }

  /// 后台已知运行与状态待确认分别呈现；控制流结束不能清除任一事实。
  private func refreshActivity() {
    isSending =
      conversation.hasOpenRequests || isRestoringProcessing || processingRecoveryNeeded
      || isStoppingCurrentSession
    if conversation.hasPendingTurns && !isRestoringProcessing {
      processingStatus = nil
    } else if processingCheckFailed && (isRestoringProcessing || processingRecoveryNeeded) {
      processingStatus = "后台任务状态确认失败，正在重试。"
    } else if processingRecoveryNeeded {
      processingStatus = "正在确认后台任务状态。"
    } else if isRestoringProcessing {
      processingStatus = "后台任务仍在运行。"
    } else {
      processingStatus = nil
    }
  }

  /// 已证明的别名只用于同一后台任务的停止门禁，不跨会话猜测身份。
  private func canonicalSession(_ id: String) -> String { sessionAliases.canonicalSession(id) }

  /// 只记住已验证响应证明的别名，停止在途和内存暂存分支一并迁移到同一规范任务。
  private func rememberSessionAlias(_ detail: AgentConversationHistory, requestedSessionID: String)
  {
    guard sessionAliases.remember(detail, requestedSessionID: requestedSessionID) else { return }
    migratePendingStopAliases()
    migrateParkedPendingAlias(from: requestedSessionID, to: canonicalSession(detail.sessionID))
  }

  /// 将旧会话别名下暂存的未确认行合并到正式会话键，避免目录残留重复入口。
  private func migrateParkedPendingAlias(from alias: String, to target: String) {
    guard alias != target, let rows = parkedPendingRows.removeValue(forKey: alias) else { return }
    parkedOrder.removeAll { $0 == alias }
    if target != activeSessionID {
      var merged = parkedPendingRows[target] ?? []
      var seen = Set(merged.map(\.id))
      for row in rows where seen.insert(row.id).inserted { merged.append(row) }
      parkedPendingRows[target] = merged
      if !parkedOrder.contains(target) { parkedOrder.append(target) }
    }
    pendingSessionIDs = parkedOrder
  }

  /// 切换会话前将当前未确认行暂存到同账号内存，避免滞后历史导致本地轮次丢失。
  private func parkCurrentPendingRows() {
    let rows = conversation.pendingRows(in: messages)
    guard !rows.isEmpty || conversation.hasPendingTurns || conversation.hasRecoverableChoice else {
      return
    }
    parkedPendingRows[activeSessionID] = rows
    if !parkedOrder.contains(activeSessionID) { parkedOrder.append(activeSessionID) }
    pendingSessionIDs = parkedOrder
  }

  /// 切换到目标会话时取回已暂存的未确认行。
  private func resumeParkedPendingRows(for sessionID: String) {
    let rows = parkedPendingRows.removeValue(forKey: sessionID) ?? []
    parkedOrder.removeAll { $0 == sessionID }
    pendingSessionIDs = parkedOrder
    conversation.resumePending(rows, messages: &messages)
  }

  /// 从内存暂存与列表中移除已删除会话，防止重开目录后复活旧行。
  private func forgetDeletedPendingSession(_ sessionID: String) {
    let target = canonicalSession(sessionID)
    conversation.forgetHistory(target)
    parkedPendingRows.removeValue(forKey: sessionID)
    parkedPendingRows.removeValue(forKey: target)
    parkedOrder.removeAll { $0 == sessionID || $0 == target }
    pendingSessionIDs = parkedOrder
  }

  /// 多个停止效果保留各自 owner，只将已证明等价的目标迁移到同一规范任务。
  private func migratePendingStopAliases() {
    for owner in Array(pendingStops.keys) {
      if let target = pendingStops[owner] { pendingStops[owner] = canonicalSession(target) }
    }
  }

  /// 停止回执在途期间禁止相同后台任务的新输入，并阻止历史提交覆盖停止结果。
  fileprivate var isStoppingCurrentSession: Bool {
    pendingStops.values.contains { canonicalSession($0) == canonicalSession(activeSessionID) }
  }

  /// 仅在当前页面无任何消息写入者时读取权威历史，避免静默替换在途流或选择事务。
  private var canConfirmProcessing: Bool {
    presentationActive && sendTasks.isEmpty && !conversation.hasOpenRequests
      && pendingCallbacks.isEmpty && manualHistoryOwner == nil && !isStoppingCurrentSession
      && (processingRecoveryNeeded || isRestoringProcessing)
  }

  /// 断流只说明本地连接结束，后台状态必须由详情确认；原中断提示继续保留。
  private func requireProcessingConfirmation() {
    processingRecoveryNeeded = true
    refreshActivity()
  }

  /// 恢复最近会话并并行加载目录；用户在等待期间新建或切换会话后，旧恢复请求不得继续选中历史。
  func loadBootstrap() async {
    let bootstrapRequestID = historyRequestID
    if hasBootstrapped && (!messages.isEmpty || isSending) {
      isLoadingInitialSession = false
      async let cmds: () = loadCommands()
      async let sess: () = loadSessions()
      _ = await (cmds, sess)
      guard historyRequestID == bootstrapRequestID, !Task.isCancelled else { return }
      return
    }
    hasBootstrapped = true
    defer { isLoadingInitialSession = false }
    async let cmds: () = loadCommands()
    async let sess: () = loadSessions()
    _ = await (cmds, sess)
    guard historyRequestID == bootstrapRequestID, !Task.isCancelled,
      messages.isEmpty && !isSending
    else { return }
    let savedID = UserDefaults.standard.string(forKey: lastSessionStorageKey)
    let targetID: String? =
      if let savedID, !savedID.isEmpty,
        sessions.contains(where: {
          $0.sessionID == savedID && $0.access.canContinue(as: String(session.scope.userID))
        })
      {
        savedID
      } else {
        sessions.first(where: { $0.access.canContinue(as: String(session.scope.userID)) })?
          .sessionID
      }
    if let targetID {
      guard historyRequestID == bootstrapRequestID, !Task.isCancelled else { return }
      await openSession(targetID, silentOnFailure: true)
    }
  }

  /// 仅为管理员读取服务端声明的助手命令。
  func loadCommands() async {
    guard session.user.isSuperuser else {
      commands = []
      return
    }
    do {
      let endpoint = try APIEndpoint(path: ["message", "agent", "commands"])
      commands = try await session.request(endpoint, as: [NativeAgentCommandItem].self).value
    } catch {
      return
    }
  }

  /// 刷新会话目录或追加更早的一页。失败保留列表与页码，迟到请求不覆盖较新的结果。
  func loadSessions(older: Bool = false) async {
    if older && (!hasOlderSessions || isLoadingSessions || failedSessionPage == 1) { return }
    let page = older ? nextSessionPage : 1
    sessionListRevision += 1
    let revision = sessionListRevision
    isLoadingSessions = true
    failedSessionPage = nil
    defer {
      if sessionListRevision == revision { isLoadingSessions = false }
    }
    do {
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "sessions"],
        query: [
          URLQueryItem(name: "page", value: String(page)),
          URLQueryItem(name: "count", value: String(Self.sessionPageSize)),
        ])
      let received = try await session.request(endpoint, as: [NativeAgentSessionSummary].self).value
      try Task.checkCancellation()
      try session.checkActive()
      guard sessionListRevision == revision else { return }
      let current = older ? sessions : []
      var known = Set(current.map(\.sessionID))
      sessions = current + received.filter { known.insert($0.sessionID).inserted }
      nextSessionPage = page + 1
      hasOlderSessions = received.count >= Self.sessionPageSize
    } catch is CancellationError {
      return
    } catch {
      if sessionListRevision == revision && (try? session.checkActive()) != nil {
        failedSessionPage = page
      }
    }
  }

  /// 同一认证代次只共享已经明确的能力结果。临时失败不允许降级发送。
  private func usesVersionedHistory() async throws -> Bool {
    if let historyVersion { return historyVersion }
    if let negotiation { return try await negotiation.value }
    let task = Task { [session] in
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "history-capabilities"], responseContract: .payload)
      do {
        let response = try await session.requestPayload(endpoint)
        return try AgentHistoryProtocol.supported(response: response.value)
      } catch APIError.notFound { return false }
    }
    negotiation = task
    defer { negotiation = nil }
    let result = try await task.value
    try session.checkActive()
    historyVersion = result
    return result
  }

  /// 已有会话只做 GET。缺失、已删除或不属于当前账号的会话绝不通过准备接口重建。
  private func readHistory(_ id: String, checking turnID: String? = nil) async throws
    -> AgentHistorySnapshot
  {
    let generation = conversationGeneration
    let modern = try await usesVersionedHistory()
    try session.checkActive()
    guard generation == conversationGeneration, id == activeSessionID else {
      throw CancellationError()
    }
    let path = ["message", "agent", "sessions", id]
    if !modern {
      guard turnID == nil else { throw APIError.invalidResponse }
      let detail = try await session.request(
        APIEndpoint(path: path), as: AgentConversationHistory.self
      ).value
      return AgentHistorySnapshot(legacy: detail)
    }
    let ids = turnID.map { [$0] } ?? conversation.nextHistoryQuery()
    let endpoint = try APIEndpoint.agentHistory(sessionID: id, turnIDs: ids)
    let response = try await session.requestPayload(endpoint)
    return try AgentHistorySnapshot(
      response: response.value, requested: ids, allowsContinuation: response.canContinueAgentHistory
    )
  }

  /// 并行首发共用一次准备请求，只有仍属于发起会话的请求可以采用规范身份和实例。
  private func prepareStream(_ payload: [String: JSONValue], context: AgentConversationRunContext)
    async throws -> [String: JSONValue]
  {
    let modern = try await usesVersionedHistory()
    try session.checkActive()
    guard !isReadOnlySession else { throw APIError.forbidden }
    guard conversation.isRequestOpen(context) else { throw CancellationError() }
    if !modern { return payload }
    if conversation.displayEpoch == nil {
      let seed = activeSessionID
      let generation = conversationGeneration
      let task: Task<AgentHistorySnapshot, Error>
      if let preparing {
        task = preparing
      } else {
        let creating = newConversation
        task = Task { [session] in
          let endpoint =
            try creating
            ? APIEndpoint(
              path: ["message", "agent", "sessions", "prepare"], method: .post,
              body: JSONEncoder().encode(["session_id": seed]), responseContract: .payload,
              agentHistoryV2: true) : APIEndpoint.agentHistory(sessionID: seed, turnIDs: [])
          let response = try await session.requestPayload(endpoint)
          return try AgentHistorySnapshot(response: response.value, requested: [])
        }
        preparing = task
      }
      defer { if generation == conversationGeneration { preparing = nil } }
      let snapshot = try await task.value
      try session.checkActive()
      guard generation == conversationGeneration, conversation.isRequestOpen(context) else {
        throw CancellationError()
      }
      if conversation.displayEpoch == nil {
        guard seed == activeSessionID,
          canonicalSession(snapshot.detail.sessionID) == snapshot.detail.sessionID,
          acceptHistory(snapshot, requestedSessionID: seed)
        else { throw APIError.invalidResponse }
      }
    }
    guard !isReadOnlySession else { throw APIError.forbidden }
    return try conversation.beginHistoryTurn(payload, context: context, messages: &messages)
  }

  /// 结束本轮后台检查并保留本地输入，只有实际读取失败才展示重试入口。
  private func endReceiptChecks(readFailed: Bool = false) {
    historyRetryAvailable = readFailed
    processingRecoveryNeeded = false
    isRestoringProcessing = false
    processingCheckFailed = false
    if readFailed && feedback == nil {
      feedback = NativeAgentFeedback(isError: true, message: "读取会话记录失败。")
    }
    refreshActivity()
  }

  /// 读取规范历史模型，并发切换时只接受最后一次请求的响应。
  func openSession(
    _ requestedSessionID: String, silentOnFailure: Bool = false,
    traditional: (choiceID: String, turnID: String)? = nil
  ) async {
    let sessionID = canonicalSession(requestedSessionID)
    let isSameActiveSession = sessionID == activeSessionID
    if isSameActiveSession && isSending && !sendTasks.isEmpty && !messages.isEmpty
      && !recoveryRequired
    {
      feedback = nil
      return
    }
    if !isSameActiveSession {
      parkCurrentPendingRows()
      cancelTasks(invalidateConversation: true, clearParked: false)
      activeSessionID = sessionID
      isReadOnlySession = false
      conversation.invalidate(sessionID: sessionID)
      resumeParkedPendingRows(for: sessionID)
      recoveryRequired = false
      isRestoringProcessing = pendingStops.contains { owner, target in
        canonicalSession(target) == canonicalSession(sessionID)
          && pendingStopKnownProcessing[owner] == true
      }
      refreshActivity()
    }
    newConversation = false
    receiptAttempts = 0
    revokeProcessingPoll()
    let requestID = UUID()
    let expectedPresentation = presentationEpoch
    historyRequestID = requestID
    manualHistoryOwner = requestID
    isLoadingHistory = true
    let generation = conversationGeneration
    let revision = contentRevision
    defer {
      if manualHistoryOwner == requestID {
        manualHistoryOwner = nil
        isLoadingHistory = false
        refreshActivity()
        scheduleProcessingConfirmation()
      }
    }
    do {
      let snapshot = try await readHistory(sessionID, checking: traditional?.turnID)
      let detail = snapshot.detail
      guard historyRequestID == requestID, conversationGeneration == generation,
        contentRevision == revision, activeSessionID == sessionID, !Task.isCancelled
      else { return }
      if traditional != nil,
        !presentationActive || presentationEpoch != expectedPresentation
      {
        return
      }
      guard detail.resolves(requestedSessionID: sessionID) else { throw APIError.invalidResponse }
      guard sendTasks.isEmpty, !conversation.hasOpenRequests, pendingCallbacks.isEmpty,
        !isStoppingCurrentSession
      else { return }
      feedback = nil
      if !acceptHistory(snapshot, requestedSessionID: sessionID) {
        if historyVersion != true && !silentOnFailure {
          feedback = NativeAgentFeedback(isError: true, message: "读取会话记录失败。")
        }
      } else if let traditional, snapshot.hasUnknownReceipt, !detail.isProcessing {
        guard
          let command = conversation.resumeTraditionalChoice(
            choiceID: traditional.choiceID,
            turnID: traditional.turnID, snapshot: snapshot, messages: messages)
        else {
          feedback = NativeAgentFeedback(isError: true, message: "选择已变化，请核对会话记录。")
          return
        }
        feedback = nil
        launchAgentRequest(payload: command.payload, choice: command)
      }
    } catch {
      guard historyRequestID == requestID, conversationGeneration == generation,
        activeSessionID == sessionID, !Task.isCancelled
      else { return }
      historyRetryAvailable = true
      if !silentOnFailure { feedback = NativeAgentFeedback(isError: true, message: "读取会话记录失败。") }
    }
  }

  /// 安全提交权威详情，只有整份历史校验通过后才切换会话身份和更新消息；缺席的本地行按规则保留。
  @discardableResult
  private func acceptHistory(
    _ snapshot: AgentHistorySnapshot, requestedSessionID: String
  ) -> Bool {
    let detail = snapshot.detail
    let outcome = conversation.restoreSnapshot(
      snapshot, requestedSessionID: requestedSessionID, messages: &messages)
    guard outcome == .applied else {
      if historyVersion == true {
        receiptAttempts += 1
        if outcome != .ignored || receiptAttempts >= 4 { endReceiptChecks() }
      }
      return false
    }
    newConversation = false
    let resolvedID = detail.sessionID
    historyRetryAvailable = false
    rememberSessionAlias(detail, requestedSessionID: requestedSessionID)
    activeSessionID = resolvedID
    isReadOnlySession = !detail.access.canContinue(as: String(session.scope.userID))
    canContinueChannel =
      snapshot.allowsContinuation && !detail.isProcessing
      && detail.access.channel.map { !$0.isEmpty && $0 != "WebAgent" } == true
      && !detail.messages.isEmpty
    UserDefaults.standard.set(resolvedID, forKey: lastSessionStorageKey)
    contentRevision &+= 1
    recoveryRequired = false
    isRestoringProcessing = detail.isProcessing && !isReadOnlySession
    processingRecoveryNeeded = false
    processingCheckFailed = false
    // 处理中的有效快照中断连续失败，空闲且回执仍未提交时继续累计。
    if detail.isProcessing || !conversation.hasPendingTurns { receiptAttempts = 0 }
    if conversation.hasPendingTurns && !detail.isProcessing && !isReadOnlySession {
      receiptAttempts += 1
      if receiptAttempts >= 4 {
        endReceiptChecks()
      } else {
        processingRecoveryNeeded = true
      }
    }
    refreshActivity()
    return true
  }

  /// 限流和超时可恢复。其他客户端错误应由用户复核会话后再读。
  private func rejectedHistoryRead(_ error: Error) -> Bool {
    switch error as? APIError {
    case .notFound, .unauthorized, .forbidden, .invalidCredential: return true
    case .httpStatus(let status):
      return (400..<500).contains(status) && ![408, 429].contains(status)
    default: return false
    }
  }

  /// 首轮立即确认，运行中或失败后两秒再查，旧请求返回后释放查询资格。
  private func scheduleProcessingConfirmation() {
    guard processingPollOwner == nil, canConfirmProcessing else { return }
    do { try session.checkActive() } catch { return }
    let owner = UUID()
    let epoch = processingPollEpoch
    let generation = conversationGeneration
    let scope = session.scope
    processingPollOwner = owner
    processingPollTask = Task { [weak self] in
      guard let self else { return }
      defer {
        if self.processingPollOwner == owner {
          self.processingPollOwner = nil
          self.processingPollTask = nil
          // 取消等待的旧 Task 不能携带取消状态调用 checkActive，独立任务重新领取当前资格。
          Task { @MainActor [weak self] in
            self?.scheduleProcessingConfirmation()
          }
        }
      }
      while !Task.isCancelled {
        guard self.processingPollEpoch == epoch, self.conversationGeneration == generation,
          self.session.scope == scope, self.canConfirmProcessing
        else { return }
        do { try self.session.checkActive() } catch { return }
        let requestedSessionID = self.activeSessionID
        let revision = self.contentRevision
        let requestID = UUID()
        self.historyRequestID = requestID
        do {
          self.processingPollInFlight = true
          let snapshot = try await self.readHistory(requestedSessionID)
          let detail = snapshot.detail
          self.processingPollInFlight = false
          guard !Task.isCancelled, self.processingPollOwner == owner,
            self.processingPollEpoch == epoch, self.conversationGeneration == generation,
            self.session.scope == scope, self.activeSessionID == requestedSessionID,
            self.historyRequestID == requestID, self.contentRevision == revision,
            self.canConfirmProcessing
          else { return }
          guard detail.resolves(requestedSessionID: requestedSessionID) else {
            throw APIError.invalidResponse
          }
          if self.acceptHistory(snapshot, requestedSessionID: requestedSessionID),
            !detail.isProcessing, !self.processingRecoveryNeeded
          {
            await self.loadSessions()
            return
          }
        } catch {
          self.processingPollInFlight = false
          guard !Task.isCancelled, self.processingPollOwner == owner,
            self.processingPollEpoch == epoch, self.conversationGeneration == generation,
            self.activeSessionID == requestedSessionID, self.historyRequestID == requestID,
            self.contentRevision == revision, self.canConfirmProcessing
          else { return }
          do { try self.session.checkActive() } catch { return }
          self.receiptAttempts += 1
          if self.receiptAttempts >= 4 || self.rejectedHistoryRead(error) {
            self.endReceiptChecks(readFailed: !self.conversation.hasPendingTurns)
            return
          }
          self.processingCheckFailed = true
          self.refreshActivity()
        }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
      }
    }
  }

  /// 删除指定历史会话，同步释放对应内存暂存分支；当前会话被删除时创建新会话。
  fileprivate func deleteSession(_ item: NativeAgentSessionSummary) async {
    do {
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "sessions", item.sessionID], method: .delete)
      try await session.perform(endpoint)
      try session.checkActive()
      sessions.removeAll { $0.sessionID == item.sessionID }
      forgetDeletedPendingSession(item.sessionID)
      if canonicalSession(activeSessionID) == canonicalSession(item.sessionID) {
        startNewSession(keepPending: false)
      }
      feedback = NativeAgentFeedback(isError: false, message: "已删除会话。")
      if hasOlderSessions || isLoadingSessions { await loadSessions() }
    } catch {
      feedback = NativeAgentFeedback(isError: true, message: "删除会话失败。")
    }
  }

  /// 接续已打开的渠道快照。离页、切换会话或另一读取开始后不采用迟到的结果。
  func continueChannel() async -> Bool {
    guard presentationActive, isReadOnlySession, canContinueChannel, !isLoadingHistory, !isSending,
      let epoch = conversation.displayEpoch, let revision = conversation.displayRevision
    else { return false }
    let origin = activeSessionID
    let seed = "ios-" + UUID().uuidString.lowercased()
    let request = UUID()
    let presentation = presentationEpoch
    historyRequestID = request
    manualHistoryOwner = request
    isLoadingHistory = true
    feedback = nil
    defer {
      if manualHistoryOwner == request {
        manualHistoryOwner = nil
        isLoadingHistory = false
      }
    }
    let body: [String: JSONValue] = [
      "session_id": .string(seed),
      "continue_from": .object([
        "session_id": .string(origin), "display_epoch": .string(epoch),
        "display_revision": .string(revision),
      ]),
    ]
    do {
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "sessions", "prepare"], method: .post,
        body: JSONEncoder().encode(body), responseContract: .payload, agentHistoryV2: true)
      let response = try await session.requestPayload(endpoint)
      try session.checkActive()
      guard request == historyRequestID, presentation == presentationEpoch, !Task.isCancelled
      else { return false }
      let snapshot = try AgentHistorySnapshot(response: response.value, requested: [])
      let target = snapshot.detail.sessionID
      guard
        snapshot.isContinuation(
          seed: seed, userID: String(session.scope.userID), sourceEpoch: epoch),
        target != origin, canonicalSession(target) == target, parkedPendingRows[target] == nil
      else { throw APIError.invalidResponse }
      startNewSession(sessionID: target)
      return acceptHistory(snapshot, requestedSessionID: target)
    } catch {
      if request == historyRequestID, presentation == presentationEpoch, !Task.isCancelled {
        feedback = NativeAgentFeedback(isError: true, message: "暂时无法接续此对话，请重新读取后重试。")
        historyRetryAvailable = true
      }
      return false
    }
  }

  /// 新建会话时取消旧运行并清空历史请求归属；非删除场景保留未确认分支以便切回。
  func startNewSession(keepPending: Bool = true, sessionID: String? = nil) {
    if keepPending { parkCurrentPendingRows() }
    cancelTasks(invalidateConversation: true, clearParked: false)
    activeSessionID = sessionID ?? "ios-\(UUID().uuidString.prefix(12).lowercased())"
    conversation.invalidate(sessionID: activeSessionID)
    newConversation = true
    isReadOnlySession = false
    refreshActivity()
    recoveryRequired = false
    UserDefaults.standard.removeObject(forKey: lastSessionStorageKey)
    messages = []
    feedback = nil
    restoredDraft = nil
  }

  /// 停止当前任务，并拒绝已取消运行的后续回执；保留本会话未确认行归属以便后续同步。
  func stopCurrentTask() async {
    guard !isStoppingCurrentSession else { return }
    let stoppedSessionID = activeSessionID
    let stoppedScope = session.scope
    let owner = UUID()
    let lastKnownProcessing = isRestoringProcessing
    let pendingConfirmation = processingRecoveryNeeded
    pendingStops[owner] = stoppedSessionID
    pendingStopKnownProcessing[owner] = lastKnownProcessing
    cancelTasks(invalidateConversation: false, clearParked: false)
    isRestoringProcessing = lastKnownProcessing
    processingRecoveryNeeded = pendingConfirmation
    refreshActivity()
    let generation = conversationGeneration
    let requestID = historyRequestID
    var didConfirmCurrentStop = false
    defer {
      pendingStopKnownProcessing.removeValue(forKey: owner)
      if let target = pendingStops.removeValue(forKey: owner) {
        if session.scope == stoppedScope,
          canonicalSession(activeSessionID) == canonicalSession(target),
          !didConfirmCurrentStop
        {
          // 代次或手动读取已撤销结果时不采纳旧回执，撤销期间历史并重新确认真实后台。
          contentRevision &+= 1
          historyRequestID = UUID()
          revokeProcessingPoll()
          requireProcessingConfirmation()
        }
        refreshActivity()
        scheduleProcessingConfirmation()
      }
    }
    do {
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "sessions", stoppedSessionID, "stop"], method: .post)
      let result = try await session.request(endpoint, as: AgentConversationStopResult.self).value
      guard session.scope == stoppedScope, conversationGeneration == generation,
        historyRequestID == requestID, activeSessionID == stoppedSessionID,
        pendingStops[owner] != nil, !Task.isCancelled
      else { return }
      revokeProcessingPoll()
      contentRevision &+= 1
      historyRequestID = UUID()
      processingCheckFailed = false
      if result.stopped {
        isRestoringProcessing = false
        processingRecoveryNeeded = conversation.hasPendingTurns
        recoveryRequired = false
        didConfirmCurrentStop = true
        feedback = NativeAgentFeedback(isError: false, message: "已停止后台任务。")
      } else {
        // false 仅说明服务端此刻没有 worker；需重新读取详情，才能同步可能已完成的最终消息。
        requireProcessingConfirmation()
        feedback = NativeAgentFeedback(
          isError: false, message: "当前没有可停止的后台任务，正在确认最新会话记录。")
      }
    } catch {
      guard session.scope == stoppedScope, conversationGeneration == generation,
        activeSessionID == stoppedSessionID, pendingStops[owner] != nil,
        !Task.isCancelled
      else { return }
      requireProcessingConfirmation()
      feedback = NativeAgentFeedback(isError: true, message: "停止后台任务失败，正在确认任务状态。")
    }
  }

  /// 将用户消息加入唯一规范状态，再发起主流或追问短流。
  fileprivate func sendMessage(
    _ rawText: String,
    uploads: [NativeAgentUploadedAttachment],
    displayText: String? = nil,
    choiceSelection: JSONValue? = nil,
    originalMessageID: String? = nil
  ) {
    guard !isReadOnlySession else { return }
    guard !isStoppingCurrentSession else {
      feedback = NativeAgentFeedback(isError: true, message: "正在停止后台任务，请稍后发送。")
      return
    }
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty || !uploads.isEmpty else { return }

    revokeProcessingPoll()
    manualHistoryOwner = nil
    historyRequestID = UUID()
    contentRevision &+= 1
    feedback = nil

    let userAttachments = uploads.map {
      NativeAgentAttachmentItem(
        kind: $0.kind, url: $0.url, downloadURL: $0.downloadURL, name: $0.name,
        mimeType: $0.mimeType, size: $0.size, sha256: $0.sha256, ref: $0.ref,
        localPath: $0.localPath)
    }
    let userDisplay = displayText ?? (text.isEmpty ? "（已发送附件）" : text)
    let userID = UUID().uuidString
    messages.append(
      NativeAgentMessage(
        id: userID,
        isUser: true,
        content: userDisplay,
        tools: [],
        segments: userDisplay.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          ? [] : [.text(userDisplay)],
        attachments: userAttachments,
        choices: [],
        isProtected: false,
        choiceSelection: choiceSelection
      ))

    var payload: [String: JSONValue] = [
      "text": .string(text),
      "display_text": .string(userDisplay),
      "session_id": .string(activeSessionID),
      "echo_user": .bool(true),
    ]
    let imageRefs = uploads.filter { $0.kind == "image" }.map(\.ref)
    if !imageRefs.isEmpty {
      payload["images"] = .array(imageRefs.map(JSONValue.string))
    }
    let audioRefs = uploads.filter { $0.kind == "audio" }.map(\.ref)
    if !audioRefs.isEmpty {
      payload["audio_refs"] = .array(audioRefs.map(JSONValue.string))
    }
    let fileObjs: [JSONValue] = uploads.filter { $0.kind != "image" && $0.kind != "audio" }.map {
      u in
      var obj: [String: JSONValue] = ["ref": .string(u.ref)]
      if let n = u.name { obj["name"] = .string(n) }
      if let m = u.mimeType { obj["mime_type"] = .string(m) }
      if let s = u.size { obj["size"] = .number(Double(s)) }
      if let lp = u.localPath { obj["local_path"] = .string(lp) }
      obj["status"] = .string("ready")
      return .object(obj)
    }
    if !fileObjs.isEmpty { payload["files"] = .array(fileObjs) }
    if let choiceSelection { payload["choice_selection"] = choiceSelection }
    if let originalMessageID { payload["original_message_id"] = .string(originalMessageID) }

    launchAgentRequest(payload: payload, userUIID: userID)
  }

  /// 所有请求都先登记归属；响应头决定 ACK 或完整主流，不依赖发送时的忙碌状态。
  private func launchAgentRequest(
    payload: [String: JSONValue], userUIID: String? = nil,
    choice: AgentConversationFollowUp? = nil
  ) {
    let context: AgentConversationRunContext
    if let choice {
      guard
        let run = conversation.registerFollowUp(
          choice, assistantUIID: UUID().uuidString, messages: &messages)
      else { return }
      context = run
    } else {
      context = conversation.registerRequest(
        assistantUIID: UUID().uuidString, userUIID: userUIID, messages: &messages)
    }
    revokeProcessingPoll()
    historyRequestID = UUID()
    manualHistoryOwner = nil
    isLoadingHistory = false
    contentRevision &+= 1
    refreshActivity()
    sendTasks[context.runID] = Task { [weak self] in
      await self?.consumeAgentStream(payload: payload, context: context)
    }
  }

  /// 消费独立请求至明确终态；ACK 不收口其他主流，提前 EOF 交由归约器报告恢复。
  private func consumeAgentStream(
    payload: [String: JSONValue], context: AgentConversationRunContext
  ) async {
    var dispatched = false
    defer {
      sendTasks.removeValue(forKey: context.runID)
      if conversation.isCurrent(context) {
        if dispatched && conversation.hasPendingTurns {
          receiptAttempts = 0
          processingRecoveryNeeded = true
        }
        contentRevision &+= 1
        refreshActivity()
        protectedDeliveries = conversation.protectedDeliveries
        scheduleProcessingConfirmation()
      }
    }
    do {
      let body = try await prepareStream(payload, context: context)
      let versioned = body["client_turn_id"] != nil
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "stream"], method: .post,
        body: JSONEncoder().encode(body), responseContract: .eventStream,
        maximumResponseBytes: 8 * 1024 * 1024, timeout: 120, agentHistoryV2: versioned)
      dispatched = true
      let stream = try session.streamEvents(
        endpoint, extraHeaders: ["X-MoviePilot-Agent-Interaction": "1"])
      for try await event in stream {
        guard !Task.isCancelled, conversation.isCurrent(context) else { return }
        do {
          let previousSessionID = conversation.sessionID
          let result = try conversation.apply(
            eventName: event.event, data: Data(event.data.utf8), controlHeader: event.controlHeader,
            context: context, messages: &messages)
          if versioned && result == .recoveryRequired { throw APIError.invalidResponse }
          if result == .applied, previousSessionID != conversation.sessionID {
            sessionAliases.rememberAcceptedStart(
              previousSessionID: previousSessionID, sessionID: conversation.sessionID)
            migratePendingStopAliases()
            migrateParkedPendingAlias(
              from: previousSessionID, to: canonicalSession(conversation.sessionID))
          }
          contentRevision &+= 1
          publishConversationResult(result)
        } catch {
          if !conversation.isSteeringRequest(context) { requireProcessingConfirmation() }
          publishConversationResult(
            conversation.failRequest(
              message: "会话消息读取失败，请重新打开会话记录。", context: context, messages: &messages))
          recoveryRequired = true
          contentRevision &+= 1
        }
        activeSessionID = conversation.sessionID
        UserDefaults.standard.set(activeSessionID, forKey: lastSessionStorageKey)
        protectedDeliveries = conversation.protectedDeliveries
        refreshActivity()
        if !conversation.isRequestOpen(context) { break }
      }
      guard !Task.isCancelled, conversation.isCurrent(context) else { return }
      if conversation.isRequestOpen(context) {
        recoveryRequired = true
        if !conversation.isSteeringRequest(context) { requireProcessingConfirmation() }
      }
      publishConversationResult(conversation.finishRequest(context: context, messages: &messages))
      contentRevision &+= 1
      await loadSessions()
    } catch is CancellationError {
      return
    } catch {
      guard conversation.isCurrent(context), !Task.isCancelled else { return }
      if !dispatched {
        // 准备阶段失败说明请求从未到达服务端：纯文本消息撤回并还给输入框，只保留真正已有的未确认历史。
        if let draft = conversation.rollbackUnsentRequest(context: context, messages: &messages),
          !draft.isEmpty
        {
          restoreUnsentDraft(draft)
        } else {
          _ = conversation.failRequest(message: "", context: context, messages: &messages)
        }
        let reason = (error as? APIError)?.userVisibleDescription
        let text =
          reason.map { "消息未发送：\($0)" } ?? "未能确认会话版本，消息未发送，请稍后重试。"
        feedback = NativeAgentFeedback(isError: true, message: text)
        contentRevision &+= 1
        return
      }
      let text =
        (error as? APIError)?.userVisibleDescription
        ?? "智能助手连接中断，请检查服务状态或大模型配置。"
      if let apiError = error as? APIError, apiError.rejectsAgentInput,
        let rejected = conversation.rejectRequest(
          message: text, context: context, messages: &messages)
      {
        publishConversationResult(rejected)
        contentRevision &+= 1
        return
      }
      if conversation.isRequestOpen(context) {
        recoveryRequired = true
        if !conversation.isSteeringRequest(context) { requireProcessingConfirmation() }
      }
      publishConversationResult(
        conversation.failRequest(message: text, context: context, messages: &messages))
      contentRevision &+= 1
    }
  }

  /// 恢复未被接受的输入时合并尚未消费的草稿，避免并行失败互相覆盖。
  private func restoreUnsentDraft(_ draft: String) {
    guard !draft.isEmpty else { return }
    restoredDraft = restoredDraft.map { "\($0)\n\(draft)" } ?? draft
  }

  /// 发布归约器明确返回的用户反馈，保留原始失败原因；明确拒绝不进入回执轮询。
  private func publishConversationResult(_ result: AgentConversationApplyResult) {
    switch result {
    case .recoveryRequired:
      recoveryRequired = true
      requireProcessingConfirmation()
    case .feedback(let message, let isError):
      feedback = NativeAgentFeedback(isError: isError, message: message)
    case .rejected(let message, let draft):
      if let draft { restoreUnsentDraft(draft) }
      if !conversation.hasPendingTurns && !conversation.hasOpenRequests {
        processingRecoveryNeeded = false
        recoveryRequired = false
        historyRetryAvailable = false
      }
      feedback = NativeAgentFeedback(isError: true, message: message)
    case .applied, .ignored, .unhandled: break
    }
  }

  /// 离页暂停权威确认与秘密接收，普通后台流保留；再次展示后继续未完成的确认。
  func setProtectedPresentationActive(_ active: Bool) {
    if presentationActive != active {
      presentationActive = active
      presentationEpoch = UUID()
    }
    if !active { revokeProcessingPoll() }
    conversation.setProtectedPresentationActive(active)
    protectedDeliveries = conversation.protectedDeliveries
    if active {
      if conversation.hasPendingTurns {
        receiptAttempts = 0
        requireProcessingConfirmation()
      }
      scheduleProcessingConfirmation()
    }
  }

  /// 只为原选择提供复查入口，已准入的操作仅显示查看记录。
  fileprivate func choiceRecovery(_ id: String, messageID: String) -> AgentChoiceRecovery? {
    conversation.choiceRecovery(choiceID: id, messageUIID: messageID, messages: messages)
  }

  /// 复查只能由用户主动发起，读取或回调尚在进行时拒绝第二次点击。
  fileprivate func recoverChoice(_ id: String, messageID: String) async {
    guard presentationActive, !isSending, sendTasks.isEmpty, pendingCallbacks.isEmpty,
      manualHistoryOwner == nil, !isStoppingCurrentSession,
      let action = choiceRecovery(id, messageID: messageID)
    else { return }
    switch action {
    case .readOnly: await openSession(activeSessionID)
    case .verifyTurn(let turn): await openSession(activeSessionID, traditional: (id, turn))
    case .recheck:
      guard
        let transaction = conversation.beginChoiceRecheck(
          choiceID: id, messageUIID: messageID, messages: messages)
      else { return }
      await submitChoice(transaction)
    }
  }

  /// 选择回执由严格合同及本地事务领取单次效果，迟到响应不能写入新会话。
  fileprivate func triggerChoiceCallback(
    card: NativeAgentChoiceCard, button: NativeAgentChoiceButton, messageID: String
  ) async {
    guard !isReadOnlySession else { return }
    guard !isStoppingCurrentSession else {
      feedback = NativeAgentFeedback(isError: true, message: "正在停止后台任务，请稍后提交选择。")
      return
    }
    guard
      let transaction = conversation.beginCallback(
        choiceID: card.id, messageUIID: messageID, callbackData: button.callbackData)
    else { return }
    await submitChoice(transaction)
  }

  /// 首次点击与复查使用独立回调身份，只有校验通过后才可发出续流。
  private func submitChoice(_ transaction: AgentConversationCallbackTransaction) async {
    let messageID = transaction.messageUIID
    revokeProcessingPoll()
    historyRequestID = UUID()
    contentRevision &+= 1
    pendingCallbacks.insert(transaction.id)
    let callbackSessionID = activeSessionID
    let callbackGeneration = conversationGeneration
    let callbackPresentation = presentationEpoch
    var feedbackID: String?
    defer {
      conversation.cancelCallback(transaction: transaction)
      pendingCallbacks.remove(transaction.id)
      if conversationGeneration == callbackGeneration {
        if feedbackID != nil && conversation.hasPendingTurns { processingRecoveryNeeded = true }
        contentRevision &+= 1
        refreshActivity()
        scheduleProcessingConfirmation()
      }
    }
    let wireMessageID = messages.first(where: { $0.id == messageID })?.wireID ?? messageID
    do {
      let modern = try await usesVersionedHistory()
      guard conversationGeneration == callbackGeneration, activeSessionID == callbackSessionID,
        presentationEpoch == callbackPresentation, presentationActive, !Task.isCancelled
      else { return }
      var body: [String: JSONValue] = [
        "session_id": .string(callbackSessionID),
        "callback_data": .string(transaction.callbackData),
        "original_message_id": .string(wireMessageID),
      ]
      if modern {
        let id = UUID().uuidString.lowercased()
        body = try conversation.beginHistoryTurn(body, messages: &messages, clientID: id)
        feedbackID = id
      }
      let endpoint = try APIEndpoint(
        path: ["message", "agent", "callback"], method: .post, body: JSONEncoder().encode(body),
        responseContract: modern ? .payload : .envelope, agentHistoryV2: modern)
      let outcome: AgentConversationCallbackOutcome
      if let feedbackID {
        let response = try await session.requestPayload(endpoint).value
        guard conversationGeneration == callbackGeneration, activeSessionID == callbackSessionID,
          presentationEpoch == callbackPresentation, presentationActive, !Task.isCancelled
        else { return }
        outcome = try conversation.applyVersionedCallback(
          response, clientID: feedbackID, transaction: transaction, messages: &messages)
      } else {
        let result = try await session.request(endpoint, as: AgentConversationCallbackData.self)
          .value
        guard conversationGeneration == callbackGeneration, activeSessionID == callbackSessionID,
          presentationEpoch == callbackPresentation, presentationActive, !Task.isCancelled
        else { return }
        outcome = try conversation.applyCallback(
          result, transaction: transaction, messages: &messages)
      }
      switch outcome {
      case .followUp(let command):
        feedback = nil
        launchAgentRequest(payload: command.payload, choice: command)
      case .feedbackOnly: requireProcessingConfirmation()
      case .rejected:
        if activeSessionID == callbackSessionID {
          requireProcessingConfirmation()
          feedback = NativeAgentFeedback(isError: true, message: "选择回执与当前会话不一致，请重新读取会话记录。")
        }
      }
    } catch {
      conversation.cancelCallback(transaction: transaction)
      guard conversationGeneration == callbackGeneration, activeSessionID == callbackSessionID,
        !Task.isCancelled
      else { return }
      if let feedbackID, error is AgentHistoryFailure {
        conversation.finishHistoryTurn(feedbackID)
        feedback = NativeAgentFeedback(isError: true, message: "该选择未被接受，请重新读取会话记录。")
      } else if feedbackID != nil {
        feedback = NativeAgentFeedback(isError: true, message: "选择结果待确认，正在读取会话记录。")
      } else {
        feedback = NativeAgentFeedback(isError: true, message: "提交选择项失败，请稍后重试。")
      }
    }
  }
}

/// 原生智能助手页面，呈现常驻存储中的消息、历史、工具和附件，并提供语音输入与播放。
@MainActor
struct NativeAgentChatPage: View {
  let session: NativeSession

  @EnvironmentObject private var policyStore: NativeGlobalUserPolicyStore
  @Environment(\.colorScheme) private var colorScheme
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @ObservedObject private var store: NativeAgentChatStore
  @ObservedObject private var petStore: NativeAgentPetStore
  @StateObject private var audioBridge = NativeAgentAudioController()
  /// 页面由 UIKit 容器呈现，SwiftUI 环境里的场景状态可能仍是初始值。
  private var mediaActive: Bool { UIApplication.shared.applicationState == .active }
  @State private var attachmentRequest: UUID?
  @State private var draftText: String
  @State private var pendingUploads: [NativeAgentUploadedAttachment] = []
  @State private var isUploadingAttachment = false
  @State private var showsSessionsSheet = false
  @State private var showsPetPickerSheet = false
  @State private var pendingDeleteSession: NativeAgentSessionSummary?

  // 多模态输入与附件预览
  @StateObject private var systemPicker = NativeSystemPickerPresenter()
  @State private var previewImageItem: NativeAgentImagePreviewItem?
  @State private var shareFileItem: NativeAgentShareFileItem?
  @State private var downloadingAttachmentURL: String?

  private var activeSessionID: String { store.activeSessionID }
  private var messages: [NativeAgentMessage] { store.messages }
  private var sessions: [NativeAgentSessionSummary] { store.sessions }
  private var commands: [NativeAgentCommandItem] { store.commands }
  private var isSending: Bool { store.isSending }
  private var isLoadingInitialSession: Bool { store.isLoadingInitialSession }
  private var isLoadingSessions: Bool { store.isLoadingSessions }
  private var feedback: NativeAgentFeedback? { store.feedback }

  /// 初始化智能助手对话页；外部链接仅可预填输入草稿，绝不自动替用户发送消息。
  init(session: NativeSession, initialPrompt: String = "") {
    self.session = session
    _store = ObservedObject(wrappedValue: NativeAgentChatStore.shared(for: session))
    _petStore = ObservedObject(wrappedValue: NativeAgentPetStore.shared(for: session))
    _draftText = State(initialValue: initialPrompt)
  }

  var body: some View {
    ZStack {
      CinematicBackground()
      VStack(spacing: 0) {
        historyFeedback
        messageList
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 6) {
        if draftText.hasPrefix("/") && !matchedSlashCommands.isEmpty {
          slashSuggestStrip
            .padding(.horizontal, CinematicStyle.margin)
        }
        if !pendingUploads.isEmpty || audioBridge.isRecording || isUploadingAttachment {
          pendingAttachmentsStrip
            .padding(.horizontal, CinematicStyle.margin)
        }
        composerBar
          .padding(.horizontal, CinematicStyle.margin)
          .padding(.top, 2)
          .padding(.bottom, 10)
      }
    }
    .navigationTitle(petStore.effectivePet?.name ?? "智能助手")
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
    .nativeImmersiveHiddenTabBar()
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        if petStore.canShowFloatingAssistant {
          Button {
            showsPetPickerSheet = true
          } label: {
            Image(systemName: "sparkles")
          }
          .tint(.primary)
          .accessibilityLabel("更换助手形象")
          .accessibilityIdentifier("native-agent-pet-picker")
        }

        Button {
          startNewSession()
        } label: {
          Image(systemName: "square.and.pencil")
        }
        .tint(.primary)
        .accessibilityLabel("新建对话")
        .accessibilityIdentifier("native-agent-new")

        Button {
          showsSessionsSheet = true
          Task { await loadSessions() }
        } label: {
          Image(systemName: "clock.arrow.circlepath")
        }
        .tint(.primary)
        .accessibilityLabel("历史会话")
        .accessibilityIdentifier("native-agent-sessions")
      }
    }
    .sheet(
      isPresented: $showsPetPickerSheet,
      onDismiss: {
        showsPetPickerSheet = false
        NativeAgentPetWindowCoordinator.shared.refreshAfterModalDismissal()
      }
    ) {
      NativeAgentPetPickerSheet(session: session, petStore: petStore)
    }
    .onChange(of: petStore.canShowFloatingAssistant) { allowed in
      if !allowed {
        showsPetPickerSheet = false
      }
    }
    .sheet(isPresented: $showsSessionsSheet) {
      sessionsSheet
    }
    .sheet(item: $previewImageItem) { item in
      NativeAgentImagePreviewSheet(item: item)
    }
    .sheet(item: $shareFileItem) { item in
      NativeAgentActivityShareView(activityItems: [item.url])
    }
    .task {
      await store.loadBootstrap()
    }
    .onAppear {
      store.setProtectedPresentationActive(true)
    }
    .onChange(of: store.restoredDraft) { draft in
      guard let draft else { return }
      if draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        draftText = draft
      } else if draftText != draft {
        draftText += "\n\(draft)"
      }
      Task { @MainActor in
        if store.restoredDraft == draft { store.restoredDraft = nil }
      }
    }
    .onChange(of: activeSessionID) { _ in
      endMediaActions()
      previewImageItem = nil
      shareFileItem = nil
    }
    .onReceive(NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)) {
      _ in
      endMediaActions()
    }
    .onChange(of: messages) { rows in
      if let id = audioBridge.readingID,
        !rows.contains(where: { $0.id == id && $0.spokenReply == audioBridge.readingText })
      {
        audioBridge.stopPlayback()
      }
      if let item = audioBridge.playingItem,
        !rows.contains(where: { !$0.isProtected && $0.attachments.contains(item) })
      {
        audioBridge.stopPlayback()
      }
    }
    .onDisappear {
      store.setProtectedPresentationActive(false)
      systemPicker.cancelPendingPresentation()
      endMediaActions()
    }
  }

  /// 只呈现操作反馈、实际任务状态以及读取失败时的重试入口。
  @ViewBuilder private var historyFeedback: some View {
    let showsRecoveryActions = store.historyRetryAvailable && !isSending && !store.isLoadingHistory
    let status = store.processingStatus
    if feedback != nil || status != nil || showsRecoveryActions || store.isReadOnlySession {
      let accentColor: Color =
        if let feedback {
          feedback.isError ? NativeTheme.warning : NativeTheme.success
        } else {
          appearance.accentColor
        }
      let iconName: String =
        if let feedback {
          feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        } else {
          "arrow.triangle.2.circlepath"
        }
      let primaryMessage =
        feedback?.message
        ?? (store.isReadOnlySession && !store.canContinueChannel ? "此会话仅供查看，请新建对话后发送消息。" : nil)

      CinematicPanel(padding: 12, cornerRadius: 18, style: .subtle, showsShadow: false) {
        VStack(alignment: .leading, spacing: 10) {
          if primaryMessage != nil || status != nil {
            HStack(alignment: .top, spacing: 10) {
              Image(systemName: iconName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accentColor)
                .padding(.top, 1)
              VStack(alignment: .leading, spacing: 3) {
                if let primaryMessage {
                  Text(primaryMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("native-agent-feedback")
                }
                if let status {
                  Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("native-agent-processing-status")
                }
              }
              Spacer(minLength: 4)
              if feedback != nil {
                Button {
                  store.feedback = nil
                } label: {
                  Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
              }
            }
          }
          if showsRecoveryActions { reloadHistoryButton }
          if store.canContinueChannel {
            Button {
              Task {
                if await store.continueChannel() {
                  pendingUploads = []
                  draftText = ""
                }
              }
            } label: {
              Label("在此继续", systemImage: "arrow.turn.down.right")
                .font(.subheadline.weight(.semibold))
            }
            .disabled(store.isLoadingHistory)
            .accessibilityIdentifier("native-agent-continue-channel")
          } else if store.isReadOnlySession {
            Button {
              startNewSession()
            } label: {
              Label("新建对话", systemImage: "square.and.pencil")
                .font(.caption.weight(.semibold))
            }
            .accessibilityIdentifier("native-agent-new-writable-session")
          }
        }
      }
      .overlay {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.8)
          .allowsHitTesting(false)
      }
      .padding(.horizontal, CinematicStyle.margin)
      .padding(.top, 8)
    }
  }

  /// 加载失败时只重新读取，不重复提交原来的消息。
  private var reloadHistoryButton: some View {
    Button {
      Task { await openSession(activeSessionID) }
    } label: {
      Label("重新读取", systemImage: "arrow.clockwise")
        .font(.caption.weight(.semibold))
        .foregroundStyle(appearance.accentColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 36)
        .background(appearance.accentColor.opacity(0.14), in: Capsule())
        .overlay {
          Capsule()
            .strokeBorder(appearance.accentColor.opacity(0.32), lineWidth: 0.7)
        }
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("native-agent-reload-history")

  }

  /// 普通消息与受保护结果使用独立的展示路径。
  private var messageList: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if isLoadingInitialSession && messages.isEmpty && !isSending {
            NativeCardListSkeletonView(style: .chatBubbles)
              .transition(.opacity)
          } else if messages.isEmpty && !isSending {
            welcomeSection
          } else {
            ForEach(messages) { message in
              if message.isUser || message.hasVisibleContent {
                messageRow(message)
                  .id(message.id)
                  .accessibilityElement(children: .contain)
                  .accessibilityIdentifier("native-agent-message-\(message.wireID)")
              }
            }
          }
          ForEach(store.protectedDeliveries) { delivery in
            VStack(alignment: .leading, spacing: 8) {
              Label("受保护结果", systemImage: "lock.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativeTheme.warning)
              Text(verbatim: delivery.content)
                .font(.subheadline)
                .textSelection(.disabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(
              NativeTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 12)
            )
            .accessibilityIdentifier("native-agent-protected-\(delivery.id)")
          }
          if isSending {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small).tint(appearance.accentColor)
              Text(store.processingStatus ?? "思考中")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .id("native-agent-thinking")
          }
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.top, 14)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-agent-scroll")
      .onChange(of: messages.count) { _ in
        if let last = messages.last {
          withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(last.id, anchor: .bottom)
          }
        }
      }
      .onChange(of: messages.last?.content.count ?? 0) { _ in
        if isSending, let last = messages.last {
          proxy.scrollTo(last.id, anchor: .bottom)
        }
      }
    }
  }

  /// 撤销在途附件的交付资格，旧会话不能继续播音。
  private func endMediaActions() {
    attachmentRequest = nil
    downloadingAttachmentURL = nil
    audioBridge.stopAll()
  }

  // MARK: - 欢迎区与斜杠命令建议

  private var matchedSlashCommands: [NativeAgentCommandItem] {
    let prefix = draftText.trimmingCharacters(in: .whitespaces).lowercased()
    guard prefix.hasPrefix("/") else { return [] }
    return commands.filter { $0.command.lowercased().hasPrefix(prefix) }.prefix(8).map { $0 }
  }

  private var slashSuggestStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(matchedSlashCommands) { cmd in
          Button {
            draftText = cmd.command + " "
          } label: {
            VStack(alignment: .leading, spacing: 1) {
              Text(cmd.command)
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(appearance.accentColor)
              if !cmd.description.isEmpty {
                Text(cmd.description)
                  .font(.system(size: 10))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(
              NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(NativeTheme.chipBorder, lineWidth: 0.6)
            }
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private var welcomeSection: some View {
    VStack(spacing: 18) {
      VStack(spacing: 10) {
        ZStack {
          Circle()
            .fill(
              LinearGradient(
                colors: [appearance.accentColor.opacity(0.85), NativeTheme.pink.opacity(0.75)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
          Image(systemName: "text.bubble")
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(.white)
        }
        .frame(width: 66, height: 66)
        .shadow(color: appearance.accentColor.opacity(0.32), radius: 14, y: 6)

        Text("MoviePilot 智能助手")
          .font(.title3.bold())
          .foregroundStyle(.primary)
        Text("支持语音、图片、文件交互与工具调用，帮你搜索影视、订阅追剧、查看下载或触发整理。")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .padding(.top, 16)

      VStack(alignment: .leading, spacing: 10) {
        Text("快捷提问")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        ForEach(quickPrompts, id: \.self) { prompt in
          Button {
            sendMessage(prompt)
          } label: {
            CinematicPanel(padding: 12, cornerRadius: 18, style: .subtle, showsShadow: false) {
              HStack(spacing: 10) {
                Image(systemName: "text.bubble")
                  .font(.subheadline)
                  .foregroundStyle(NativeTheme.brand)
                Text(prompt)
                  .font(.subheadline)
                  .foregroundStyle(.primary)
                  .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.secondary)
              }
            }
          }
          .buttonStyle(.plain)
          .disabled(isSending)
        }
      }

      if !commands.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text("可用斜杠命令")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(commands.prefix(12)) { cmd in
                Button {
                  draftText = cmd.command + " "
                } label: {
                  NativeAdaptivePill(cmd.command, isSelected: false)
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
      }
    }
    .frame(maxWidth: .infinity)
  }

  // MARK: - 消息气泡（Markdown / 工具调用 / 附件图片音频文件 / 选择卡 / 敏感保护）

  @ViewBuilder
  /// 按消息角色呈现正文、工具、附件和选择卡。
  private func messageRow(_ message: NativeAgentMessage) -> some View {
    if message.isProtected {
      Text(verbatim: message.content).textSelection(.disabled)
    } else if message.isUser {
      HStack {
        Spacer(minLength: 44)
        VStack(alignment: .trailing, spacing: 6) {
          if !message.attachments.isEmpty {
            attachmentsBlock(message.attachments, isUser: true)
          }
          if !message.content.isEmpty {
            Text(message.content)
              .font(.subheadline)
              .foregroundStyle(
                NativeTheme.onAccentForeground(
                  for: appearance.accentColor, colorScheme: colorScheme)
              )
              .padding(.horizontal, 14)
              .padding(.vertical, 10)
              .background(
                appearance.accentColor,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
              )
              .textSelection(.enabled)
          }
        }
      }
    } else {
      HStack(alignment: .top, spacing: 10) {
        ZStack {
          Circle().fill(appearance.accentColor.opacity(0.18))
          Image(systemName: "text.bubble")
            .font(.caption.weight(.semibold))
            .foregroundStyle(appearance.accentColor)
        }
        .frame(width: 28, height: 28)

        CinematicPanel(padding: 13) {
          VStack(alignment: .leading, spacing: 10) {
            let segments = Self.renderableSegments(for: message)
            if !segments.isEmpty {
              VStack(alignment: .leading, spacing: 8) {
                ForEach(segments) { segment in
                  switch segment {
                  case .text(_, let content):
                    NativeAgentMarkdownView(markdown: content)
                  case .tool(_, let tool):
                    HStack(spacing: 7) {
                      if tool.status == "running" {
                        ProgressView().controlSize(.mini).tint(appearance.accentColor)
                      } else {
                        Image(
                          systemName: tool.status == "cancelled"
                            ? "stop.circle"
                            : (tool.status == "error"
                              ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        )
                        .font(.caption2)
                        .foregroundStyle(
                          tool.status == "cancelled"
                            ? .secondary
                            : (tool.status == "error" ? NativeTheme.danger : NativeTheme.success))
                      }
                      Text(tool.displayText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("native-agent-tool-\(tool.id)-\(tool.status)")
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(
                      NativeTheme.chipFill,
                      in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                  }
                }
              }
            } else if !message.content.isEmpty {
              NativeAgentMarkdownView(markdown: message.content)
            }

            if !message.attachments.isEmpty {
              attachmentsBlock(message.attachments, isUser: false)
            }

            if !message.choices.isEmpty {
              ForEach(message.choices) { card in
                choiceCardView(card, messageID: message.id)
              }
            }
            if let reply = message.spokenReply {
              let reading = audioBridge.readingID == message.id
              Button {
                guard mediaActive, (try? session.checkActive()) != nil,
                  messages.contains(where: { $0.id == message.id && $0.spokenReply == reply })
                else { return }
                attachmentRequest = nil
                downloadingAttachmentURL = nil
                audioBridge.toggleSpeech(reply, id: message.id)
              } label: {
                Label(
                  reading ? "停止朗读" : "朗读", systemImage: reading ? "stop.circle" : "speaker.wave.2"
                )
                .font(.caption.weight(.medium)).frame(minHeight: 32)
              }
              .buttonStyle(.plain).foregroundStyle(appearance.accentColor)
              .disabled(audioBridge.isRecording)
              .accessibilityIdentifier("native-agent-speak-\(message.wireID)")
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        Spacer(minLength: 14)
      }
    }
  }

  /// 渲染图片、语音音频与文档下载附件。
  private func attachmentsBlock(
    _ attachments: [NativeAgentAttachmentItem], isUser: Bool
  ) -> some View {
    VStack(alignment: isUser ? .trailing : .leading, spacing: 8) {
      ForEach(attachments) { att in
        if att.isImage {
          NativeAgentAttachmentImageTile(
            session: session,
            attachment: att,
            onTapImage: { uiImage in
              previewImageItem = NativeAgentImagePreviewItem(
                title: att.displayName, image: uiImage)
            }
          )
        } else if att.isAudio {
          let playing = audioBridge.playingItem == att
          Button {
            handleAttachment(att, play: true)
          } label: {
            HStack(spacing: 8) {
              if downloadingAttachmentURL == att.url {
                ProgressView().controlSize(.mini).tint(isUser ? .white : appearance.accentColor)
              } else {
                Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                  .font(.title3)
                  .foregroundStyle(isUser ? .white : appearance.accentColor)
              }
              VStack(alignment: .leading, spacing: 1) {
                Text(att.displayName)
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(isUser ? .white : .primary)
                  .lineLimit(1)
                Text(playing ? "播放中…" : "点击播放语音")
                  .font(.caption2)
                  .foregroundStyle(isUser ? .white.opacity(0.8) : .secondary)
              }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(
              isUser ? appearance.accentColor : NativeTheme.chipFill,
              in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
          .buttonStyle(.plain)
          .disabled(audioBridge.isRecording)
          .accessibilityLabel(att.displayName + (playing ? ", 播放中…" : ", 点击播放语音"))
          .accessibilityIdentifier("native-agent-audio-\(att.displayName)")
        } else {
          Button {
            handleAttachment(att, play: false)
          } label: {
            HStack(spacing: 9) {
              Image(systemName: "doc.fill")
                .font(.body)
                .foregroundStyle(isUser ? .white : NativeTheme.info)
              VStack(alignment: .leading, spacing: 2) {
                Text(att.displayName)
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(isUser ? .white : .primary)
                  .lineLimit(1)
                if let sizeText = att.formattedSize {
                  Text(sizeText)
                    .font(.caption2)
                    .foregroundStyle(isUser ? .white.opacity(0.75) : .secondary)
                }
              }
              Spacer(minLength: 6)
              if downloadingAttachmentURL == att.url {
                ProgressView().controlSize(.mini).tint(isUser ? .white : .primary)
              } else {
                Image(systemName: "arrow.down.circle")
                  .font(.subheadline)
                  .foregroundStyle(isUser ? .white : appearance.accentColor)
              }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(
              isUser ? appearance.accentColor : NativeTheme.chipFill,
              in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("native-agent-file-\(att.displayName)")
        }
      }
    }
  }

  /// 交互选择卡片（点击按钮触发 `POST /api/v1/message/agent/callback` 并派发续对话）。
  private func choiceCardView(_ card: NativeAgentChoiceCard, messageID: String) -> some View {
    let recovery = store.choiceRecovery(card.id, messageID: messageID)
    return VStack(alignment: .leading, spacing: 8) {
      if let title = card.title, !title.isEmpty {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
      }
      if !card.prompt.isEmpty {
        Text(card.prompt).font(.caption).foregroundStyle(.secondary)
      }
      if let selected = card.selectedLabel, !selected.isEmpty {
        HStack(spacing: 6) {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(NativeTheme.success)
          Text("已选择：\(selected)").font(.caption.weight(.semibold)).foregroundStyle(
            NativeTheme.success)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(NativeTheme.success.opacity(0.12), in: Capsule())
      }
      if let recovery {
        Button(recovery == .readOnly ? "查看最新记录" : "核对并继续") {
          Task { await store.recoverChoice(card.id, messageID: messageID) }
        }
        .disabled(store.isSending || store.isLoadingHistory)
        .accessibilityIdentifier("native-agent-recover-\(card.id)")
      } else if (card.selectedLabel ?? "").isEmpty && card.status != "selected" {
        let rows: [[NativeAgentChoiceButton]] =
          card.buttonRows.isEmpty ? card.buttons.map { [$0] } : card.buttonRows
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            HStack(spacing: 7) {
              ForEach(row, id: \.callbackData) { btn in
                Button {
                  Task {
                    await triggerChoiceCallback(card: card, button: btn, messageID: messageID)
                  }
                } label: {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(btn.label)
                      .font(.caption.weight(.semibold))
                      .foregroundStyle(appearance.accentColor)
                    if let desc = btn.description, !desc.isEmpty {
                      Text(desc).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 11).padding(.vertical, 8)
                  .background(
                    appearance.accentColor.opacity(0.11),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                  )
                  .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                      .strokeBorder(appearance.accentColor.opacity(0.32), lineWidth: 0.7)
                  }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("native-agent-choice-\(card.id)-\(btn.callbackData)")
              }
            }
          }
        }
      }
    }
    .padding(10)
    .background(NativeTheme.chipFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  // MARK: - 底部多模态输入栏

  private var pendingAttachmentsStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        if audioBridge.isRecording {
          HStack(spacing: 7) {
            Circle().fill(NativeTheme.danger).frame(width: 8, height: 8)
            Text("正在录音 \(audioBridge.recordingDurationText)")
              .font(.caption.monospacedDigit().weight(.semibold))
              .foregroundStyle(NativeTheme.danger)
            Button("取消") { audioBridge.cancelRecording() }
              .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
          }
          .padding(.horizontal, 11).padding(.vertical, 7)
          .background(NativeTheme.danger.opacity(0.12), in: Capsule())
        }
        if isUploadingAttachment {
          HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text("上传附件中…").font(.caption2).foregroundStyle(.secondary)
          }
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(NativeTheme.chipFill, in: Capsule())
        }
        ForEach(pendingUploads) { item in
          HStack(spacing: 6) {
            Image(
              systemName: item.kind == "image"
                ? "photo" : (item.kind == "audio" ? "waveform" : "doc")
            )
            .font(.caption2)
            .foregroundStyle(appearance.accentColor)
            Text(item.name ?? "附件")
              .font(.caption2.weight(.medium))
              .lineLimit(1)
              .frame(maxWidth: 120)
            Button {
              pendingUploads.removeAll { $0.ref == item.ref }
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("移除附件"))
          }
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(NativeTheme.chipFill, in: Capsule())
          .overlay { Capsule().strokeBorder(NativeTheme.chipBorder, lineWidth: 0.6) }
        }
      }
    }
  }

  private static let composerButtonFill = NativeTheme.adaptive(
    light: UIColor(white: 0.0, alpha: 0.08),
    dark: UIColor(white: 1.0, alpha: 0.16))
  private static let composerButtonBorder = NativeTheme.adaptive(
    light: UIColor(white: 0.0, alpha: 0.14),
    dark: UIColor(white: 1.0, alpha: 0.24))
  private static let composerButtonForeground = NativeTheme.adaptive(
    light: UIColor(white: 0.12, alpha: 0.94),
    dark: UIColor(white: 1.0, alpha: 0.94))
  private static let composerDisabledFill = NativeTheme.adaptive(
    light: UIColor(white: 0.0, alpha: 0.055),
    dark: UIColor(white: 1.0, alpha: 0.11))
  private static let composerDisabledBorder = NativeTheme.adaptive(
    light: UIColor(white: 0.0, alpha: 0.11),
    dark: UIColor(white: 1.0, alpha: 0.18))
  private static let composerDisabledForeground = NativeTheme.adaptive(
    light: UIColor(white: 0.18, alpha: 0.56),
    dark: UIColor(white: 1.0, alpha: 0.56))

  /// 在液态玻璃输入栏中渲染高对比度圆形按钮图标，保持视觉紧凑的同时保证 `>= 44×44pt` 触控热区。
  private func composerActionIcon(
    systemName: String,
    foreground: Color,
    background: Color,
    border: Color? = nil,
    symbolSize: CGFloat = 15,
    weight: Font.Weight = .semibold
  ) -> some View {
    Image(systemName: systemName)
      .font(.system(size: symbolSize, weight: weight))
      .foregroundStyle(foreground)
      .frame(width: 34, height: 34)
      .background(background, in: Circle())
      .overlay {
        if let border {
          Circle().strokeBorder(border, lineWidth: 0.6)
        }
      }
      .frame(minWidth: 44, minHeight: 44)
      .contentShape(Rectangle())
  }

  /// 只读渠道历史保留输入草稿，并通过明确的新建入口切换到当前账号的对话。
  private var composerBar: some View {
    let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    let canSend = !store.isReadOnlySession && (!trimmed.isEmpty || !pendingUploads.isEmpty)
    return HStack(spacing: 6) {
      Menu {
        Button {
          systemPicker.presentPhotoPicker(
            onSelectionStarted: {
              isUploadingAttachment = true
            },
            completion: { result in
              Task { await handleSelectedPhoto(result) }
            }
          )
        } label: {
          Label("发送图片", systemImage: "photo.on.rectangle")
        }
        Button {
          systemPicker.presentFilePicker(
            contentTypes: [.item],
            allowsMultipleSelection: false,
            asCopy: true,
            waitForMenuDismissal: true
          ) { urls in
            if let url = urls.first {
              Task { await handleImportedFile(url) }
            }
          }
        } label: {
          Label("发送文件", systemImage: "doc")
        }
      } label: {
        composerActionIcon(
          systemName: "plus",
          foreground: Self.composerButtonForeground,
          background: Self.composerButtonFill,
          border: Self.composerButtonBorder
        )
      }
      .tint(Self.composerButtonForeground)
      .accessibilityLabel("添加图片或文件")

      TextField(
        "输入消息或 / 命令…",
        text: $draftText,
        prompt: Text(isSending ? "输入内容可实时追问补充…" : "输入消息或 / 命令…").foregroundColor(.secondary)
      )
      .font(.subheadline)
      .foregroundStyle(.primary)
      .submitLabel(.send)
      .onSubmit {
        if canSend { sendMessage(draftText) }
      }
      .padding(.horizontal, 4)
      .padding(.vertical, 8)
      .accessibilityIdentifier("native-agent-input")

      Button {
        Task { await toggleVoiceRecording() }
      } label: {
        composerActionIcon(
          systemName: audioBridge.isRecording ? "waveform" : "mic.fill",
          foreground: audioBridge.isRecording ? .white : Self.composerButtonForeground,
          background: audioBridge.isRecording ? NativeTheme.danger : Self.composerButtonFill,
          border: audioBridge.isRecording ? nil : Self.composerButtonBorder
        )
      }
      .buttonStyle(.plain)
      .accessibilityLabel(audioBridge.isRecording ? "停止并发送语音" : "语音输入")

      if isSending && !canSend {
        Button {
          Task { await stopCurrentTask() }
        } label: {
          composerActionIcon(
            systemName: "stop.fill",
            foreground: NativeTheme.onAccentForeground(
              for: NativeTheme.danger, colorScheme: colorScheme),
            background: NativeTheme.danger,
            symbolSize: 13,
            weight: .bold
          )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("停止生成")
        .accessibilityIdentifier("native-agent-stop")
      } else {
        Button {
          sendMessage(draftText)
        } label: {
          composerActionIcon(
            systemName: "arrow.up",
            foreground: canSend
              ? NativeTheme.onAccentForeground(
                for: appearance.accentColor, colorScheme: colorScheme)
              : Self.composerDisabledForeground,
            background: canSend ? appearance.accentColor : Self.composerDisabledFill,
            border: canSend ? nil : Self.composerDisabledBorder,
            weight: .bold
          )
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .accessibilityLabel("发送消息")
        .accessibilityIdentifier("native-agent-send")
      }
    }
    .disabled(store.isReadOnlySession)
    .padding(.horizontal, 4)
    .padding(.vertical, 2)
    .modifier(NativeLiquidGlassPopoverSurface(cornerRadius: 28))
    .frame(maxWidth: 760)
  }

  // MARK: - 历史会话弹层

  /// 使用已有全局渐变弹窗呈现本地未确认对话和可继续翻页的服务端目录，支持左滑与显式按钮删除会话。
  private var sessionsSheet: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        let pendingOnly = store.pendingSessionIDs.filter { id in
          !sessions.contains { $0.sessionID == id }
        }
        List {
          if !pendingOnly.isEmpty {
            Section {
              ForEach(Array(pendingOnly.enumerated()), id: \.element) { idx, sessionID in
                Button {
                  showsSessionsSheet = false
                  Task { await openSession(sessionID) }
                } label: {
                  CinematicPanel(padding: 0) {
                    HStack(spacing: 10) {
                      Text("对话 \(idx + 1)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                      Spacer(minLength: 0)
                      Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary.opacity(0.55))
                    }
                    .padding(.horizontal, 15).padding(.vertical, 11)
                    .contentShape(Rectangle())
                  }
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 4, leading: CinematicStyle.margin, bottom: 4, trailing: CinematicStyle.margin))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("native-agent-pending-session-\(sessionID)")
              }
            }
          }

          if isLoadingSessions && sessions.isEmpty && pendingOnly.isEmpty {
            NativeCardListSkeletonView(count: 4, style: .groupedIconList, showsIcon: false)
              .transition(.opacity)
              .listRowInsets(EdgeInsets(top: 8, leading: CinematicStyle.margin, bottom: 8, trailing: CinematicStyle.margin))
              .listRowSeparator(.hidden)
              .listRowBackground(Color.clear)
          } else if sessions.isEmpty && pendingOnly.isEmpty && store.failedSessionPage == nil {
            CinematicPanel {
              VStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right")
                  .font(.largeTitle).foregroundStyle(.secondary)
                Text(L10n.text("暂无历史会话")).font(.headline)
              }
              .frame(maxWidth: .infinity, minHeight: 140)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: CinematicStyle.margin, bottom: 8, trailing: CinematicStyle.margin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
          } else if !sessions.isEmpty {
            Section {
              ForEach(sessions) { item in
                CinematicPanel(padding: 0) {
                  HStack(spacing: 6) {
                    Button {
                      showsSessionsSheet = false
                      Task { await openSession(item.sessionID) }
                    } label: {
                      HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                          Text(item.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                          Text(
                            item.access.canContinue(as: String(session.scope.userID))
                              ? "\(item.messageCount) 条消息" : "\(item.messageCount) 条消息 · 仅供查看"
                          )
                          .font(.caption)
                          .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if item.sessionID == activeSessionID {
                          NativeAdaptiveBadge("当前", tint: appearance.accentColor)
                        }
                      }
                      .padding(.leading, 15).padding(.vertical, 11)
                      .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive) {
                      pendingDeleteSession = item
                    } label: {
                      Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(NativeTheme.danger)
                        .frame(width: 30, height: 30)
                        .background(NativeTheme.danger.opacity(0.12), in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 6)
                    .accessibilityLabel(L10n.text("删除会话"))
                    .accessibilityIdentifier("native-agent-session-delete-\(item.sessionID)")
                  }
                }
                .contextMenu {
                  Button(role: .destructive) {
                    pendingDeleteSession = item
                  } label: {
                    Label(L10n.text("删除会话"), systemImage: "trash")
                  }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                  Button(role: .destructive) {
                    pendingDeleteSession = item
                  } label: {
                    Label(L10n.text("删除"), systemImage: "trash")
                  }
                }
                .listRowInsets(EdgeInsets(top: 5, leading: CinematicStyle.margin, bottom: 5, trailing: CinematicStyle.margin))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("native-agent-session-\(item.sessionID)")
              }
            }
          }

          if isLoadingSessions && !sessions.isEmpty {
            ProgressView().frame(maxWidth: .infinity, minHeight: 44)
              .listRowSeparator(.hidden)
              .listRowBackground(Color.clear)
          } else if store.hasOlderSessions || store.failedSessionPage != nil {
            Button(
              store.failedSessionPage != nil ? L10n.text("目录读取失败，重试") : L10n.text("查看更早会话")
            ) {
              Task { await store.loadSessions(older: store.failedSessionPage != 1) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("native-agent-sessions-next-page")
          }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("native-agent-sessions-scroll")
      }
      .navigationTitle("历史会话")
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            showsSessionsSheet = false
          } label: {
            Image(systemName: "xmark")
          }
          .tint(.primary)
          .accessibilityLabel("关闭")
          .accessibilityIdentifier("native-agent-sessions-close")
        }
      }
      .alert(
        "删除会话",
        isPresented: Binding(
          get: { pendingDeleteSession != nil }, set: { if !$0 { pendingDeleteSession = nil } }),
        presenting: pendingDeleteSession
      ) { item in
        Button("确认删除", role: .destructive) { Task { await deleteSession(item) } }
        Button("取消", role: .cancel) {}
      } message: { item in
        Text("确认删除会话「\(item.displayTitle)」吗？")
      }
    }
    .nativeGlassSheet()
    .nativeAdaptiveSheetSizing()
  }

  // MARK: - 代理至会话常驻 Store（关闭弹窗不中断正在运行的 SSE 流与历史消息状态）

  /// 从常驻存储刷新会话目录。
  private func loadSessions() async {
    await store.loadSessions()
  }

  /// 将历史选择交给常驻存储读取，页面不复制消息状态。
  private func openSession(_ sessionID: String, silentOnFailure: Bool = false) async {
    await store.openSession(sessionID, silentOnFailure: silentOnFailure)
  }

  /// 通过存储删除所选会话。
  private func deleteSession(_ item: NativeAgentSessionSummary) async {
    await store.deleteSession(item)
  }

  /// 关闭输入附件并让存储切换到新会话。
  private func startNewSession() {
    store.startNewSession()
    pendingUploads = []
    draftText = ""
  }

  /// 通过存储停止本次后台任务。
  private func stopCurrentTask() async {
    await store.stopCurrentTask()
  }

  /// 将输入和附件移交常驻存储发送。
  private func sendMessage(
    _ rawText: String,
    displayText: String? = nil,
    choiceSelection: JSONValue? = nil,
    originalMessageID: String? = nil
  ) {
    guard !store.isReadOnlySession else { return }
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    let uploads = pendingUploads
    guard !text.isEmpty || !uploads.isEmpty else { return }
    guard !store.isStoppingCurrentSession else {
      store.feedback = NativeAgentFeedback(isError: true, message: "正在停止后台任务，请稍后发送。")
      return
    }
    draftText = ""
    pendingUploads = []
    store.sendMessage(
      rawText,
      uploads: uploads,
      displayText: displayText,
      choiceSelection: choiceSelection,
      originalMessageID: originalMessageID
    )
  }

  /// 解析非啰嗦模式的工具汇总，例如 `（查询媒体 1 次，搜索站点 2 次）`。
  private static func parseToolSummary(
    _ message: String
  ) -> [(prefix: String, count: Int, suffix: String)]? {
    let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
    let inner: String
    if trimmed.hasPrefix("（") && trimmed.hasSuffix("）") {
      inner = String(trimmed.dropFirst().dropLast())
    } else if trimmed.hasPrefix("(") && trimmed.hasSuffix(")") {
      inner = String(trimmed.dropFirst().dropLast())
    } else {
      return nil
    }
    guard !inner.isEmpty else { return nil }
    guard let countRegex = try? NSRegularExpression(pattern: #"^(.*?\D)(\d+)(\D.*)$"#) else {
      return nil
    }
    let rawParts = inner.split(whereSeparator: { $0 == "，" || $0 == "," }).map {
      String($0).trimmingCharacters(in: .whitespaces)
    }
    guard !rawParts.isEmpty else { return nil }
    var parsed: [(prefix: String, count: Int, suffix: String)] = []
    for part in rawParts {
      let ns = part as NSString
      let range = NSRange(location: 0, length: ns.length)
      guard let match = countRegex.firstMatch(in: part, range: range), match.numberOfRanges == 4,
        let count = Int(ns.substring(with: match.range(at: 2)))
      else { return nil }
      parsed.append(
        (
          prefix: ns.substring(with: match.range(at: 1)),
          count: count,
          suffix: ns.substring(with: match.range(at: 3))
        ))
    }
    return parsed
  }

  /// 合并相邻非啰嗦工具汇总（对标 Web `mergeToolSummaries`）。
  private static func mergeToolSummaries(_ currentMessage: String, _ nextMessage: String) -> String?
  {
    guard let currentParts = parseToolSummary(currentMessage),
      let nextParts = parseToolSummary(nextMessage)
    else { return nil }
    var merged = currentParts
    var indexes: [String: Int] = [:]
    for (idx, part) in merged.enumerated() {
      indexes["\(part.prefix)\u{0}\(part.suffix)"] = idx
    }
    for part in nextParts {
      let key = "\(part.prefix)\u{0}\(part.suffix)"
      if let existingIdx = indexes[key] {
        merged[existingIdx].count += part.count
      } else {
        indexes[key] = merged.count
        merged.append(part)
      }
    }
    let joined = merged.map { "\($0.prefix)\($0.count)\($0.suffix)" }.joined(separator: "，")
    return "（\(joined)）"
  }

  /// 按事件顺序生成可渲染片段，自动合并相邻的非啰嗦工具汇总条目（对标 Web `getRenderableMessageSegments`）。
  private static func renderableSegments(
    for message: NativeAgentMessage
  ) -> [NativeAgentRenderableSegment] {
    var result: [NativeAgentRenderableSegment] = []
    for (index, segment) in message.segments.enumerated() {
      switch segment.kind {
      case .text(let content):
        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          result.append(.text(key: "text-\(index)", content: content))
        }
      case .tool(let toolIndex):
        guard toolIndex >= 0, toolIndex < message.tools.count else { continue }
        let tool = message.tools[toolIndex]
        if case .tool(let prevKey, var prevTool) = result.last,
          let mergedText = mergeToolSummaries(prevTool.message, tool.message)
        {
          prevTool.message = mergedText
          prevTool.status =
            (prevTool.status == "running" || tool.status == "running")
            ? "running"
            : ((prevTool.status == "error" || tool.status == "error") ? "error" : "done")
          result[result.count - 1] = .tool(key: prevKey, entry: prevTool)
        } else {
          result.append(.tool(key: "tool-\(tool.id)-\(index)", entry: tool))
        }
      }
    }
    return result
  }

  /// 点击交互选择卡片按钮 -> `POST /api/v1/message/agent/callback` -> 自动续发对话流。
  private func triggerChoiceCallback(
    card: NativeAgentChoiceCard, button: NativeAgentChoiceButton, messageID: String
  ) async {
    await store.triggerChoiceCallback(card: card, button: button, messageID: messageID)
  }

  // MARK: - 图片 / 文件 / 语音上传与下载

  /// 读取系统相册回传并压缩后的图片数据后上传，失败或空结果时及时复位上传状态。
  private func handleSelectedPhoto(_ result: Result<NativePickedPhoto, Error>) async {
    isUploadingAttachment = true
    defer { isUploadingAttachment = false }
    switch result {
    case .success(let photo):
      guard !photo.data.isEmpty else { return }
      await uploadAttachmentData(photo.data, fileName: photo.fileName, mimeType: photo.mimeType)
    case .failure:
      store.feedback = NativeAgentFeedback(isError: true, message: "读取相册图片失败。")
    }
  }

  /// 预检本地文件大小后上传，确保超限附件不会被部分读取后误报成功；`asCopy` 产生的临时副本在读取后清理。
  private func handleImportedFile(_ url: URL) async {
    isUploadingAttachment = true
    defer { isUploadingAttachment = false }
    let tempRoot = FileManager.default.temporaryDirectory.standardizedFileURL.path
    let isTemporaryCopy = url.standardizedFileURL.path.hasPrefix(tempRoot)
    defer {
      if isTemporaryCopy {
        try? FileManager.default.removeItem(at: url)
      }
    }
    let accessed = url.startAccessingSecurityScopedResource()
    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
    do {
      // 先读取文件元信息，超限时不把完整文件加载进内存，也不把前缀当成成功附件。
      let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
      guard values.isRegularFile == true, let fileSize = values.fileSize else {
        store.feedback = NativeAgentFeedback(isError: true, message: "无法读取所选附件。")
        return
      }
      guard AgentAttachmentContract.accepts(size: fileSize) else {
        store.feedback = NativeAgentFeedback(isError: true, message: "附件超过 32 MB，无法发送给智能助手。")
        return
      }
      let data = try Data(contentsOf: url)
      let mime =
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        ?? "application/octet-stream"
      await uploadAttachmentData(data, fileName: url.lastPathComponent, mimeType: mime)
    } catch {
      store.feedback = NativeAgentFeedback(isError: true, message: "读取本地文件失败。")
    }
  }

  /// 完成录音后按同一附件大小合同上传，失败时删除临时录音并提示用户。
  private func toggleVoiceRecording() async {
    if audioBridge.isRecording {
      guard let fileURL = audioBridge.finishRecording() else { return }
      isUploadingAttachment = true
      defer {
        isUploadingAttachment = false
        try? FileManager.default.removeItem(at: fileURL)
      }
      guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
        values.isRegularFile == true, let fileSize = values.fileSize
      else {
        store.feedback = NativeAgentFeedback(isError: true, message: "无法读取录音附件。")
        return
      }
      if !AgentAttachmentContract.accepts(size: fileSize) {
        store.feedback = NativeAgentFeedback(isError: true, message: "附件超过 32 MB，无法发送给智能助手。")
        return
      }
      if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
        await uploadAttachmentData(
          data, fileName: "voice_\(Int(Date().timeIntervalSince1970)).m4a", mimeType: "audio/mp4")
        if !pendingUploads.isEmpty && draftText.trimmingCharacters(in: .whitespaces).isEmpty {
          sendMessage("", displayText: "🎤 语音消息")
        }
      }
    } else {
      let ok = await audioBridge.startRecording()
      if !ok {
        store.feedback = NativeAgentFeedback(isError: true, message: "无法启动麦克风录音，请在系统设置中授权麦克风权限。")
      }
    }
  }

  /// 校验附件完整大小并检查服务端回执，避免部分数据被加入待发送列表。
  private func uploadAttachmentData(_ data: Data, fileName: String, mimeType: String) async {
    guard AgentAttachmentContract.accepts(size: data.count) else {
      store.feedback = NativeAgentFeedback(
        isError: true,
        message: data.isEmpty ? "无法读取所选附件。" : "附件超过 32 MB，无法发送给智能助手。")
      return
    }
    do {
      let ep = try APIEndpoint(path: ["message", "agent", "upload"], method: .post, timeout: 60)
      let uploaded = try await session.uploadMultipart(
        ep,
        fieldName: "file",
        fileName: fileName,
        mimeType: mimeType,
        fileData: data,
        formFields: ["session_id": activeSessionID],
        as: NativeAgentUploadedAttachment.self
      ).value
      guard uploaded.size == nil || uploaded.size == data.count,
        uploaded.sha256 == nil || uploaded.sha256 == AgentAttachmentContract.sha256Hex(data)
      else {
        throw APIError.invalidResponse
      }
      pendingUploads.append(uploaded)
    } catch {
      store.feedback = NativeAgentFeedback(isError: true, message: "上传附件「\(fileName)」失败。")
    }
  }

  /// 通过受保护同源资源端点取回附件，使用与上传相同的 32 MB 上限拒绝超限响应。
  private func fetchAttachmentBytes(_ att: NativeAgentAttachmentItem) async throws -> Data {
    let rawURL = att.downloadURL?.isEmpty == false ? (att.downloadURL ?? att.url) : att.url
    guard let fileID = AgentAttachmentContract.fileID(rawURL, server: session.instance.address)
    else {
      throw APIError.invalidEndpoint
    }
    let ep = try APIEndpoint(
      path: ["message", "agent", "file", fileID],
      responseContract: .payload,
      maximumResponseBytes: AgentAttachmentContract.maximumBytes)
    let data = try await session.requestResourcePayload(ep).value
    if !AgentAttachmentContract.matches(data, attachment: att) {
      throw APIError.invalidResponse
    }
    return data
  }

  /// 按点击时的会话和附件元数据校验结果，旧请求不能顶替新请求。
  private func handleAttachment(_ att: NativeAgentAttachmentItem, play: Bool) {
    guard mediaActive, !audioBridge.isRecording else { return }
    if play && audioBridge.playingItem == att {
      audioBridge.stopPlayback()
      return
    }
    let owner = UUID()
    let sessionID = activeSessionID
    attachmentRequest = owner
    downloadingAttachmentURL = att.url
    Task {
      defer {
        if attachmentRequest == owner {
          attachmentRequest = nil
          downloadingAttachmentURL = nil
        }
      }
      do {
        let data = try await fetchAttachmentBytes(att)
        try session.checkActive()
        guard attachmentRequest == owner, activeSessionID == sessionID, mediaActive,
          !audioBridge.isRecording,
          messages.contains(where: { !$0.isProtected && $0.attachments.contains(att) })
        else { return }
        if play {
          try audioBridge.playAudioData(data, attachment: att)
        } else {
          shareFileItem = try NativeAgentShareFileItem(data: data, name: att.displayName)
        }
      } catch {
        guard attachmentRequest == owner, activeSessionID == sessionID else { return }
        store.feedback = NativeAgentFeedback(
          isError: true, message: play ? "加载语音附件失败。" : "下载附件失败。")
      }
    }
  }

  /// 按当前全局资源搜索开关返回快捷提问提示词，关闭资源搜索时替换涉及站点的示例。
  private var quickPrompts: [String] {
    [
      "看看我当前有哪些正在下载的任务",
      "列出我最近添加的订阅状态",
      "搜索最近热门的高分科幻电影",
      policyStore.isResourceSearchEnabled ? "检查站点连通性与今日整理记录" : "查看今日整理记录与媒体库状态",
    ]
  }
}

// MARK: - 原生 Markdown 与代码块渲染视图

/// 使用原生文本、表格和代码块渲染助手 Markdown。
private struct NativeAgentMarkdownView: View {
  let markdown: String
  @Environment(\.colorScheme) private var colorScheme

  /// 为解析后的 Markdown 块提供稳定位置身份。
  private struct IndexedBlock: Identifiable {
    let id: Int
    let block: AgentMarkdownBlock
  }

  private var blocks: [IndexedBlock] {
    AgentMarkdownParser.parse(markdown).enumerated().map {
      IndexedBlock(id: $0.offset, block: $0.element)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(blocks) { item in
        switch item.block {
        case .text(let raw):
          VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(raw.components(separatedBy: .newlines).enumerated()), id: \.offset) {
              _, line in
              markdownLineView(line)
            }
          }
        case .code(let lang, let code):
          VStack(alignment: .leading, spacing: 0) {
            HStack {
              Text(lang.isEmpty ? "CODE" : lang.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
              Spacer()
              Button {
                UIPasteboard.general.string = code
              } label: {
                Label("复制", systemImage: "doc.on.doc")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(NativeTheme.brand)
              }
              .buttonStyle(.plain)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(NativeTheme.chipFill)
            ScrollView(.horizontal, showsIndicators: false) {
              Text(code)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(10)
            }
          }
          .background(
            NativeTheme.fieldFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(NativeTheme.fieldBorder, lineWidth: 0.6)
          }
        case .table(let table):
          markdownTableView(table)
        }
      }
    }
  }

  /// 原生玻璃 GFM 表格卡片：支持横向滚动、列对齐、平滑整行表头、斑马纹与单元格内联 Markdown，仅外框保留圆角避免单元格出现独立圆角伪影。
  private func markdownTableView(_ table: AgentMarkdownTable) -> some View {
    let dividerColor = Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.11)
    let headerFill = Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
    let zebraColor = Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.03)
    let columnCount = max(
      table.headers.count,
      table.rows.map(\.count).max() ?? 0
    )
    return ScrollView(.horizontal, showsIndicators: true) {
      Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
        GridRow {
          ForEach(0..<columnCount, id: \.self) { colIndex in
            let header = table.headers.indices.contains(colIndex) ? table.headers[colIndex] : ""
            let alignment =
              table.alignments.indices.contains(colIndex)
              ? table.alignments[colIndex] : .leading
            inlineMarkdownText(header)
              .font(.caption.weight(.semibold))
              .foregroundStyle(.primary)
              .multilineTextAlignment(textAlignment(for: alignment))
              .frame(
                minWidth: 56,
                maxWidth: 220,
                alignment: frameAlignment(for: alignment)
              )
              .fixedSize(horizontal: false, vertical: true)
              .padding(.horizontal, 10)
              .padding(.vertical, 9)
              .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: frameAlignment(for: alignment)
              )
              .background { Rectangle().fill(headerFill) }
              .overlay(alignment: .trailing) {
                if colIndex < columnCount - 1 {
                  Rectangle().fill(dividerColor).frame(width: 0.5)
                }
              }
          }
        }

        ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
          Rectangle()
            .fill(dividerColor)
            .frame(height: 0.5)
          GridRow {
            ForEach(0..<columnCount, id: \.self) { colIndex in
              let cell = row.indices.contains(colIndex) ? row[colIndex] : ""
              let alignment =
                table.alignments.indices.contains(colIndex)
                ? table.alignments[colIndex] : .leading
              let rowFill = rowIndex.isMultiple(of: 2) ? Color.clear : zebraColor
              inlineMarkdownText(cell)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.92))
                .multilineTextAlignment(textAlignment(for: alignment))
                .textSelection(.enabled)
                .frame(
                  minWidth: 56,
                  maxWidth: 220,
                  alignment: frameAlignment(for: alignment)
                )
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(
                  maxWidth: .infinity,
                  maxHeight: .infinity,
                  alignment: frameAlignment(for: alignment)
                )
                .background { Rectangle().fill(rowFill) }
                .overlay(alignment: .trailing) {
                  if colIndex < columnCount - 1 {
                    Rectangle().fill(dividerColor).frame(width: 0.5)
                  }
                }
            }
          }
        }
      }
    }
    .background {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(NativeTheme.fieldFill)
    }
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(NativeTheme.fieldBorder, lineWidth: 0.6)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("native-agent-markdown-table")
  }

  /// 将 Markdown 列对齐转换为容器对齐方式。
  private func frameAlignment(for alignment: AgentMarkdownColumnAlignment) -> Alignment {
    switch alignment {
    case .leading: .leading
    case .center: .center
    case .trailing: .trailing
    }
  }

  /// 将 Markdown 列对齐转换为文本对齐方式。
  private func textAlignment(for alignment: AgentMarkdownColumnAlignment) -> TextAlignment {
    switch alignment {
    case .leading: .leading
    case .center: .center
    case .trailing: .trailing
    }
  }

  @ViewBuilder
  /// 将单行 Markdown 转换为原生文本视图。
  private func markdownLineView(_ raw: String) -> some View {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty {
      Spacer().frame(height: 3)
    } else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
      Rectangle()
        .fill(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12))
        .frame(height: 0.6)
        .padding(.vertical, 4)
    } else if trimmed.hasPrefix("#### ") {
      inlineMarkdownText(String(trimmed.dropFirst(5)))
        .font(.footnote.bold())
        .foregroundStyle(.primary)
    } else if trimmed.hasPrefix("### ") {
      inlineMarkdownText(String(trimmed.dropFirst(4)))
        .font(.subheadline.bold())
        .foregroundStyle(.primary)
    } else if trimmed.hasPrefix("## ") {
      inlineMarkdownText(String(trimmed.dropFirst(3)))
        .font(.headline)
        .foregroundStyle(.primary)
    } else if trimmed.hasPrefix("# ") {
      inlineMarkdownText(String(trimmed.dropFirst(2)))
        .font(.title3.bold())
        .foregroundStyle(.primary)
    } else if trimmed.hasPrefix("> ") {
      HStack(alignment: .top, spacing: 8) {
        RoundedRectangle(cornerRadius: 2).fill(NativeTheme.brand).frame(width: 3)
        inlineMarkdownText(String(trimmed.dropFirst(2)))
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
      HStack(alignment: .top, spacing: 6) {
        Text("•").font(.subheadline.bold()).foregroundStyle(NativeTheme.brand)
        inlineMarkdownText(String(trimmed.dropFirst(2)))
          .font(.subheadline)
          .foregroundStyle(.primary)
      }
    } else {
      inlineMarkdownText(raw)
        .font(.subheadline)
        .foregroundStyle(.primary)
    }
  }

  /// 解析行内富文本并保留原始空白。
  private func inlineMarkdownText(_ raw: String) -> Text {
    if let attr = try? AttributedString(
      markdown: raw,
      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    {
      return Text(attr)
    }
    return Text(raw)
  }
}

// MARK: - 附件图片加载组件与全屏预览 / 分享

/// 消息附件缩略图按实例与用户缓存原始帧源，点击后交给原生预览播放。
@MainActor
private struct NativeAgentAttachmentImageTile: View {
  let session: NativeSession
  let attachment: NativeAgentAttachmentItem
  let onTapImage: (NativeImageAsset) -> Void

  private static let memoryCache: NSCache<NSString, NativeImageAsset> = {
    let cache = NSCache<NSString, NativeImageAsset>()
    cache.totalCostLimit = 24 * 1024 * 1024
    return cache
  }()

  /// 共享 URL 在不同实例或用户下可能对应不同附件。
  private var cacheKey: String {
    "\(session.scope)|\(attachment.url)|\(attachment.size ?? 0)|\(attachment.sha256 ?? "")"
  }
  private let tileSize = CGSize(width: 200, height: 140)

  @State private var image: NativeImageAsset?
  @State private var loading = false

  var body: some View {
    let resolvedImage = image ?? Self.memoryCache.object(forKey: cacheKey as NSString)
    Group {
      if let resolvedImage {
        Button {
          onTapImage(resolvedImage)
        } label: {
          NativeImageView(asset: resolvedImage)
            .frame(width: tileSize.width, height: tileSize.height)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.displayName)
        .accessibilityIdentifier("native-agent-image-\(attachment.displayName)")
      } else {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(NativeTheme.chipFill)
          .frame(width: tileSize.width, height: tileSize.height)
          .overlay {
            if loading {
              NativeSkeletonBlock(
                width: tileSize.width,
                height: tileSize.height,
                cornerRadius: 12
              )
              .nativeSkeletonShimmer()
            } else {
              Image(systemName: "photo").foregroundStyle(.secondary)
            }
          }
      }
    }
    .frame(width: tileSize.width, height: tileSize.height)
    .task(id: cacheKey) { await load() }
  }

  /// 按实例和用户隔离附件缓存，离开或切换附件后忽略迟到响应。
  private func load() async {
    if let cached = Self.memoryCache.object(forKey: cacheKey as NSString) {
      image = cached
      return
    }
    image = nil
    loading = true
    defer { loading = false }
    if let fileID = AgentAttachmentContract.fileID(
      attachment.url, server: session.instance.address),
      let ep = try? APIEndpoint(
        path: ["message", "agent", "file", fileID],
        responseContract: .payload,
        maximumResponseBytes: AgentAttachmentContract.maximumBytes),
      let data = try? await session.requestResourcePayload(ep).value,
      !Task.isCancelled,
      AgentAttachmentContract.matches(data, attachment: attachment),
      let img = NativeImageAsset(data: data, limit: 1200)
    {
      Self.memoryCache.setObject(img, forKey: cacheKey as NSString, cost: img.cost)
      image = img
    }
  }
}

/// 原生预览保留完整图片帧源，避免从列表进入时退回静态快照。
private struct NativeAgentImagePreviewItem: Identifiable {
  let id = UUID()
  let title: String
  let image: NativeImageAsset
}

/// 全屏附件预览复用图片播放器，并以首帧执行系统保存操作。
@MainActor
private struct NativeAgentImagePreviewSheet: View {
  let item: NativeAgentImagePreviewItem
  @Environment(\.dismiss) private var dismiss
  @State private var saved = false

  /// 图片保留完整适配范围，背景和关闭、保存按钮沿用全局原生弹窗样式。
  var body: some View {
    NavigationStack {
      ZStack {
        CinematicBackground()
        NativeImageView(asset: item.image, contentMode: .fit)
          .padding()
      }
      .navigationTitle(item.title)
      .navigationBarTitleDisplayMode(.inline)
      .nativeTopNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("关闭") { dismiss() }
            .tint(.primary)
            .accessibilityIdentifier("native-agent-image-close")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button(saved ? "已保存" : "保存相册") {
            UIImageWriteToSavedPhotosAlbum(item.image.firstFrame, nil, nil, nil)
            saved = true
          }
          .tint(.primary)
          .disabled(saved)
        }
      }
    }
    .nativeGlassSheet()
  }
}

/// 保存一次系统分享使用的临时文件。
private final class NativeAgentShareFileItem: Identifiable {
  let id = UUID()
  let url: URL

  /// 每次分享独立落盘，避免同名文件相互覆盖。
  init(data: Data, name: String) throws {
    let directory = URL.cachesDirectory.appendingPathComponent("AgentDownloads/\(id.uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    url = directory.appendingPathComponent(AgentAttachmentContract.exportName(name))
    do { try data.write(to: url, options: .atomic) } catch {
      try? FileManager.default.removeItem(at: directory)
      throw error
    }
  }

  /// 分享面板释放后仅移除本次临时目录。
  deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

/// 桥接系统文件分享面板。
private struct NativeAgentActivityShareView: UIViewControllerRepresentable {
  let activityItems: [Any]

  /// 创建系统分享控制器并提供本地文件。
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
  }

  /// 分享内容在创建时确定，无需增量更新控制器。
  func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 原生录音与 TTS 语音播放控制器

/// 管理录音和语音播放的系统资源生命周期。
@MainActor
private final class NativeAgentAudioController: NSObject, ObservableObject, AVAudioPlayerDelegate,
  AVSpeechSynthesizerDelegate
{
  @Published var isRecording = false
  @Published var recordingSeconds = 0
  @Published var playingItem: NativeAgentAttachmentItem?
  @Published var readingID: String?
  private(set) var readingText: String?
  private let speech = AVSpeechSynthesizer()
  private var utterance: AVSpeechUtterance?

  private var recorder: AVAudioRecorder?
  private var recordingURL: URL?
  private var recordingTimer: Timer?
  private var player: AVAudioPlayer?

  var recordingDurationText: String {
    let m = recordingSeconds / 60
    let s = recordingSeconds % 60
    return String(format: "%02d:%02d", m, s)
  }

  /// 申请麦克风权限并启动临时音频录制。
  func startRecording() async -> Bool {
    stopPlayback()
    let audioSession = AVAudioSession.sharedInstance()
    let granted: Bool = await withCheckedContinuation { cont in
      audioSession.requestRecordPermission { ok in cont.resume(returning: ok) }
    }
    guard granted else { return false }
    do {
      try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
      try audioSession.setActive(true)
      let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
      let url = dir.appendingPathComponent("agent_voice_\(UUID().uuidString).m4a")
      let settings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVSampleRateKey: 24000,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
      ]
      let rec = try AVAudioRecorder(url: url, settings: settings)
      rec.record()
      recorder = rec
      recordingURL = url
      recordingSeconds = 0
      isRecording = true
      recordingTimer?.invalidate()
      recordingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.recordingSeconds += 1 }
      }
      return true
    } catch {
      return false
    }
  }

  /// 结束录制并返回本次音频文件。
  func finishRecording() -> URL? {
    recordingTimer?.invalidate()
    recordingTimer = nil
    recorder?.stop()
    recorder = nil
    isRecording = false
    let url = recordingURL
    recordingURL = nil
    return url
  }

  /// 放弃本次录音并清理临时文件。
  func cancelRecording() {
    if let url = finishRecording() {
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// 使用已下载音频开始播放并记录附件身份。
  func playAudioData(_ data: Data, attachment: NativeAgentAttachmentItem) throws {
    stopPlayback()
    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    try AVAudioSession.sharedInstance().setActive(true)
    let p = try AVAudioPlayer(data: data)
    p.delegate = self
    guard p.play() else { throw APIError.invalidResponse }
    player = p
    playingItem = attachment
  }

  /// 只朗读普通回复，重复点击停止，切换消息先释放附件播放。
  func toggleSpeech(_ text: String, id: String) {
    let stopping = readingID == id
    stopPlayback()
    guard !stopping, !isRecording else { return }
    let line = AVSpeechUtterance(string: text)
    line.voice = AVSpeechSynthesisVoice(language: "zh-CN")
    speech.delegate = self
    speech.usesApplicationAudioSession = false
    readingID = id
    readingText = text
    utterance = line
    speech.speak(line)
  }

  /// 按实际话语对象核对回调，迟到的结束通知不影响下一条回复。
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    let identity = ObjectIdentifier(utterance)
    Task { @MainActor in
      if let current = self.utterance, ObjectIdentifier(current) == identity { self.stopPlayback() }
    }
  }

  /// 系统取消同样需要清除当前话语状态。
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) {
    speechSynthesizer(synthesizer, didFinish: utterance)
  }

  /// 停止播放并清空正在播放的附件身份。
  func stopPlayback() {
    player?.stop()
    player = nil
    playingItem = nil
    utterance = nil
    readingID = nil
    readingText = nil
    speech.stopSpeaking(at: .immediate)
  }

  /// 结束录音与播放，释放页面持有的音频资源。
  func stopAll() {
    cancelRecording()
    stopPlayback()
  }

  /// 音频播放结束后在主线程更新界面状态。
  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    let identity = ObjectIdentifier(player)
    Task { @MainActor in
      if let current = self.player, ObjectIdentifier(current) == identity { self.stopPlayback() }
    }
  }
}

// MARK: - 模型定义

/// 存储页面当前需要展示的操作反馈。
private struct NativeAgentFeedback {
  let isError: Bool
  let message: String
}

/// 页面别名直接引用 Core 规范模型，不维护第二份可写展示投影。
private typealias NativeAgentToolEntry = AgentConversationTool
private typealias NativeAgentMessageSegment = AgentConversationSegment
private typealias NativeAgentAttachmentItem = AgentConversationAttachment
private typealias NativeAgentChoiceButton = AgentConversationChoiceButton
private typealias NativeAgentChoiceCard = AgentConversationChoice
private typealias NativeAgentMessage = AgentConversationMessage

/// 页面渲染时临时合并的片段，不参与历史读写。
private enum NativeAgentRenderableSegment: Identifiable {
  case text(key: String, content: String)
  case tool(key: String, entry: NativeAgentToolEntry)

  var id: String {
    switch self {
    case .text(let key, _): key
    case .tool(let key, _): key
    }
  }
}

/// 保留上传响应的引用、下载地址和完整元数据。
private struct NativeAgentUploadedAttachment: Decodable, Sendable, Identifiable {
  var id: String { ref }
  let ref: String
  let kind: String
  let url: String
  let downloadURL: String?
  let name: String?
  let mimeType: String?
  let size: Int?
  let localPath: String?
  let sha256: String?

  /// 映射响应字段与原生属性名。
  private enum CodingKeys: String, CodingKey {
    case ref, kind, url, name, size, sha256
    case downloadURL = "download_url"
    case mimeType = "mime_type"
    case localPath = "local_path"
  }
}

/// 表示服务端提供的一条助手命令。
private struct NativeAgentCommandItem: Decodable, Sendable, Identifiable {
  let command: String
  let description: String

  var id: String { command }

  /// 读取服务端响应并兼容缺省展示字段。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    command = (try? c.decode(String.self, forKey: .command)) ?? ""
    description = (try? c.decode(String.self, forKey: .description)) ?? ""
  }

  /// 映射响应字段与原生属性名。
  private enum CodingKeys: String, CodingKey { case command, description }
}

/// 表示历史目录中的会话摘要。
private struct NativeAgentSessionSummary: Decodable, Sendable, Identifiable {
  let sessionID: String
  let title: String?
  let preview: String?
  let messageCount: Int
  let access: AgentConversationSessionAccess

  var id: String { sessionID }
  var displayTitle: String {
    if let title, !title.isEmpty { return title }
    if let preview, !preview.isEmpty { return preview }
    return "对话 \(sessionID.prefix(8))"
  }

  /// 映射响应字段与原生属性名。
  private enum CodingKeys: String, CodingKey {
    case title, preview
    case sessionID = "session_id"
    case messageCount = "message_count"
  }

  /// 读取服务端响应并兼容缺省展示字段。
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    sessionID = (try? c.decode(String.self, forKey: .sessionID)) ?? UUID().uuidString
    title = try? c.decode(String.self, forKey: .title)
    preview = try? c.decode(String.self, forKey: .preview)
    messageCount = (try? c.decode(Int.self, forKey: .messageCount)) ?? 0
    access = try AgentConversationSessionAccess(from: decoder)
  }
}

/// 智能助手页面的稳定错误说明，不读取或展示可能含敏感数据的 HTTP 正文。
extension APIError {
  /// 明确的请求校验、权限、会话冲突或限流拒绝不会执行输入；超时、网络中断和服务端错误仍需查回执。
  fileprivate var rejectsAgentInput: Bool {
    switch self {
    case .forbidden, .notFound, .rateLimited: true
    case .httpStatus(let status): [400, 409, 422].contains(status)
    default: false
    }
  }

  /// 将传输错误投影为可定位的用户提示，保留 HTTP 状态以便区分请求拒绝与网络中断。
  fileprivate var userVisibleDescription: String {
    switch self {
    case .notFound: "当前会话不存在或不属于当前账号，请新建对话后重试。"
    case .forbidden: "当前账号无权访问智能助手。"
    case .unauthorized: "登录会话已过期，请重新登录。"
    case .timedOut: "智能助手响应超时，请稍后重试。"
    case .rateLimited: "请求过于频繁，请稍后再试。"
    case .httpStatus(let status): "智能助手请求失败（HTTP \(status)），请检查服务端日志。"
    default: "智能助手服务暂不可用，请检查大模型配置或网络连接。"
    }
  }
}
