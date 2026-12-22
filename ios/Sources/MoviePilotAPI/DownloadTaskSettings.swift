import Foundation
import MoviePilotCore

/// 下载器实例与完整 v1 哈希共同标识可编辑任务，展示用的回退标题不能用于写入。
public struct DownloadTaskTarget: Hashable, Sendable {
  public let downloader: String
  public let hash: String

  /// 与后端高级修改接口的精确哈希校验保持一致。
  public init?(downloader: String?, hash: String?) {
    guard let downloader, !downloader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      let hash, hash.utf8.count == 40, hash.allSatisfy({ $0.isASCII && $0.isHexDigit })
    else { return nil }
    self.downloader = downloader
    self.hash = hash
  }

  /// 按实例获取当前任务，不从页面缓存推断可编辑的初始值。
  public func listEndpoint() throws -> APIEndpoint {
    try APIEndpoint(
      path: ["download"], query: [URLQueryItem(name: "name", value: downloader)],
      trailingSlash: true)
  }
}

/// 下载任务的可编辑值。空白表示不修改，标签与 Tracker 只追加。
public struct DownloadTaskSettings: Sendable {
  /// 字段名直接对应 PATCH 参数，做种和速度字段共享 limits 回执。
  public enum Field: String, CaseIterable, Sendable {
    case download = "download_limit"
    case upload = "upload_limit"
    case ratio = "ratio_limit"
    case minutes = "seeding_time_limit"
    case path = "save_path"
    case category, tags, trackers

    /// 只对限速和做种设置执行数值校验。
    var numeric: Bool { self == .download || self == .upload || self == .ratio || self == .minutes }

    /// 后端对同次提交的速度和做种策略只返回一个结果。
    var operation: String { numeric ? "limits" : rawValue }
  }

  /// 仅使用公开下载器元数据，未知实现不能提交。
  public enum Client: String, Sendable { case qbittorrent, transmission, rtorrent, unknown }

  /// 绑定单次提交，拒绝其它下载器、过期快照和未提交字段的回执。
  public struct Submission: Sendable {
    public let endpoint: APIEndpoint
    fileprivate let target: DownloadTaskTarget
    fileprivate let revision: UUID
    fileprivate let fields: [Field: JSONValue]
  }

  /// 业务失败的封套仍可能包含已成功的子操作。
  public struct Receipt: Decodable, Sendable {
    /// 服务器返回的单项结果，只消费操作标识和布尔值。
    struct Row: Decodable, Sendable {
      let operation: String
      let success: Bool
    }
    /// 逐项结果必须来自本次提交的同一个任务。
    struct Result: Decodable, Sendable {
      let downloader: String
      let hash: String
      let results: [Row]
    }
    let success: Bool
    let data: Result?
  }

  public let target: DownloadTaskTarget
  public let client: Client
  public var draft: [Field: String]
  private var baseline: [Field: JSONValue]
  private var revision = UUID()

