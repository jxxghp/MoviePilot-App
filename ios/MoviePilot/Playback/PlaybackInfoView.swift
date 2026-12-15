import MoviePilotCore
import SwiftUI

/// 信息面板预览与播放中浮层共用同一份布局和过滤结果。
struct PlaybackInfoView: View {
  typealias Field = PlaybackInformation.Field
  let info: PlaybackInformation
  let options: PlaybackInfoOptions
  let splash: Bool
  var preview = false
  var dismiss: (() -> Void)?
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  private var unit: CGFloat { options.density * (preview ? 0.62 : 1) }
  private var accent: Color {
    if splash {
      switch options["color"] {
      case "white": return .white
      case "cyan": return .cyan
      case "gold": return Color(red: 0.95, green: 0.77, blue: 0.39)
      default: break
      }
    }
    return appearance.accentColor
  }
  private var placement: Alignment {
    switch options["position"] {
    case "top_start": .topLeading
    case "top_end": .topTrailing
    case "bottom_start": .bottomLeading
    default: .bottomTrailing
    }
  }

  /// 横竖屏按安全区重新排版，开播提示不截获播放手势。
  var body: some View {
    GeometryReader { proxy in
      if splash {
        if options.splashEnabled && !info.badges(options).isEmpty {
          badges.padding(10 * unit).background(
            .black.opacity(0.82), in: RoundedRectangle(cornerRadius: 12)
          )
          .accessibilityIdentifier("playback-splash")
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: placement)
          .padding(.horizontal, preview ? 8 : 16).padding(
            .vertical, preview ? 8 : min(84, proxy.size.height * 0.18))
        }
      } else {
        ZStack {
          if let dismiss {
            Color.black.opacity(0.32).ignoresSafeArea().onTapGesture(perform: dismiss)
          }
          VStack(spacing: 6 * unit) {
            HStack {
              Text("播放信息").font(.system(size: 16 * unit, weight: .bold))
              Spacer()
              if let dismiss {
                Button(action: dismiss) {
                  Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("关闭播放信息").accessibilityIdentifier("playback-info-close")
              }
            }
            badges
            let fields = info.fields(options)
            if fields.isEmpty { Text("暂无可显示的信息").font(.caption).foregroundStyle(.secondary) }
            ScrollView {
              LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 210 * unit), spacing: 18 * unit)],
                alignment: .leading, spacing: 7 * unit
              ) {
                ForEach(PlaybackInfoOptions.sections, id: \.self) { section in
                  let rows = fields.filter { $0.section == section }
                  if !rows.isEmpty {
                    VStack(spacing: 5 * unit) {
                      Divider().overlay(Color.white.opacity(0.2))
                      ForEach(rows, id: \.self) { field in
                        PlaybackInfoRow(
                          field: field, value: info[field] ?? "", options: options, accent: accent,
                          unit: unit)
                      }
                    }
                  }
                }
              }
            }
          }
          .padding(12 * unit).frame(
            width: proxy.size.width * options.width, height: proxy.size.height * 0.86
          )
          .background(
            Color(white: 0.08).opacity(options.opacity), in: RoundedRectangle(cornerRadius: 16)
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
    }.foregroundStyle(.white).environment(\.colorScheme, .dark)
  }

  /// 图形模式使用系统符号，文字模式仅显示实际读取的参数。
  @ViewBuilder private var badges: some View {
    let fields = info.badges(options)
    if !fields.isEmpty {
      HStack(spacing: 5 * unit) {
        ForEach(fields, id: \.self) { field in
          HStack(spacing: 3 * unit) {
            if options["badge"] == "image" {
              Image(
                systemName: field == .hdr
                  ? "sun.max" : field.section == "audio" ? "waveform" : "film")
            }
            Text((info[field] ?? "") + (field == .channels ? " 声道" : ""))
          }.padding(4 * unit).background(accent.opacity(0.2), in: Capsule())
        }
      }.font(.system(size: 12 * unit, weight: .semibold)).foregroundStyle(accent)
        .lineLimit(1).minimumScaleFactor(0.6)
    }
  }
}

/// 对已经展示过且数值确实发生变化的行短暂高亮。
private struct PlaybackInfoRow: View {
  let field: PlaybackInformation.Field
  let value: String
  let options: PlaybackInfoOptions
  let accent: Color
  let unit: CGFloat
  @State private var previous: String?
  @State private var highlight = false

  var body: some View {
    HStack {
      Text(field.rawValue).foregroundStyle(.white.opacity(0.7)).fixedSize()
      Spacer(minLength: 4)
      Text(value).monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(
        highlight ? accent : .white
      )
      .accessibilityIdentifier("playback-info-" + field.section + "-" + field.rawValue)
    }.font(.system(size: 13 * unit))
      .task(id: value) {
        highlight = options.enabled("highlight") && previous != nil && previous != value
        previous = value
        if highlight {
          try? await Task.sleep(for: .milliseconds(Int(options["highlightMs"]) ?? 1000))
          if !Task.isCancelled { highlight = false }
        }
      }
  }
}

