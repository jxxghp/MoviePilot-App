import Foundation
import MoviePilotCore
import Testing

/// 对齐三端下载器速率卡片的缓存、失败和恢复显示。
struct DownloaderReadingTests {
  /// 未读到的数据和真实零速率必须有可见差别。
  @Test func missingAndZero() {
    var reading = DownloaderReading()
    reading.accept(nil)
    #expect(reading.value == nil && reading.status == "更新失败")
    reading.accept(0)
    #expect(reading.value == 0 && reading.status == nil)
  }

  /// 恢复缓存时展示旧值，单向失败不覆盖有效值。
  @Test func independentRecovery() {
    var down = DownloaderReading(cached: 10)
    var up = DownloaderReading(cached: 20)
    #expect(up.status == "数据待更新")
    down.accept(50)
    for invalid in [Double.nan, .infinity, -1] {
      up.accept(invalid)
      #expect(down.value == 50 && down.status == nil)
      #expect(up.value == 20 && up.status == "更新失败")
    }
    up.accept(42)
    #expect(up.value == 42 && up.status == nil)
  }

  /// 真实响应单项类型异常不会导致整个解码失败或把未知值当作零。
  @Test func partialResponse() throws {
    let initial = try JSONDecoder().decode(
      DashboardDownloaderInfo.self,
      from: Data(#"{"download_speed":12,"upload_speed":9,"upload_size":500}"#.utf8))
    let partial = try JSONDecoder().decode(
      DashboardDownloaderInfo.self,
      from: Data(#"{"download_speed":false,"upload_speed":0,"upload_size":-1}"#.utf8))
    #expect(partial.downloadSpeedValue == nil && partial.uploadSpeedValue == 0)
    let latest = DashboardDownloaderInfo(latest: partial, previous: initial)
    #expect(latest.downloadSpeedValue == 12 && latest.uploadSpeedValue == 0)
    #expect(latest.uploadSizeValue == 500 && latest.freeSpaceValue == nil)
  }
}
