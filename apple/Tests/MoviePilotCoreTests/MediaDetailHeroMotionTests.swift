import XCTest

@testable import MoviePilotCore

final class MediaDetailHeroMotionTests: XCTestCase {
  func testScrollUpScaleAtRestAndPullDownStaysIdentity() {
    XCTAssertEqual(
      MediaDetailHeroMotion.scrollUpScale(scrollOffset: 0, heroHeight: 500, reduceMotion: false),
      1.0,
      accuracy: 0.0001
    )
    XCTAssertEqual(
      MediaDetailHeroMotion.scrollUpScale(scrollOffset: 64, heroHeight: 500, reduceMotion: false),
      1.0,
      accuracy: 0.0001
    )
  }

  func testScrollUpScaleIncreasesSmoothlyAndClampsToMaxDelta() {
    let early = MediaDetailHeroMotion.scrollUpScale(
      scrollOffset: -60, heroHeight: 500, reduceMotion: false)
    let mid = MediaDetailHeroMotion.scrollUpScale(
      scrollOffset: -170, heroHeight: 500, reduceMotion: false)
    let deep = MediaDetailHeroMotion.scrollUpScale(
      scrollOffset: -600, heroHeight: 500, reduceMotion: false)

    XCTAssertGreaterThan(early, 1.01)
    XCTAssertGreaterThan(mid, early)
    XCTAssertEqual(deep, 1.0 + MediaDetailHeroMotion.maxScrollUpScaleDelta, accuracy: 0.0001)
  }

  func testScrollUpScaleRespectsReduceMotionAndInvalidInputs() {
    XCTAssertEqual(
      MediaDetailHeroMotion.scrollUpScale(scrollOffset: -200, heroHeight: 500, reduceMotion: true),
      1.0,
      accuracy: 0.0001
    )
    XCTAssertEqual(
      MediaDetailHeroMotion.scrollUpScale(scrollOffset: -200, heroHeight: 0, reduceMotion: false),
      1.0,
      accuracy: 0.0001
    )
    XCTAssertEqual(
      MediaDetailHeroMotion.scrollUpScale(
        scrollOffset: -.infinity, heroHeight: 500, reduceMotion: false),
      1.0,
      accuracy: 0.0001
    )
  }
}