/// 播放偏好下的独立页面，所有选项立即生效，预览数据不会传入播放引擎。
struct PlaybackInfoPreferencesPage: View {
  @AppStorage(PlaybackInfoOptions.storageKey) private var stored = ""
  @State private var splash = false
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  private var options: PlaybackInfoOptions { PlaybackInfoOptions(stored) }
  private let sample = PlaybackInformation([
    .resolution: "3840 × 2160", .videoCodec: "HEVC", .fps: "23.98 fps", .depth: "10 bit",
    .hdr: "HDR10", .color: "BT.2020", .audioCodec: "AAC", .channels: "6", .sampleRate: "48 kHz",
    .buffer: "12 秒", .dropped: "0", .chapters: "12", .heat: "正常", .file: "示例影片.mkv",
  ])

  /// 更新单个字段，避免多个控件互相覆盖。
  private func write(_ key: String, _ value: String) {
    var updated = options
    updated[key] = value
    stored = updated.encoded
  }

  /// 使用系统菜单提供互斥选项。
  private func choice(_ title: String, _ key: String, _ labels: [String]) -> some View {
    let values = PlaybackInfoOptions.choices[key] ?? []
    return HStack {
      Text(title)
      Spacer()
      Picker(title, selection: Binding(get: { options[key] }, set: { write(key, $0) })) {
        ForEach(Array(zip(values, labels)), id: \.0) { value, label in Text(label).tag(value) }
      }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("info-" + key)
    }.frame(minHeight: 44)
  }

  /// 关闭依赖项时保留隐藏开关的选择。
  private func flag(_ title: String, _ key: String) -> some View {
    Toggle(
      title, isOn: Binding(get: { options[key] == "on" }, set: { write(key, $0 ? "on" : "off") })
    )
    .frame(minHeight: 44).accessibilityIdentifier("info-" + key)
  }

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Picker("预览", selection: $splash) {
            Text("播放信息").tag(false)
            Text("开播徽章").tag(true)
          }.pickerStyle(.segmented)
          PlaybackInfoView(info: sample, options: options, splash: splash, preview: true)
            .aspectRatio(16 / 9, contentMode: .fit).background(
              .black, in: RoundedRectangle(cornerRadius: 16)
            )
            .accessibilityHidden(true)
          Text("面板外观").font(.subheadline).foregroundStyle(.secondary)
          CinematicPanel {
            VStack {
              choice("面板尺寸", "size", ["标准 84%", "紧凑 60%", "宽敞 90%"])
              choice("字号密度", "density", ["标准", "小", "大"])
              choice("徽章样式", "badge", ["图形标", "文字胶囊", "关闭"])
              choice("背景不透明度", "opacity", ["75%", "0%", "25%", "50%", "100%"])
              choice("自动关闭", "autoHide", ["不自动", "5 秒", "10 秒"])
            }
          }
          Text("显示内容").font(.subheadline).foregroundStyle(.secondary)
          CinematicPanel {
            VStack {
              flag("视频技术详情", "video")
              flag("HDR 深度", "hdr").disabled(!options.enabled("video"))
              flag("音频与声道", "audio")
              flag("实时状态", "realtime")
              flag("蓝光与章节信息", "bluray")
              flag("设备状态", "system")
              flag("文件名", "file")
            }
          }
          Text("开播徽章").font(.subheadline).foregroundStyle(.secondary)
          CinematicPanel {
            VStack {
              flag("启用开播徽章", "splash").disabled(options["badge"] == "off")
              if options.splashEnabled {
                choice("位置", "position", ["右下", "左下", "右上", "左上"])
                choice("颜色", "color", ["跟随主题", "白", "青", "金"])
                choice("停留时长", "seconds", ["4 秒", "3 秒", "6 秒"])
              }
            }
          }
          CinematicPanel {
            VStack {
              flag("在播放器更多菜单显示入口", "menu")
              flag("数值变化高亮", "highlight")
              if options.enabled("highlight") {
                choice("高亮时长", "highlightMs", ["1 秒", "0.5 秒", "2 秒"])
              }
              Button("恢复默认") { stored = "" }.frame(minHeight: 44).accessibilityIdentifier(
                "info-reset")
            }
          }
        }.frame(maxWidth: 740).padding(.horizontal, CinematicStyle.margin).padding(.vertical, 16)
          .frame(maxWidth: .infinity)
      }.modifier(NativeSoftTopScrollEdge())
    }.tint(appearance.accentColor).navigationTitle("播放信息面板").navigationBarTitleDisplayMode(.inline)
  }
}
