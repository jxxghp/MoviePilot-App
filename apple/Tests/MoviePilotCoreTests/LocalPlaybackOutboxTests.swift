import Foundation
import MoviePilotCore
import XCTest

/// 使用独立偏好域和模拟回执验证离线保存、成员隔离、冲突和原子确认。
@MainActor
final class LocalPlaybackOutboxTests: XCTestCase {
  /// 停止事件必须可跨启动恢复。拒绝旧会话属于终态，其他成员和同主机其他实例不能发送。
  func testOfflineStopAndRejection() async throws {
    let name = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let address = try ServerAddress("https://example.org/mp")
    let queue = try XCTUnwrap(
      LocalPlaybackOutbox(address: address, accountID: 1, defaults: defaults) { _ in nil })
    XCTAssertFalse(
      queue.stage(
        itemID: "a", sourceID: "v", sessionID: nil, seq: 1, positionMs: 1, durationMs: 99,
        state: "playing"))
    XCTAssertFalse(
      queue.stage(
        itemID: "a", sourceID: "https://invalid", sessionID: "s", seq: 1, positionMs: 1,
        durationMs: 99, state: "playing"))
    for (seq, state) in ["started", "playing", "paused", "stopped"].enumerated() {
      XCTAssertTrue(
        queue.stage(
          itemID: "a", sourceID: "v_auto", sessionID: "s", seq: UInt64(seq),
          positionMs: Int64(seq * 15), durationMs: 99, state: state))
    }
    XCTAssertFalse(
      queue.stage(
        itemID: "a", sourceID: "v_auto", sessionID: "s", seq: 4, positionMs: 1, durationMs: 99,
        state: "playing"))
    await queue.flush()
    let contents = defaults.persistentDomain(forName: name) ?? [:]
    XCTAssertFalse(contents.keys.joined().contains("example.org"))
    XCTAssertEqual(contents.count, 1)
    for (server, member) in [(address, 2), (try ServerAddress("https://example.org/other"), 1)] {
      let isolated = try XCTUnwrap(
        LocalPlaybackOutbox(address: server, accountID: member, defaults: defaults) { _ in
          XCTFail("不能补报其他成员的记录")
          return nil
        })
      await isolated.flush()
    }
    var requests = 0
    let replay = try XCTUnwrap(
      LocalPlaybackOutbox(address: address, accountID: 1, defaults: defaults) { body in
        requests += 1
        let record = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(record?["seq"] as? Int, 3)
        XCTAssertEqual(record?["state"] as? String, "stopped")
        XCTAssertEqual(record?["position_ms"] as? Int, 45)
        XCTAssertEqual(record?["media_source_id"] as? String, "v_auto")
        XCTAssertEqual(record?["play_session_id"] as? String, "s")
        return (200, Data(#"{"success":true,"data":{"reported":false}}"#.utf8))
      })
    await replay.flush(itemID: "other")
    XCTAssertEqual(requests, 0)
    let accepted = await replay.flush(itemID: "a")
    XCTAssertFalse(accepted)
    await replay.flush()
    XCTAssertEqual(requests, 1)
  }

  /// 旧请求晚到时保留新断点，网络错误后只重试最新有效位置。
  func testLateReplyDoesNotEraseNewerReport() async throws {
    let name = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let address = try ServerAddress("https://example.org")
    let other = try XCTUnwrap(
      LocalPlaybackOutbox(address: address, accountID: 1, defaults: defaults) { _ in nil })
    var sequences: [Int] = []
    let queue = try XCTUnwrap(
      LocalPlaybackOutbox(address: address, accountID: 1, defaults: defaults) { body in
        let record = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        sequences.append(record?["seq"] as? Int ?? -1)
        if sequences.count == 1 {
          other.stage(
            itemID: "a", sourceID: "v", sessionID: "s", seq: 3, positionMs: 25, durationMs: 100,
            state: "paused")
          XCTAssertFalse(
            other.stage(
              itemID: "a", sourceID: "v", sessionID: "s", seq: 2, positionMs: 29, durationMs: 100,
              state: "playing"))
        } else if sequences.count == 2 {
          return (503, Data())
        }
        return (200, Data(#"{"success":true,"data":{"reported":true}}"#.utf8))
      })
    queue.stage(
      itemID: "a", sourceID: "v", sessionID: "s", seq: 1, positionMs: 30, durationMs: 100,
      state: "playing")
    for _ in 0..<4 { await queue.flush() }
    XCTAssertEqual(sequences, [1, 3, 3])
  }

  /// 迁移同成员的旧停止记录时只取自有库，第三方上报器的内容必须完整保留。
  func testMigrationPreservesExternalStops() async throws {
    let name = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let address = try ServerAddress("https://example.org")
    let key = PlaybackQueueScope.storageKey(address: address, accountID: 1)
    let entries = [LocalPlaybackOutbox.server, "External"].map {
      PendingPlaybackStop(
        server: $0, itemId: "a", mediaSourceId: "v", positionMs: 77, durationMs: 100,
        playSessionId: "s", seq: 5, updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000))
    }
    defaults.set(try JSONEncoder().encode(entries), forKey: key)
    let queue = try XCTUnwrap(
      LocalPlaybackOutbox(address: address, accountID: 1, defaults: defaults) { data in
        let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(fields?["server"] as? String, LocalPlaybackOutbox.server)
        XCTAssertEqual(fields?["position_ms"] as? Int, 77)
        return (200, Data(#"{"success":true,"data":{"reported":true}}"#.utf8))
      })
    let accepted = await queue.flush()
    XCTAssertTrue(accepted)
    let remaining = try JSONDecoder().decode(
      [PendingPlaybackStop].self, from: XCTUnwrap(defaults.data(forKey: key)))
    XCTAssertEqual(remaining, [entries[1]])
  }

  /// 单成员最多保存三十条，清理过期记录，每轮补发不超过四条。
  func testLimitsAndExpiry() async throws {
    let name = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var count = 0
    let queue = try XCTUnwrap(
      LocalPlaybackOutbox(
        address: ServerAddress("https://example.org"), accountID: 1, defaults: defaults
      ) { _ in
        count += 1
        return (200, Data(#"{"success":true,"data":{"reported":true}}"#.utf8))
      })
    queue.stage(
      itemID: "old", sourceID: "v", sessionID: "old", seq: 1, positionMs: 30, durationMs: 100,
      state: "playing", now: .distantPast)
    await queue.flush()
    XCTAssertEqual(count, 0)
    for i in 1...35 {
      queue.stage(
        itemID: "item\(i)", sourceID: "v", sessionID: "s\(i)", seq: 1, positionMs: 30,
        durationMs: 100, state: "playing")
    }
    await queue.flush()
    XCTAssertEqual(count, 4)
    for _ in 0...8 { await queue.flush() }
    XCTAssertEqual(count, 30)
  }
}
