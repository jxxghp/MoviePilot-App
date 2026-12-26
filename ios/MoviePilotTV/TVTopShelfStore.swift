import Foundation
import MoviePilotCore

/// 将「继续观看」与「最近入库」写入 App Group，供 `MoviePilotTVTopShelf` 扩展在系统桌面展示推荐轮播。
enum TVTopShelfStore {
  static let appGroupID = "group.com.moviepilot.app.tv"
  static let snapshotKey = "moviepilot.tv.topshelf.v1"

  static func save(continueWatching: [TVMediaCard], latest: [TVMediaCard]) {
    guard let defaults = UserDefaults(suiteName: appGroupID) else { return }
    let cw = continueWatching.prefix(8).compactMap { card -> TVTopShelfItemSnapshot? in
      guard case .mediaServer(let server, let itemID) = card.source else { return nil }
      return TVTopShelfItemSnapshot(
        id: card.id,
        title: card.title,
        subtitle: card.subtitle,
        imageURL: card.backdropURL ?? card.posterURL,
        server: server,
        itemID: itemID,
        progressPercent: card.progressPercent
      )
    }
    let recents = latest.prefix(8).compactMap { card -> TVTopShelfItemSnapshot? in
      guard case .mediaServer(let server, let itemID) = card.source else { return nil }
      return TVTopShelfItemSnapshot(
        id: card.id,
        title: card.title,
        subtitle: card.subtitle ?? card.year,
        imageURL: card.backdropURL ?? card.posterURL,
        server: server,
        itemID: itemID,
        progressPercent: nil
      )
    }
    let snapshot = TVTopShelfSnapshot(
      updatedAt: Date(),
      continueWatching: cw,
      latest: recents
    )
    if let data = try? JSONEncoder().encode(snapshot) {
      defaults.set(data, forKey: snapshotKey)
    }
  }

  static func load() -> TVTopShelfSnapshot? {
    guard let defaults = UserDefaults(suiteName: appGroupID),
      let data = defaults.data(forKey: snapshotKey)
    else { return nil }
    return try? JSONDecoder().decode(TVTopShelfSnapshot.self, from: data)
  }
}
