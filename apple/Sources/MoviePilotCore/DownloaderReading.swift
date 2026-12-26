/// 单方向速率。失败保留最后一次成功值，缓存恢复后等下一次实测。
public struct DownloaderReading: Sendable, Equatable {
  public private(set) var value: Double?
  public private(set) var status: String?

  /// 没有有效缓存时保持空值，避免把未知速率误报为空闲。
  public init(cached: Double? = nil) {
    if let cached, cached.isFinite, cached >= 0 {
      value = cached
      status = "数据待更新"
    }
  }

  /// 单独接收当前方向的采样，零是有效值，另一方向的结果不影响本项。
  public mutating func accept(_ next: Double?) {
    guard let next, next.isFinite, next >= 0 else {
      status = "更新失败"
      return
    }
    value = next
    status = nil
  }
}

/// 可缺项的下载器接口响应及最近有效的速率缓存。
public struct DashboardDownloaderInfo: Decodable, Sendable {
  public let downloadSpeedValue: Double?
  public let uploadSpeedValue: Double?
  public let downloadSizeValue: Double?
  public let uploadSizeValue: Double?
  public let freeSpaceValue: Double?

  public var downloadSize: Double { max(0, downloadSizeValue ?? 0) }
  public var uploadSize: Double { max(0, uploadSizeValue ?? 0) }
  public var freeSpace: Double { max(0, freeSpaceValue ?? 0) }

  /// 各字段独立容错，单侧字段损坏时另一方向仍然接收新值。
  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    /// 失效数据不进入速率和累计量缓存。
    func metric(_ key: CodingKeys) -> Double? {
      guard let value = try? fields.decode(Double.self, forKey: key), value.isFinite, value >= 0
      else { return nil }
      return value
    }
    downloadSpeedValue = metric(.downloadSpeedValue)
    uploadSpeedValue = metric(.uploadSpeedValue)
    downloadSizeValue = metric(.downloadSizeValue)
    uploadSizeValue = metric(.uploadSizeValue)
    freeSpaceValue = metric(.freeSpaceValue)
  }

  /// 将本轮有效读数合并到当前会话快照，缺失字段保留旧值。
  public init(latest: Self?, previous: Self?) {
    downloadSpeedValue = latest?.downloadSpeedValue ?? previous?.downloadSpeedValue
    uploadSpeedValue = latest?.uploadSpeedValue ?? previous?.uploadSpeedValue
    downloadSizeValue = latest?.downloadSizeValue ?? previous?.downloadSizeValue
    uploadSizeValue = latest?.uploadSizeValue ?? previous?.uploadSizeValue
    freeSpaceValue = latest?.freeSpaceValue ?? previous?.freeSpaceValue
  }

  /// 仪表盘下载器统计接口字段。
  private enum CodingKeys: String, CodingKey {
    case downloadSpeedValue = "download_speed"
    case uploadSpeedValue = "upload_speed"
    case downloadSizeValue = "download_size"
    case uploadSizeValue = "upload_size"
    case freeSpaceValue = "free_space"
  }
}
