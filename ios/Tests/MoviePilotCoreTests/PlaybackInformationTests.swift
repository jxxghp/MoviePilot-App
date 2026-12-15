import MoviePilotCore
import Testing

/// 播放信息字段过滤和本机偏好回读。
struct PlaybackInformationTests {
  /// 全部档位可以重启回读，损坏的单项不影响其他项。
  @Test func preferences() {
    var options = PlaybackInfoOptions(#"{"seconds":"12","position":"top_start","opacity":false}"#)
    #expect(
      options["seconds"] == "4" && options["position"] == "top_start" && options.opacity == 0.75)
    for (key, values) in PlaybackInfoOptions.choices {
      for value in values {
        options[key] = value
        #expect(PlaybackInfoOptions(options.encoded)[key] == value)
      }
      options[key] = "invalid"
      #expect(options[key] == values.first)
    }
    #expect(options == PlaybackInfoOptions())
  }

  /// 关闭视频同时隐藏 HDR，恢复时保持原先选择。全部关闭不显示空卡片。
  @Test func sectionsAndBadges() {
    var options = PlaybackInfoOptions()
    let sample = PlaybackInformation([
      .hdr: "HDR10", .videoCodec: "HEVC", .audioCodec: "AAC", .buffer: "3 s",
    ])
    options["video"] = "off"
    #expect(sample.badges(options) == [.audioCodec])
    options["video"] = "on"
    #expect(sample.badges(options) == [.videoCodec, .hdr, .audioCodec])
    options["badge"] = "off"
    #expect(!options.splashEnabled && sample.badges(options).isEmpty)
    #expect(sample.fields(options).count == 4)
    for key in PlaybackInfoOptions.sections { options[key] = "off" }
    #expect(sample.fields(PlaybackInfoOptions(options.encoded)).isEmpty)
    #expect(PlaybackInformation().badges(PlaybackInfoOptions()).isEmpty)
  }

  /// 不从请求地址提取鉴权参数，缺失画幅时不显示默认分辨率。
  @Test func technicalValues() {
    var info = PlaybackInformation([
      .file: "dir/movie.mkv?variant=1", .language: "https://media.invalid/sample", .color: "\n",
    ])
    #expect(info[.file] == "movie.mkv" && info[.language] == nil && info[.color] == nil)
    info.setResolution(width: 3840, height: 2160)
    #expect(info[.resolution] == "3840 × 2160")
    info.setResolution(width: .infinity, height: 1080)
    #expect(info[.resolution] == nil)
    info.setResolution(width: 1, height: 0)
    #expect(info[.resolution] == nil)
  }
  /// 低码率使用千比特单位，未指定语言与失效采样不可沿用旧值。
  @Test func measurement() {
    var info = PlaybackInformation([.language: " UND "])
    #expect(info[.language] == nil)
    info.measure(.videoRate, 14000, scale: 0.000001, unit: "Mbps")
    #expect(info[.videoRate] == "14 kbps")
    info.measure(.videoRate, 1_800_000, scale: 0.000001, unit: "Mbps")
    #expect(info[.videoRate] == "1.8 Mbps")
    info.measure(.videoRate, .nan, unit: "Mbps")
    #expect(info[.videoRate] == nil)
    info.measure(.sync, -0.1, scale: 1000, unit: "ms", digits: 0, signed: true)
    #expect(info[.sync] == "-100 ms")
  }
}