  /// 严格匹配唯一实例与任务，读取失败和缺少设置的旧服务不能变成可写空表单。
  public init(
    target: DownloadTaskTarget, clients: [[String: JSONValue]], tasks: [[String: JSONValue]]
  ) throws {
    let matches = clients.filter { $0["name"] == .string(target.downloader) }
    let rows = tasks.filter {
      $0["downloader"] == .string(target.downloader) && $0["hash"] == .string(target.hash)
    }
    guard matches.count == 1, case .string(let type) = matches[0]["type"], rows.count == 1,
      let row = rows.first, Field.allCases.contains(where: { row[$0.rawValue] != nil })
    else { throw APIError.invalidResponse }
    self.target = target
    client =
      Client(rawValue: type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
      ?? .unknown
    baseline = [:]
    draft = [:]
    for field in Field.allCases where field != .tags && field != .trackers {
      guard let value = row[field.rawValue], value != .null else { continue }
      switch value {
      case .string(let text) where !field.numeric:
        draft[field] = text
        baseline[field] = .string(text.trimmingCharacters(in: .whitespacesAndNewlines))
      case .number(let number) where field.numeric && number.isFinite:
        guard field != .minutes || Int32(exactly: number) != nil else {
          throw APIError.invalidResponse
        }
        draft[field] = Int64(exactly: number).map(String.init) ?? String(number)
        baseline[field] = value
      default: throw APIError.invalidResponse
      }
    }
  }

  /// 未知类型只读，rTorrent 不发送做种策略和 Tracker，下载器分类仅适用于 qBittorrent。
  public func supports(_ field: Field) -> Bool {
    guard client != .unknown else { return false }
    switch field {
    case .category: return client == .qbittorrent
    case .ratio, .minutes, .trackers: return client != .rtorrent
    default: return true
    }
  }

  /// 稳定去重，保留标签内部的空格与 Tracker 查询参数里的逗号。
  private func entries(_ field: Field) -> [String] {
    let separators =
      field == .tags ? CharacterSet.newlines.union(CharacterSet(charactersIn: ",，")) : .newlines
    var seen = Set<String>()
    return draft[field, default: ""].components(separatedBy: separators)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  /// 沿用 KB/s 和整数分钟，保留负数做种策略与零限速的语义。
  public func problem(_ field: Field) -> String? {
    let text = draft[field, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
    guard supports(field), !text.isEmpty else { return nil }
    if field.numeric {
      guard text.count <= 128, text.allSatisfy({ "0123456789+-.eE".contains($0) }),
        let number = Double(text), number.isFinite
      else { return "请输入有效数字" }
      if (field == .download || field == .upload) && number < 0 { return "限速不能为负数" }
      if field == .minutes && Int32(exactly: number) == nil { return "请输入整数分钟" }
    }
    if field == .trackers {
      for address in entries(field) {
        guard !address.contains(where: { $0.isWhitespace }),
          let url = URLComponents(string: address),
          let scheme = url.scheme?.lowercased(), ["http", "https", "udp"].contains(scheme),
          let host = url.host, !host.isEmpty
        else { return "每行填写一个 HTTP、HTTPS 或 UDP 地址" }
      }
    }
    return nil
  }

  /// 仅发送用户实际修改且下载器支持的字段，避免重复提交原有标签和 Tracker。
  public func submission() throws -> Submission? {
    var changes: [Field: JSONValue] = [:]
    for field in Field.allCases where supports(field) {
      let text = draft[field, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
      if text.isEmpty { continue }
      guard problem(field) == nil else { throw APIError.invalidEndpoint }
      let value: JSONValue
      if field == .tags || field == .trackers {
        let values = entries(field)
        guard !values.isEmpty else { continue }
        value = .array(values.map(JSONValue.string))
      } else if field.numeric, let number = Double(text) {
        value = .number(number)
      } else {
        value = .string(text)
      }
      if baseline[field] != value { changes[field] = value }
    }
    guard !changes.isEmpty else { return nil }
    var body: [String: JSONValue] = ["downloader": .string(target.downloader)]
    for (field, value) in changes { body[field.rawValue] = value }
    let endpoint = try APIEndpoint(
      path: ["download", target.hash], method: .patch,
      body: JSONEncoder().encode(body), responseContract: .payload)
    return Submission(endpoint: endpoint, target: target, revision: revision, fields: changes)
  }

  /// 先验证整份回执的归属和唯一性，未确认的操作仍保留为待提交项。
  public mutating func accept(_ receipt: Receipt, for submission: Submission) throws -> [String] {
    guard submission.target == target, submission.revision == revision, let data = receipt.data,
      data.downloader == target.downloader, data.hash == target.hash
    else { throw APIError.invalidResponse }
    let expected = Set(submission.fields.keys.map(\.operation))
    let returned = Set(data.results.map(\.operation))
    guard returned.count == data.results.count, returned.isSubset(of: expected) else {
      throw APIError.invalidResponse
    }
    let confirmed = Set(data.results.filter(\.success).map(\.operation))
    guard receipt.success || confirmed != expected else { throw APIError.invalidResponse }
    for (field, value) in submission.fields where confirmed.contains(field.operation) {
      if case .array(let items) = value {
        draft[field] = entries(field).filter { !items.contains(.string($0)) }.joined(
          separator: "\n")
      } else {
        baseline[field] = value
      }
    }
    revision = UUID()
    return expected.subtracting(confirmed).sorted()
  }
}

/// 用户确认的来源归类条件与路径快照，执行阶段必须与预览一致。
public struct DownloadSourcePlan: Sendable, Equatable {
  /// 后端预览和执行共用的结果，未返回路径或变更标记时不允许确认。
  public struct Report: Decodable, Sendable, Equatable {
    let downloader: String
    let hash: String
    public let category: String?
    public let currentSavePath: String
    public let targetSavePath: String
    public let currentContentPath: String?
    public let proposedRootName: String?
    public let changed: Bool
    public let executed: Bool

    /// 与后端归类回执的路径字段逐项映射。
    private enum CodingKeys: String, CodingKey {
      case downloader, hash, category, changed, executed
      case currentSavePath = "current_save_path"
      case targetSavePath = "target_save_path"
      case currentContentPath = "current_content_path"
      case proposedRootName = "proposed_root_name"
    }
  }

  public let report: Report
  let target: DownloadTaskTarget
  let category: String
  let rename: Bool

  /// 只接受当前任务尚未执行的完整预览。
  public init(target: DownloadTaskTarget, category: String, rename: Bool, report: Report) throws {
    guard target.downloader == report.downloader, target.hash == report.hash, !report.executed,
      !report.currentSavePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !report.targetSavePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      report.changed || report.currentSavePath == report.targetSavePath
    else { throw APIError.invalidResponse }
    self.target = target
    self.category = category.trimmingCharacters(in: .whitespacesAndNewlines)
    self.rename = rename
    self.report = report
  }

  /// 无预览时只能查询。显式确认时带齐四个期望值，包含缺失的内容路径及根目录。
  public static func endpoint(
    target: DownloadTaskTarget, category: String, rename: Bool, confirming plan: Self? = nil
  ) throws -> APIEndpoint {
    let text = category.trimmingCharacters(in: .whitespacesAndNewlines)
    var body: [String: JSONValue] = [
      "downloader": .string(target.downloader), "smart_rename": .bool(rename),
      "execute": .bool(plan != nil),
    ]
    if !text.isEmpty { body["media_category"] = .string(text) }
    if let plan {
      guard plan.target == target, plan.category == text, plan.rename == rename, plan.report.changed
      else { throw APIError.invalidEndpoint }
      body["expected_current_path"] = .string(plan.report.currentSavePath)
      body["expected_target_path"] = .string(plan.report.targetSavePath)
      body["expected_content_path"] =
        plan.report.currentContentPath.map(JSONValue.string) ?? .null
      body["expected_root_name"] = plan.report.proposedRootName.map(JSONValue.string) ?? .null
    }
    return try APIEndpoint(
      path: ["download", target.hash, "classify-source"], method: .post,
      body: JSONEncoder().encode(body))
  }

  /// 服务端确认已执行或者已处在目标路径，才允许推进本地路径。
  public func verifiedPath(_ result: Report) throws -> String {
    guard target.downloader == result.downloader, target.hash == result.hash,
      result.targetSavePath == report.targetSavePath, result.changed == result.executed,
      result.executed
        ? (result.currentSavePath == report.currentSavePath
          && result.currentContentPath == report.currentContentPath
          && result.proposedRootName == report.proposedRootName)
        : result.currentSavePath == report.targetSavePath
    else { throw APIError.invalidResponse }
    return result.targetSavePath
  }
}

extension DownloadTaskSettings {
  /// 保存位置有未提交的手动修改时，必须先处理草稿才能按来源移动。
  public var pathEdited: Bool {
    let path = draft[.path, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
    return !path.isEmpty && .string(path) != baseline[.path]
  }

  /// 来源归类只更新路径基线，保留其余待保存字段。
  public mutating func accept(_ report: DownloadSourcePlan.Report, for plan: DownloadSourcePlan)
    throws
  {
    guard target == plan.target, !pathEdited else { throw APIError.invalidEndpoint }
    let path = try plan.verifiedPath(report)
    baseline[.path] = .string(path)
    draft[.path] = path
    revision = UUID()
  }
}
