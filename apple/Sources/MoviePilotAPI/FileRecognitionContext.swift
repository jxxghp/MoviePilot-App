import Foundation

/// `GET /api/v1/media/recognize_file` 上下文载荷，仅保留列表展示字段。
public struct FileRecognitionContext: Decodable, Sendable {
  /// 文件识别采用后端统一业务信封；错误不能静默解码为全空可选字段。
  public static func endpoint(path: String) throws -> APIEndpoint {
    try APIEndpoint(
      path: ["media", "recognize_file"],
      query: [URLQueryItem(name: "path", value: path)],
      responseContract: .envelope,
      timeout: 90)
  }

  /// 从文件名提取的季集、编码与资源来源。
  public struct Meta: Decodable, Sendable {
    public let name: String?
    public let title: String?
    public let type: String?
    public let year: String?
    public let category: String?
    public let seasonEpisode: String?
    public let beginSeason: Int?
    public let beginEpisode: Int?
    public let resourcePix: String?
    public let resourceType: String?
    public let resourceTeam: String?
    public let videoEncode: String?
    public let audioEncode: String?
    public let webSource: String?
    public let mediaSource: String?
    public let mediaID: String?

    /// 按服务端固定蛇形字段读取，保留已有可选展示字段。
    private enum CodingKeys: String, CodingKey {
      case name, title, type, year, category
      case seasonEpisode = "season_episode"
      case beginSeason = "begin_season"
      case beginEpisode = "begin_episode"
      case resourcePix = "resource_pix"
      case resourceType = "resource_type"
      case resourceTeam = "resource_team"
      case videoEncode = "video_encode"
      case audioEncode = "audio_encode"
      case webSource = "web_source"
      case mediaSource = "media_source"
      case mediaID = "media_id"
    }
  }

  /// 匹配媒体源返回的标题、年份与简介。
  public struct Media: Decodable, Sendable {
    public let title: String?
    public let name: String?
    public let type: String?
    public let year: String?
    public let season: Int?
    public let originalTitle: String?
    public let enTitle: String?
    public let libraryCategory: String?
    public let category: String?
    public let overview: String?
    public let mediaSource: String?
    public let mediaID: String?

    /// 按服务端固定蛇形字段读取，保留已有可选展示字段。
    private enum CodingKeys: String, CodingKey {
      case title, name, type, year, season, category, overview
      case originalTitle = "original_title"
      case enTitle = "en_title"
      case libraryCategory = "library_category"
      case mediaSource = "media_source"
      case mediaID = "media_id"
    }
  }

  public let metaInfo: Meta?
  public let mediaInfo: Media?

  /// 外层上下文由 APIClient 先完成业务信封解包。
  private enum CodingKeys: String, CodingKey {
    case metaInfo = "meta_info"
    case mediaInfo = "media_info"
  }
}
