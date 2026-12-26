import Foundation
import XCTest

@testable import MoviePilotCore

/// 校验订阅海报主色调提取算法与横版画窗降级策略的三端一致性。
final class SubscribePosterToneTests: XCTestCase {
  /// 纯蓝像素饱和度应限幅到 55%，并在 16% 明度下产出与 Android/Web 一致的深蓝底板。
  func testPureBlueExtractsClampedToneAndExpectedSrgb() {
    let pixels: [UInt8] = [
      0, 0, 255, 255,
      0, 0, 255, 255,
    ]
    let tone = SubscribePosterToneExtractor.extract(rgbaPixels: pixels, width: 2, height: 1)
    XCTAssertEqual(tone, SubscribePosterTone(hue: 240, saturation: 55))

    let rgb = tone!.srgbComponents()
    XCTAssertEqual(rgb.red, 0.072, accuracy: 0.002)
    XCTAssertEqual(rgb.green, 0.072, accuracy: 0.002)
    XCTAssertEqual(rgb.blue, 0.248, accuracy: 0.002)
  }

  /// 透明像素应被忽略；全透明图像返回 `nil`。
  func testTransparentPixelsAreIgnored() {
    let allTransparent: [UInt8] = [255, 0, 0, 0, 0, 255, 0, 127]
    XCTAssertNil(
      SubscribePosterToneExtractor.extract(rgbaPixels: allTransparent, width: 2, height: 1)
    )

    let mixed: [UInt8] = [255, 0, 0, 64, 0, 255, 0, 255]
    let tone = SubscribePosterToneExtractor.extract(rgbaPixels: mixed, width: 2, height: 1)
    XCTAssertEqual(tone, SubscribePosterTone(hue: 120, saturation: 55))
  }

  /// 缺失或同源 backdrop 判定为竖版海报回退，独立横图不触发氛围模糊。
  func testPosterFallbackDetectionAndReferenceSelection() {
    XCTAssertFalse(
      SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(
        backdrop: "https://image.test/backdrop.jpg",
        poster: "https://image.test/poster.jpg"
      )
    )
    XCTAssertTrue(
      SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(
        backdrop: nil,
        poster: "https://image.test/poster.jpg"
      )
    )
    XCTAssertTrue(
      SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(
        backdrop: " null ",
        poster: "https://image.test/poster.jpg"
      )
    )
    XCTAssertTrue(
      SubscribeCardBackdropSpec.usesPosterFallbackAsBackdrop(
        backdrop: "https://image.test/poster.jpg",
        poster: " https://image.test/poster.jpg "
      )
    )
    XCTAssertEqual(
      SubscribeCardBackdropSpec.preferredBackdropReference(
        backdrop: "none",
        poster: "https://image.test/poster.jpg"
      ),
      "https://image.test/poster.jpg"
    )
    XCTAssertEqual(
      SubscribeCardBackdropSpec.preferredToneReference(
        backdrop: "https://image.test/backdrop.jpg",
        poster: "https://image.test/poster.jpg"
      ),
      "https://image.test/poster.jpg"
    )
  }

  /// 原生行卡横向暗影色标必须单调递减且在最右端保留足够可读性压暗。
  func testRowShadeStopsAreMonotonicAndProtectRightEdge() {
    let stops = SubscribeCardBackdropSpec.rowWindowShadeStops
    XCTAssertFalse(stops.isEmpty)
    for idx in 1..<stops.count {
      XCTAssertGreaterThanOrEqual(stops[idx - 1].opacity, stops[idx].opacity)
      XCTAssertLessThanOrEqual(stops[idx - 1].location, stops[idx].location)
    }
    XCTAssertEqual(stops.last?.location, 1.0)
    XCTAssertGreaterThanOrEqual(stops.last?.opacity ?? 0, 0.20)
  }
}
