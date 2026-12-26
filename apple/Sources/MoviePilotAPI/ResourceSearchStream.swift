import Foundation

/// 站点资源流式搜索解析与状态机错误。
public enum ResourceSearchStreamError: Error, Equatable, Sendable {
  case invalidEventJSON
  case invalidReplaceBatch(String)
  case serverError(String)
  case incompleteStream
}

/// 按 SSE 顺序收集最终替换结果批次（对齐 Web `SearchReplaceBatchCollector`），仅在全部批次完整到达后返回原子快照。
public struct ResourceSearchReplaceBatchCollector<Item: Sendable>: Sendable {
  private var batchCount: Int = 0
  private var expectedTotalItems: Int = 0
  private var items: [Item] = []
  private var nextBatchIndex: Int = 0

  public init() {}

  /// 清除未完成批次，供新搜索、错误重置或流结束后复用。
  public mutating func reset() {
    batchCount = 0
    expectedTotalItems = 0
    items = []
    nextBatchIndex = 0
  }

  /// 接收一个最终替换批次；未收齐时返回 `nil`，全部按序到达且数量一致时返回完整结果快照。
  public mutating func append(
    batchIndex: Int?,
    batchCount: Int?,
    totalItems: Int?,
    items batchItems: [Item]?
  ) throws -> [Item]? {
    guard let batchIndex, let batchCount, let totalItems, let batchItems,
      batchIndex >= 0, batchCount > 0, batchIndex < batchCount, totalItems >= 0
    else {
      reset()
      throw ResourceSearchStreamError.invalidReplaceBatch("搜索结果批次格式无效")
    }

    if batchIndex == 0 {
      reset()
      self.batchCount = batchCount
      self.expectedTotalItems = totalItems
    }

    guard batchIndex == nextBatchIndex,
      batchCount == self.batchCount,
      totalItems == expectedTotalItems
    else {
      reset()
      throw ResourceSearchStreamError.invalidReplaceBatch("搜索结果批次顺序不连续")
    }

    items.append(contentsOf: batchItems)
    nextBatchIndex += 1
    if nextBatchIndex < self.batchCount {
      return nil
    }

    guard items.count == expectedTotalItems else {
      reset()
      throw ResourceSearchStreamError.invalidReplaceBatch("搜索结果批次数量不完整")
    }

    let completed = items
    reset()
    return completed
  }
}

/// 站点资源搜索 SSE 单帧 JSON 载荷，兼容后端 `search/title/stream` 与 `search/media/{media_id}/stream`。
public struct ResourceSearchStreamEvent<Item: Decodable & Sendable>: Decodable, Sendable {
  public struct MatchCounts: Decodable, Sendable {
    public let filterRules: Int
    public let filterParams: Int

    private enum CodingKeys: String, CodingKey {
      case filterRules = "filter_rules"
      case filterParams = "filter_params"
    }

    public init(filterRules: Int = 0, filterParams: Int = 0) {
      self.filterRules = filterRules
      self.filterParams = filterParams
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      filterRules = (try? c.decodeIfPresent(Int.self, forKey: .filterRules)) ?? 0
      filterParams = (try? c.decodeIfPresent(Int.self, forKey: .filterParams)) ?? 0
    }
  }

  private struct LossyItem: Decodable, Sendable {
    let value: Item?
    init(from decoder: Decoder) throws {
      value = try? Item(from: decoder)
    }
  }

  public let type: String
  public let stage: String?
  public let text: String?
  public let textI18n: String?
  public let value: Double?
  public let totalItems: Int?
  public let candidateItems: Int?
  public let replaceBatch: Bool
  public let batchIndex: Int?
  public let batchCount: Int?
  public let message: String?
  public let messageI18n: String?
  public let matchCounts: MatchCounts?
  public let items: [Item]?

  private enum CodingKeys: String, CodingKey {
    case type, stage, text, value, items, message
    case textI18n = "text_i18n"
    case totalItems = "total_items"
    case candidateItems = "candidate_items"
    case replaceBatch = "replace_batch"
    case batchIndex = "batch_index"
    case batchCount = "batch_count"
    case messageI18n = "message_i18n"
    case matchCounts = "match_counts"
  }

