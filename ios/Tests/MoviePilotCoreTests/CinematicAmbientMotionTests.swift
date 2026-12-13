import XCTest

@testable import MoviePilotCore

final class CinematicAmbientMotionTests: XCTestCase {
  private let graphiteDark: [AmbientRGBColor] = [
    AmbientRGBColor(red: 16 / 255, green: 18 / 255, blue: 24 / 255),
    AmbientRGBColor(red: 24 / 255, green: 27 / 255, blue: 36 / 255),
    AmbientRGBColor(red: 21 / 255, green: 24 / 255, blue: 33 / 255),
    AmbientRGBColor(red: 12 / 255, green: 14 / 255, blue: 20 / 255),
  ]

  private let cinematicDark: [AmbientRGBColor] = [
    AmbientRGBColor(red: 0.2314, green: 0.1608, blue: 0.1882),
    AmbientRGBColor(red: 0.3098, green: 0.2157, blue: 0.3098),
    AmbientRGBColor(red: 0.2824, green: 0.2157, blue: 0.3255),
    AmbientRGBColor(red: 0.2471, green: 0.2314, blue: 0.3490),
  ]

  private let graphiteLight: [AmbientRGBColor] = [
    AmbientRGBColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255),
    AmbientRGBColor(red: 237 / 255, green: 240 / 255, blue: 245 / 255),
    AmbientRGBColor(red: 242 / 255, green: 242 / 255, blue: 245 / 255),
    AmbientRGBColor(red: 232 / 255, green: 235 / 255, blue: 242 / 255),
  ]

  private let violetAccent = AmbientRGBColor(red: 158 / 255, green: 122 / 255, blue: 245 / 255)

  func testShouldPauseHonorsEveryGuardrail() {
    XCTAssertFalse(
      CinematicAmbientMotion.shouldPause(
        animateBackground: true,
        reduceMotion: false,
        isForegroundActive: true,
        isDarkPureBlack: false,
        isLowPowerModeEnabled: false
      )
    )
    XCTAssertTrue(
      CinematicAmbientMotion.shouldPause(
        animateBackground: false,
        reduceMotion: false,
        isForegroundActive: true,
        isDarkPureBlack: false,
        isLowPowerModeEnabled: false
      )
    )
    XCTAssertTrue(
      CinematicAmbientMotion.shouldPause(
        animateBackground: true,
        reduceMotion: true,
        isForegroundActive: true,
        isDarkPureBlack: false,
        isLowPowerModeEnabled: false
      )
    )
    XCTAssertTrue(
      CinematicAmbientMotion.shouldPause(
        animateBackground: true,
        reduceMotion: false,
        isForegroundActive: false,
        isDarkPureBlack: false,
        isLowPowerModeEnabled: false
      )
    )
    XCTAssertTrue(
      CinematicAmbientMotion.shouldPause(
        animateBackground: true,
        reduceMotion: false,
        isForegroundActive: true,
        isDarkPureBlack: true,
        isLowPowerModeEnabled: false
      )
    )
    XCTAssertTrue(
      CinematicAmbientMotion.shouldPause(
        animateBackground: true,
        reduceMotion: false,
        isForegroundActive: true,
        isDarkPureBlack: false,
        isLowPowerModeEnabled: true
      )
    )
  }

  func testMeshPointsStayBoundedAndFlowCalmlyOverTime() {
    let p0 = CinematicAmbientMotion.meshPoints(at: 0)
    let p2 = CinematicAmbientMotion.meshPoints(at: 2.0)
    let p6 = CinematicAmbientMotion.meshPoints(at: 6.0)

    XCTAssertEqual(p0.count, 9)
    XCTAssertEqual(p2.count, 9)
    XCTAssertEqual(p6.count, 9)

    // 四角始终锚定于画布边缘，避免网格边缘裂开或折叠。
    for points in [p0, p2, p6] {
      XCTAssertEqual(points[0], AmbientNormalizedPoint(x: 0, y: 0))
      XCTAssertEqual(points[2], AmbientNormalizedPoint(x: 1, y: 0))
      XCTAssertEqual(points[6], AmbientNormalizedPoint(x: 0, y: 1))
      XCTAssertEqual(points[8], AmbientNormalizedPoint(x: 1, y: 1))

      // 四条边中点与中心点始终保持在安全内区间内。
      XCTAssertTrue((0.18...0.82).contains(points[1].x))
      XCTAssertEqual(points[1].y, 0)
      XCTAssertTrue((0.18...0.82).contains(points[3].y))
      XCTAssertEqual(points[3].x, 0)
      XCTAssertTrue((0.18...0.82).contains(points[4].x))
      XCTAssertTrue((0.18...0.82).contains(points[4].y))
      XCTAssertTrue((0.18...0.82).contains(points[5].y))
      XCTAssertEqual(points[5].x, 1)
      XCTAssertTrue((0.18...0.82).contains(points[7].x))
      XCTAssertEqual(points[7].y, 1)
    }

    // 放慢后 2 秒内移动幅度保持柔和克制，但在 6 秒尺度上依然有清晰呼吸流动感。
    let centerTravel2s = hypot(p2[4].x - p0[4].x, p2[4].y - p0[4].y)
    let topEdgeTravel2s = abs(p2[1].x - p0[1].x)
    XCTAssertGreaterThan(centerTravel2s, 0.02)
    XCTAssertLessThan(centerTravel2s, 0.10)
    XCTAssertGreaterThan(topEdgeTravel2s, 0.04)
    XCTAssertLessThan(topEdgeTravel2s, 0.12)

    let centerTravel6s = hypot(p6[4].x - p0[4].x, p6[4].y - p0[4].y)
    let topEdgeTravel6s = abs(p6[1].x - p0[1].x)
    XCTAssertGreaterThan(centerTravel6s, 0.12)
    XCTAssertGreaterThan(topEdgeTravel6s, 0.14)
  }

  func testDarkGraphiteProducesVisibleContrastAndFlowsOverTime() {
    let colorsAt0 = CinematicAmbientMotion.meshColors(
      palette: graphiteDark,
      accent: violetAccent,
      isLight: false,
      phase: 0
    )
    let colorsAt9 = CinematicAmbientMotion.meshColors(
      palette: graphiteDark,
      accent: violetAccent,
      isLight: false,
      phase: 9.0
    )

    XCTAssertEqual(colorsAt0.count, 9)
    XCTAssertEqual(colorsAt9.count, 9)

    // 顶行不应全部塌陷为同一纯色，确保顶部状态栏与标题区后方同样存在柔和渐变层次。
    XCTAssertGreaterThan(colorsAt0[0].maxChannelDistance(to: colorsAt0[2]), 0.08)

    // 整张画布在深色极简石墨下既具备可见光影纵深，又维持暗场可读性上限。
    let maxLuminance = colorsAt0.map(\.luminance).max() ?? 0
    let minLuminance = colorsAt0.map(\.luminance).min() ?? 0
    XCTAssertGreaterThan(maxLuminance - minLuminance, 0.12)
    XCTAssertLessThanOrEqual(maxLuminance, 0.38)

    // 随时间推进，顶点色应发生可感知的平滑漂移。
    let maxShiftOver9s = zip(colorsAt0, colorsAt9).map { $0.maxChannelDistance(to: $1) }.max() ?? 0
    XCTAssertGreaterThan(maxShiftOver9s, 0.07)
  }

  func testCinematicDarkAndLightGraphitePreserveReadabilityAndMotion() {
    let darkColors = CinematicAmbientMotion.meshColors(
      palette: cinematicDark,
      accent: violetAccent,
      isLight: false,
      phase: 4.0
    )
    XCTAssertLessThanOrEqual(darkColors.map(\.luminance).max() ?? 1, 0.40)
    let darkSpread =
      (darkColors.map(\.luminance).max() ?? 0) - (darkColors.map(\.luminance).min() ?? 0)
    XCTAssertGreaterThan(darkSpread, 0.10)

    let lightAt0 = CinematicAmbientMotion.meshColors(
      palette: graphiteLight,
      accent: violetAccent,
      isLight: true,
      phase: 0
    )
    let lightAt9 = CinematicAmbientMotion.meshColors(
      palette: graphiteLight,
      accent: violetAccent,
      isLight: true,
      phase: 9.0
    )
    // 浅色模式须保持高亮度底面确保深色文字对比度，同时仍有清晰的柔彩层次变化。
    XCTAssertGreaterThanOrEqual(lightAt0.map(\.luminance).min() ?? 0, 0.74)
    let lightShift = zip(lightAt0, lightAt9).map { $0.maxChannelDistance(to: $1) }.max() ?? 0
    XCTAssertGreaterThan(lightShift, 0.04)
  }

  func testPhaseClockFreezesInBackgroundAndResumesWithoutJump() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
    var clock = CinematicAmbientPhaseClock(initialPhase: 0, runningSince: t0)

    // 前台运行 12.5 秒后进入后台。
    let tPause = t0.addingTimeInterval(12.5)
    XCTAssertEqual(clock.phase(at: tPause), 12.5, accuracy: 0.0001)
    clock.setRunning(false, at: tPause)
    XCTAssertFalse(clock.isRunning)
    XCTAssertEqual(clock.accumulatedPhase, 12.5, accuracy: 0.0001)

    // 退后台停留 1 小时期间相位严格冻结，不归零也不随墙钟前进。
    let tBackground = tPause.addingTimeInterval(3_600)
    XCTAssertEqual(clock.phase(at: tBackground), 12.5, accuracy: 0.0001)

    // 回到前台的瞬间仍为 12.5 秒，随后从 12.5 秒平滑连续推进。
    clock.setRunning(true, at: tBackground)
    XCTAssertTrue(clock.isRunning)
    XCTAssertEqual(clock.phase(at: tBackground), 12.5, accuracy: 0.0001)
    // 即使首帧回调时间略早于激活时刻也不回退。
    XCTAssertEqual(clock.phase(at: tBackground.addingTimeInterval(-0.02)), 12.5, accuracy: 0.0001)
    XCTAssertEqual(clock.phase(at: tBackground.addingTimeInterval(4.25)), 16.75, accuracy: 0.0001)

    // 重复调用 setRunning(true) 不会重置已累计相位。
    clock.setRunning(true, at: tBackground.addingTimeInterval(2.0))
    XCTAssertEqual(clock.phase(at: tBackground.addingTimeInterval(4.25)), 16.75, accuracy: 0.0001)

    // 二次暂停并再次恢复同样保持连续。
    let tPause2 = tBackground.addingTimeInterval(5.0)
    clock.setRunning(false, at: tPause2)
    XCTAssertEqual(clock.accumulatedPhase, 17.5, accuracy: 0.0001)
    let tResume2 = tPause2.addingTimeInterval(120.0)
    clock.setRunning(true, at: tResume2)
    XCTAssertEqual(clock.phase(at: tResume2.addingTimeInterval(2.5)), 20.0, accuracy: 0.0001)
  }

  func testNonFinitePhaseFallsBackCleanlyWithoutNaN() {
    let points = CinematicAmbientMotion.meshPoints(at: .nan)
    let colors = CinematicAmbientMotion.meshColors(
      palette: cinematicDark,
      accent: violetAccent,
      isLight: false,
      phase: .infinity
    )
    let linear = CinematicAmbientMotion.linearEndpoints(at: -.infinity)

    XCTAssertTrue(points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    XCTAssertTrue(colors.allSatisfy { $0.red.isFinite && $0.green.isFinite && $0.blue.isFinite })
    XCTAssertTrue(linear.start.x.isFinite && linear.end.y.isFinite)
  }
}
