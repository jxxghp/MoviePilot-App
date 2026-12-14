import Foundation
import MoviePilotAPI
import MoviePilotCore

/// 关联已登录实例，所有读取、预览及写入均在会话前后核对管理员权限。
@MainActor
public struct ClassificationService {
  private let session: NativeSession
  private let base = ["media", "classification"]

  /// 页面不跨实例复用服务对象。
  public init(session: NativeSession) { self.session = session }

  /// 统一解包标准响应，不猜测裸对象或缺失数据。
  private func read<T: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> T {
    try await session.request(endpoint, as: T.self, requiring: .init(category: .admin)).value
  }

  /// 读取真实活动策略或显式的默认模板。
  public func policy(template: Bool = false) async throws -> ClassificationPolicy {
    let value: ClassificationPolicy = try await read(
      APIEndpoint(
        path: base + ["policy"], query: template ? [.init(name: "template", value: "default")] : [])
    )
    return try value.checked(template: template)
  }

  /// 获取当前启用的插件和内置字段能力。
  public func catalog() async throws -> PolicyCatalog {
    let result: PolicyCatalog = try await read(APIEndpoint(path: base + ["fields"]))
    guard !result.fields.isEmpty, Set(result.fields.map(\.id)).count == result.fields.count else {
      throw ClassificationFailure.invalid
    }
    return result
  }

  /// 目录列表只提取引用投影；读取失败绝不当作空列表。
  public func directories() async throws -> [PolicyDirectory] {
    let result: NativeSettingValue<[PolicyDirectory]> = try await read(
      APIEndpoint(path: ["system", "setting", "Directories"]))
    return result.value ?? []
  }

  /// 读取并核对活动修订号对应的历史快照。
  public func history(for active: ClassificationPolicy) async throws -> [ClassificationPolicy] {
    let result: PolicyHistory = try await read(
      APIEndpoint(path: base + ["history"], maximumResponseBytes: 16 * 1024 * 1024))
    return try result.checked(for: active)
  }

  /// 完整校验保留字段路径和警告，不引发写入。
  public func validate(_ draft: ClassificationPolicy) async throws -> PolicyValidation {
    try await read(
      APIEndpoint(
        path: base + ["validate"], method: .post, body: JSONEncoder().encode(["policy": draft])))
  }

  /// 对同一版本进行近期历史影响分析。
  public func analyze(_ draft: ClassificationPolicy, validation: PolicyValidation) async throws
    -> PolicyReview
  {
    guard validation.passed else { throw ClassificationFailure.invalid }
    let impact: PolicyImpact = try await read(
      APIEndpoint(
        path: base + ["impact"], method: .post,
        body: JSONEncoder().encode(PolicyPublication(draft)), timeout: 120))
    return try PolicyReview(draft: draft, validation: validation, impact: impact)
  }

  /// 可回滚版本及其新活动策略的服务端确认。
  private struct Restoration: Decodable, Sendable {
    /// 映射后端字段名称，保持策略原始协议。
    private enum CodingKeys: String, CodingKey {
      case restoredFromRevision = "restored_from_revision"
      case policy
    }
    let restoredFromRevision: Int
    let policy: ClassificationPolicy
  }

  /// 写前重新校验目录，写后交叉检查回执和回读。失败时不给业务请求自动重试。
  public func publish(
    _ review: PolicyReview, active: ClassificationPolicy, current: ClassificationPolicy,
    restoring: ClassificationPolicy?, musicEnabled: () -> Bool
  ) async throws -> ClassificationPolicy {
    let publication = try review.publication(
      active: active, current: current, directories: await directories())
    try Task.checkCancellation()
    guard musicEnabled() || current.preservesMusic(of: active) else { throw ClassificationFailure.stale }
    let receipt: ClassificationPolicy
    if let restoring {
      guard restoring.revision < active.revision, restoring.based(on: active) == current else {
        throw ClassificationFailure.stale
      }
      let result: Restoration = try await read(
        APIEndpoint(
          path: base + ["rollback", String(restoring.revision)], method: .post,
          body: JSONEncoder().encode(["expected_revision": active.revision])))
      guard result.restoredFromRevision == restoring.revision else {
        throw ClassificationFailure.unconfirmed
      }
      receipt = result.policy
    } else {
      receipt = try await read(
        APIEndpoint(path: base + ["policy"], method: .put, body: JSONEncoder().encode(publication)))
    }
    let latest = try await policy()
    try review.confirm(receipt: receipt, readback: latest)
    return latest
  }

  /// 当前可用的媒体来源及其支持类型。
  public func sources() async throws -> [DirectoryRow] {
    try await read(APIEndpoint(path: ["media", "source"]))
  }

  /// 搜索保留插件来源和媒体原始事实，使用重复查询键。
  public func search(title: String, type: String, sources: [String]) async throws -> [DirectoryRow]
  {
    var query = [
      URLQueryItem(name: "title", value: title),
      .init(name: "type", value: type == "音乐" ? "music" : "media"), .init(name: "page", value: "1"),
      .init(name: "count", value: "20"),
    ]
    query += sources.map { URLQueryItem(name: "media_source", value: $0) }
    let items: [DirectoryRow] = try await read(
      APIEndpoint(path: ["media", "search"], query: query))
    return items.filter { PolicyPreview.accepts($0, type: type) }
  }

  /// 对选定的完整媒体信息执行只读预览。
  public func preview(_ input: PolicyPreview) async throws -> PolicyEvaluation {
    try await read(
      APIEndpoint(
        path: base + ["preview"], method: .post, body: JSONEncoder().encode(input), timeout: 90))
  }
}