  public init(
    type: String,
    stage: String? = nil,
    text: String? = nil,
    textI18n: String? = nil,
    value: Double? = nil,
    totalItems: Int? = nil,
    candidateItems: Int? = nil,
    replaceBatch: Bool = false,
    batchIndex: Int? = nil,
    batchCount: Int? = nil,
    message: String? = nil,
    messageI18n: String? = nil,
    matchCounts: MatchCounts? = nil,
    items: [Item]? = nil
  ) {
    self.type = type
    self.stage = stage
    self.text = text
    self.textI18n = textI18n
    self.value = value
    self.totalItems = totalItems
    self.candidateItems = candidateItems
    self.replaceBatch = replaceBatch
    self.batchIndex = batchIndex
    self.batchCount = batchCount
    self.message = message
    self.messageI18n = messageI18n
    self.matchCounts = matchCounts
    self.items = items
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    type = (try? c.decode(String.self, forKey: .type)) ?? ""
    stage = try? c.decodeIfPresent(String.self, forKey: .stage)
    text = try? c.decodeIfPresent(String.self, forKey: .text)
    textI18n = try? c.decodeIfPresent(String.self, forKey: .textI18n)
    if let d = try? c.decodeIfPresent(Double.self, forKey: .value) {
      value = d
    } else if let i = try? c.decodeIfPresent(Int.self, forKey: .value) {
      value = Double(i)
    } else {
      value = nil
    }
    totalItems = try? c.decodeIfPresent(Int.self, forKey: .totalItems)
    candidateItems = try? c.decodeIfPresent(Int.self, forKey: .candidateItems)
    replaceBatch = (try? c.decodeIfPresent(Bool.self, forKey: .replaceBatch)) ?? false
    batchIndex = try? c.decodeIfPresent(Int.self, forKey: .batchIndex)
    batchCount = try? c.decodeIfPresent(Int.self, forKey: .batchCount)
    message = try? c.decodeIfPresent(String.self, forKey: .message)
    messageI18n = try? c.decodeIfPresent(String.self, forKey: .messageI18n)
    matchCounts = try? c.decodeIfPresent(MatchCounts.self, forKey: .matchCounts)
    if c.contains(.items) {
      let lossy = (try? c.decodeIfPresent([LossyItem].self, forKey: .items))
      items = lossy?.compactMap(\.value)
    } else {
      items = nil
    }
  }

  /// 优先展示后端本地化进度文案，缺失时回退原始文案。
  public var displayText: String? {
    for candidate in [textI18n, text] {
      if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
        return trimmed
      }
    }
    return nil
  }

  /// 优先展示后端本地化错误文案，缺失时回退原始错误消息。
  public var errorMessage: String? {
    for candidate in [messageI18n, message] {
      if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
        return trimmed
      }
    }
    return nil
  }
}

/// 资源流式搜索当前对外快照：同时提供进度状态与实时可展示的结果列表。
public struct ResourceSearchStreamState<Item: Sendable>: Sendable {
  public var items: [Item] = []
  public var progressText: String?
  public var progressValue: Double?
  public var stage: String?
  public var totalItems: Int = 0
  public var candidateCount: Int = 0
  public var hasFilterRejections: Bool = false
  public var finalResultApplied: Bool = false
  public var isCompleted: Bool = false
  public var businessError: String?

  public init() {}

  /// 当搜索已正常完成、最终结果为空且过滤前存在候选资源时，返回与 Web 一致的友好说明。
  public var filteredEmptyMessage: String? {
    guard isCompleted, businessError == nil, items.isEmpty, candidateCount > 0 else { return nil }
    return "已搜索到 \(candidateCount) 个候选资源，但均未命中当前过滤规则"
  }
}

/// 站点资源流式搜索归约器：支持增量 `append` 实时展示、`replace` / `replace_batch` 原子替换、`heartbeat` 忽略与断流完整性校验。
public struct ResourceSearchStreamReducer<Item: Decodable & Sendable>: Sendable {
  private let itemKey: @Sendable (Item) -> String
  private var seenKeys: Set<String> = []
  private var replaceBatchCollector = ResourceSearchReplaceBatchCollector<Item>()
  public private(set) var state = ResourceSearchStreamState<Item>()

