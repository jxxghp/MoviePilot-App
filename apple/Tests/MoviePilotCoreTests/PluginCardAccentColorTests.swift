import XCTest

@testable import MoviePilotCore

final class PluginCardAccentColorTests: XCTestCase {
  func testSelectVibrantSwatchSkipsNearWhiteNearBlackAndNeutralGray() {
    let palette = [
      PluginCardAccentRGB(r: 252, g: 252, b: 252),  // 近白圆底
      PluginCardAccentRGB(r: 12, g: 12, b: 14),  // 近黑底
      PluginCardAccentRGB(r: 132, g: 135, b: 138),  // 中性灰描边
      PluginCardAccentRGB(r: 40, g: 169, b: 225),  // 品牌蓝
    ]
    let selected = PluginCardAccentColor.selectVibrantSwatch(from: palette)
    XCTAssertEqual(selected, PluginCardAccentRGB(r: 40, g: 169, b: 225))
  }

  func testSelectVibrantSwatchReturnsNilForPurelyNeutralPalette() {
    let palette = [
      PluginCardAccentRGB(r: 245, g: 245, b: 245),
      PluginCardAccentRGB(r: 128, g: 128, b: 128),
      PluginCardAccentRGB(r: 10, g: 10, b: 10),
    ]
    XCTAssertNil(PluginCardAccentColor.selectVibrantSwatch(from: palette))
  }

  func testNormalizeClampsExtremeLightnessAndPreservesNeutrality() {
    // 极暗纯蓝应被提亮至可读亮度下限以上，同时保留蓝色主色相
    let darkBlue = PluginCardAccentColor.normalize(PluginCardAccentRGB(r: 12, g: 24, b: 96))
    XCTAssertGreaterThan(Int(darkBlue.b), Int(darkBlue.r))
    XCTAssertGreaterThan(Int(darkBlue.b), 120)

    // 极亮黄应被压暗至可读亮度上限以内
    let brightYellow = PluginCardAccentColor.normalize(PluginCardAccentRGB(r: 255, g: 255, b: 80))
    XCTAssertLessThan(Int(brightYellow.g), 220)

    // 纯中性灰归一化后仍保持三通道近似相等
    let gray = PluginCardAccentColor.normalize(PluginCardAccentRGB(r: 250, g: 250, b: 250))
    XCTAssertLessThanOrEqual(abs(Int(gray.r) - Int(gray.g)), 1)
    XCTAssertLessThanOrEqual(abs(Int(gray.g) - Int(gray.b)), 1)
    XCTAssertGreaterThanOrEqual(Int(gray.r), 160)
    XCTAssertLessThanOrEqual(Int(gray.r), 190)
  }

  func testExtractDominantAccentPrefersBrandMarkOverWhiteBackgroundAndIgnoresTransparentPixels() {
    let width = 8
    let height = 8
    var pixels = [UInt8](repeating: 0, count: width * height * 4)

    for y in 0..<height {
      for x in 0..<width {
        let idx = (y * width + x) * 4
        if y == 0 {
          // 顶部透明边距应被忽略
          pixels[idx] = 0
          pixels[idx + 1] = 255
          pixels[idx + 2] = 0
          pixels[idx + 3] = 0
        } else if x >= 2 && x <= 5 && y >= 3 && y <= 5 {
          // 中心品牌红图形（约占 12 像素）
          pixels[idx] = 229
          pixels[idx + 1] = 57
          pixels[idx + 2] = 53
          pixels[idx + 3] = 255
        } else {
          // 其余近白圆底背景（约占 44 像素）
          pixels[idx] = 250
          pixels[idx + 1] = 250
          pixels[idx + 2] = 250
          pixels[idx + 3] = 255
        }
      }
    }

    let extracted = PluginCardAccentColor.extractDominantAccent(
      rgbaPixels: pixels,
      width: width,
      height: height
    )
    XCTAssertNotNil(extracted)
    if let extracted {
      XCTAssertGreaterThan(Int(extracted.r), Int(extracted.g) + 50)
      XCTAssertGreaterThan(Int(extracted.r), Int(extracted.b) + 50)
    }
  }

  func testExtractDominantAccentReturnsNilForFullyTransparentImage() {
    let pixels = [UInt8](repeating: 0, count: 4 * 4 * 4)
    XCTAssertNil(
      PluginCardAccentColor.extractDominantAccent(rgbaPixels: pixels, width: 4, height: 4)
    )
  }

  func testNormalizeHexHandlesValidAndInvalidInputs() {
    XCTAssertNotNil(PluginCardAccentColor.normalizeHex("#28A9E1"))
    XCTAssertNotNil(PluginCardAccentColor.normalizeHex("28a9e1"))
    XCTAssertNil(PluginCardAccentColor.normalizeHex("#123"))
    XCTAssertNil(PluginCardAccentColor.normalizeHex(nil))
  }
}
