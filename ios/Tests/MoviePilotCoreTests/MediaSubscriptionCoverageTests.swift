import Foundation
import Testing

@testable import MoviePilotCore

/// 验证入库完整性只认当前服务端缺失清单，保持作品与分季隔离。
struct MediaSubscriptionCoverageTests {
  /// 网络或业务错误不能通过空清单的默认值触发洗版。
  @Test func rejectsFailedAndMalformedResponses() {
    for raw in ["{}", "null", "invalid", "[null]", #"{"success":false,"data":[]}"#] {
      #expect(MediaSubscriptionCoverage.isComplete(response: Data(raw.utf8), season: 1) == nil)
    }
  }

  /// 部分缺集、全季缺失与特别篇均保持普通订阅，只有确认完整的指定目标默认洗版。
  @Test func scopesMoviesAndSeasons() {
    let rows = Data(
      #"[{"season":1,"episodes":[2],"total_episode":12},{"season":2,"episodes":[],"total_episode":10},{"season":0,"episodes":[1]}]"#
        .utf8)
    for season in [0, 1, 2] {
      #expect(MediaSubscriptionCoverage.isComplete(response: rows, season: season) == false)
    }
    #expect(MediaSubscriptionCoverage.isComplete(response: rows, season: 3) == true)
    #expect(MediaSubscriptionCoverage.isComplete(response: Data("[]".utf8), season: nil) == true)
    #expect(MediaSubscriptionCoverage.isComplete(response: Data("[{}]".utf8), season: nil) == false)
    #expect(
      MediaSubscriptionCoverage.isComplete(response: Data(#"{"data":[]}"#.utf8), season: 1) == true)
  }
}