  public init(itemKey: @escaping @Sendable (Item) -> String) {
    self.itemKey = itemKey
  }

  /// 解析并应用单条 SSE JSON 帧，返回更新后的完整状态快照。
  public mutating func apply(jsonData: Data) throws -> ResourceSearchStreamState<Item> {
    let event: ResourceSearchStreamEvent<Item>
    do {
      event = try JSONDecoder().decode(ResourceSearchStreamEvent<Item>.self, from: jsonData)
    } catch {
      throw ResourceSearchStreamError.invalidEventJSON
    }
    return try apply(event: event)
  }

  /// 应用已解码的搜索流事件。
  public mutating func apply(
    event: ResourceSearchStreamEvent<Item>
  ) throws -> ResourceSearchStreamState<Item> {
    if event.type == "heartbeat" {
      return state
    }

    updateCandidateTracking(from: event)

    if event.type == "error" {
      replaceBatchCollector.reset()
      updateProgress(from: event)
      state.businessError = event.errorMessage ?? "搜索失败，请稍后重试"
      state.isCompleted = true
      return state
    }

    if event.replaceBatch {
      let completed = try replaceBatchCollector.append(
        batchIndex: event.batchIndex,
        batchCount: event.batchCount,
        totalItems: event.totalItems,
        items: event.items
      )
      updateProgress(from: event)
      if let completed {
        applyFinalResults(completed)
      }
      return state
    }

    switch event.type {
    case "append":
      updateProgress(from: event)
      if !state.finalResultApplied, let incoming = event.items, !incoming.isEmpty {
        for item in incoming {
          let key = itemKey(item)
          if seenKeys.insert(key).inserted {
            state.items.append(item)
          }
        }
        state.totalItems = max(state.totalItems, state.items.count)
      }

    case "replace":
      replaceBatchCollector.reset()
      updateProgress(from: event)
      applyFinalResults(event.items ?? [])

    case "progress":
      updateProgress(from: event)

    case "done":
      updateProgress(from: event)
      if state.progressValue == nil || (state.progressValue ?? 0) < 100 {
        state.progressValue = 100
      }
      if !state.finalResultApplied {
        if let finalItems = event.items {
          applyFinalResults(finalItems)
        } else {
          state.finalResultApplied = true
          state.totalItems = state.items.count
        }
      }
      state.isCompleted = true

    default:
      updateProgress(from: event)
    }

    return state
  }

  /// 流结束时校验是否已收到终态事件，提前断流时抛错以便调用方回退普通请求。
  public mutating func finish() throws -> ResourceSearchStreamState<Item> {
    guard state.isCompleted else {
      replaceBatchCollector.reset()
      throw ResourceSearchStreamError.incompleteStream
    }
    return state
  }

  private mutating func updateProgress(from event: ResourceSearchStreamEvent<Item>) {
    if let text = event.displayText {
      state.progressText = text
    }
    if let rawValue = event.value, rawValue.isFinite {
      state.progressValue = min(100, max(0, rawValue))
    }
    if let stage = event.stage?.trimmingCharacters(in: .whitespacesAndNewlines), !stage.isEmpty {
      state.stage = stage
    }
    if let total = event.totalItems, total >= 0 {
      state.totalItems = total
    }
  }

  private mutating func updateCandidateTracking(from event: ResourceSearchStreamEvent<Item>) {
    if let counts = event.matchCounts, (counts.filterRules + counts.filterParams) > 0 {
      state.hasFilterRejections = true
    }
    if let candidates = event.candidateItems, candidates >= 0 {
      state.candidateCount = max(state.candidateCount, candidates)
    } else if event.stage == "searching", let total = event.totalItems, total >= 0 {
      state.candidateCount = max(state.candidateCount, total)
    }
  }

  private mutating func applyFinalResults(_ finalItems: [Item]) {
    state.items = finalItems
    seenKeys = Set(finalItems.map(itemKey))
    state.totalItems = finalItems.count
    state.finalResultApplied = true
  }
}
