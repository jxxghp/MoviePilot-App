import Foundation
import TVServices

/// tvOS Top Shelf 扩展：在系统桌面聚焦 MoviePilot 图标时轮播「继续观看」与「最近入库」。
final class ContentProvider: TVTopShelfContentProvider {
  private let appGroupID = "group.com.moviepilot.app.tv"
  private let snapshotKey = "moviepilot.tv.topshelf.v1"

  private struct ItemSnapshot: Codable {
    let id: String
    let title: String
    let subtitle: String?
    let imageURL: String?
    let server: String?
    let itemID: String
    let progressPercent: Double?
  }

  private struct Snapshot: Codable {
    let updatedAt: Date
    let continueWatching: [ItemSnapshot]
    let latest: [ItemSnapshot]
  }

  override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
    guard let defaults = UserDefaults(suiteName: appGroupID),
      let data = defaults.data(forKey: snapshotKey),
      let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
    else {
      completionHandler(nil)
      return
    }

    let items = (snapshot.continueWatching + snapshot.latest).prefix(10).map { entry -> TVTopShelfCarouselItem in
      let item = TVTopShelfCarouselItem(identifier: entry.id)
      item.title = entry.title
      if let pct = entry.progressPercent, pct > 0 {
        item.contextTitle = "\(entry.subtitle ?? "继续观看") · 已看 \(Int(pct.rounded()))%"
      } else {
        item.contextTitle = entry.subtitle ?? "MoviePilot"
      }
      if let rawImageURL = entry.imageURL, let imageURL = resolvedImageURL(from: rawImageURL) {
        item.setImageURL(imageURL, for: .screenScale1x)
        item.setImageURL(imageURL, for: .screenScale2x)
      }
      var comps = URLComponents()
      comps.scheme = "moviepilottv"
      comps.host = "play"
      var query = [
        URLQueryItem(name: "itemid", value: entry.itemID),
        URLQueryItem(name: "title", value: entry.title),
      ]
      if let srv = entry.server { query.append(URLQueryItem(name: "server", value: srv)) }
      comps.queryItems = query
      if let url = comps.url {
        item.playAction = TVTopShelfAction(url: url)
        item.displayAction = TVTopShelfAction(url: url)
      }
      return item
    }

    completionHandler(TVTopShelfCarouselContent(style: .actions, items: Array(items)))
  }

  /// 校验 Top Shelf 图片地址：本地 App Group 缓存文件确认存在后直接返回，远程地址仅接受 http/https。
  private func resolvedImageURL(from raw: String) -> URL? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let url = URL(string: trimmed) else { return nil }
    if url.isFileURL {
      return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      url.host != nil
    else { return nil }
    return url
  }
}
