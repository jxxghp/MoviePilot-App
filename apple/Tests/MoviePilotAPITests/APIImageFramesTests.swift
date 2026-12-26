import Foundation
import ImageIO
import Testing

@testable import MoviePilotAPI

/// 使用三端共享的真实图片字节验证动画帧、时长、降采样及传输限制。
struct APIImageFramesTests {
  /// GIF / APNG / WebP 均保留完整字节，支持多帧的系统必须解码出不同颜色。
  @Test(arguments: ["gif", "png", "webp"])
  func decodesAnimatedFrames(_ suffix: String) throws {
    let data = try fixture("two-frames.\(suffix)")
    let source = try #require(APIImageFrames(data: data, maximumPixelSize: 64))
    #expect(source.data == data)
    #expect(source.frameCount == 2)
    #expect(source.loopCount == 0)
    let first = try #require(source.frame(at: 0))
    let second = try #require(source.frame(at: 1))
    #expect(first.width == 64 && first.height == 48)
    #expect(first.dataProvider?.data != second.dataProvider?.data)
    #expect(abs(source.duration(at: 0) - 0.12) < 0.005)
    #expect(abs(source.duration(at: 1) - 0.24) < 0.005)
  }

  /// 静态 PNG 保持单帧，不启动播放；帧边界与损坏内容不会触发解码崩溃。
  @Test func handlesStaticAndInvalidImages() throws {
    let source = try #require(APIImageFrames(data: fixture("static.png"), maximumPixelSize: 64))
    #expect(source.frameCount == 1)
    #expect(source.frame(at: 0) != nil)
    #expect(source.frame(at: -1) == nil)
    #expect(source.frame(at: 1) == nil)
    #expect(APIImageFrames(data: Data(), maximumPixelSize: 64) == nil)
    #expect(APIImageFrames(data: Data("not an image".utf8), maximumPixelSize: 64) == nil)
    #expect(
      APIImageFrames(
        data: Data(repeating: 0, count: APIImage.maximumBytes + 1), maximumPixelSize: 64) == nil)
  }

  /// 动画后续帧也必须降采样，缓存中的原始数据不能绕过像素限制。
  @Test func downsamplesEveryFrame() throws {
    let source = try #require(APIImageFrames(data: fixture("two-frames.gif"), maximumPixelSize: 48))
    for index in 0..<source.frameCount {
      let frame = try #require(source.frame(at: index))
      #expect(frame.width <= 48 && frame.height <= 48)
    }
  }

  /// 从共享夹具目录读取合成素材，不依赖网络或额外图片库。
  private func fixture(_ name: String) throws -> Data {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    return try Data(
      contentsOf: root.appendingPathComponent("shared/fixtures/animated-images/\(name)"))
  }
}
