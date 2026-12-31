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

  /// 开播徽章仅把用户选色作为克制点缀，正文始终维持清晰柔和的影院白灰层次。
  private var splashTint: Color {
    switch options["color"] {
    case "white": return .white.opacity(0.88)
    case "cyan": return Color(red: 0.48, green: 0.87, blue: 0.94)
    case "gold": return Color(red: 0.95, green: 0.80, blue: 0.48)
    default: return accent.opacity(0.9)
    }
  }

  /// 横竖屏按安全区重新排版，开播提示不截获播放手势。
  var body: some View {
    GeometryReader { proxy in
      if splash {
        if options.splashEnabled && !badgeGroups.isEmpty {
          let isTop = placement == .topTrailing || placement == .topLeading
          splashStrip
            .accessibilityIdentifier("playback-splash")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: placement)
            .padding(.horizontal, preview ? 10 : 20)
            // 位于顶栏（safeArea + 10pt，高 44pt）下方并留出 10pt 间距，避免遮挡右上角按钮。
            .padding(.top, preview ? 10 : (isTop ? 64 : 16))
            .padding(.bottom, preview ? 10 : (isTop ? 16 : min(44, proxy.size.height * 0.10)))
        }
      } else {
        ZStack {
          if let dismiss {
            Color.black.opacity(0.32).ignoresSafeArea().onTapGesture(perform: dismiss)
          }
          VStack(spacing: 8 * unit) {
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
          .padding(14 * unit).frame(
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

  /// 单个媒体规格分组：合并同类别信息，避免同类图标重复堆砌。
  private struct BadgeGroup: Identifiable {
    let id: String
    let symbol: String
    let primary: String
    let secondary: String?
    let emphasized: Bool
  }

  /// 将分辨率、视频编码、动态范围和音频声道归类为最多三组紧凑规格。
  private var badgeGroups: [BadgeGroup] {
    let active = Set(info.badges(options))
    guard !active.isEmpty else { return [] }
    var groups: [BadgeGroup] = []

    let resolution =
      active.contains(.resolution) ? info[.resolution].map(Self.compactResolution) : nil
    let videoCodec = active.contains(.videoCodec) ? info[.videoCodec] : nil
    if let primary = resolution ?? videoCodec {
      groups.append(
        BadgeGroup(
          id: "video",
          symbol: "film",
          primary: primary,
          secondary: resolution != nil ? videoCodec : nil,
          emphasized: false
        ))
    }

    if active.contains(.hdr), let hdr = info[.hdr] {
      let isHDR = Self.isHighDynamicRange(hdr)
      groups.append(
        BadgeGroup(
          id: "hdr",
          symbol: isHDR ? "sun.max" : "circle.lefthalf.filled",
          primary: hdr,
          secondary: nil,
          emphasized: isHDR
        ))
    }

    let audioCodec = active.contains(.audioCodec) ? info[.audioCodec] : nil
    let channels = active.contains(.channels) ? info[.channels].map { "\($0) 声道" } : nil
    if let primary = audioCodec ?? channels {
      groups.append(
        BadgeGroup(
          id: "audio",
          symbol: "waveform",
          primary: primary,
          secondary: audioCodec != nil ? channels : nil,
          emphasized: false
        ))
    }

    return groups
  }

  /// 开播轻透毛玻璃胶囊：单层柔和材质 + 细分隔线，融入画面不抢戏。
  private var splashStrip: some View {
    HStack(spacing: 8 * unit) {
      ForEach(Array(badgeGroups.enumerated()), id: \.element.id) { index, group in
        if index > 0 {
          Rectangle()
            .fill(Color.white.opacity(0.18))
            .frame(width: 0.75, height: 10 * unit)
        }
        badgeSegment(group, compact: true)
      }
    }
    .padding(.horizontal, 12 * unit)
    .padding(.vertical, 6 * unit)
    .background {
      Capsule()
        .fill(.ultraThinMaterial)
        .overlay(Capsule().fill(Color.black.opacity(0.26)))
    }
    .overlay {
      Capsule()
        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
    }
    .shadow(color: .black.opacity(0.24), radius: 10, x: 0, y: 3)
    .lineLimit(1)
    .minimumScaleFactor(0.72)
  }

  /// 信息面板顶部规格条，与开播胶囊共享同一分组与排版规范。
  @ViewBuilder private var badges: some View {
    if !badgeGroups.isEmpty {
      HStack(spacing: 8 * unit) {
        ForEach(Array(badgeGroups.enumerated()), id: \.element.id) { index, group in
          if index > 0 {
            Rectangle()
              .fill(Color.white.opacity(0.16))
              .frame(width: 0.75, height: 10 * unit)
          }
          badgeSegment(group, compact: false)
        }
      }
      .padding(.horizontal, 10 * unit)
      .padding(.vertical, 5 * unit)
      .background(Color.white.opacity(0.08), in: Capsule())
      .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
      .lineLimit(1)
      .minimumScaleFactor(0.68)
    }
  }

  /// 单个规格组内容：图形模式每组仅展示一枚克制图标，文字模式纯文本排布。
  private func badgeSegment(_ group: BadgeGroup, compact: Bool) -> some View {
    let iconColor = splash ? splashTint : accent.opacity(0.9)
    let primaryColor: Color =
      group.emphasized
      ? iconColor
      : (splash && options["color"] != "theme" && options["color"] != "white"
        ? iconColor : .white.opacity(0.92))
    return HStack(spacing: 4 * unit) {
      if options["badge"] == "image" {
        Image(systemName: group.symbol)
          .font(.system(size: (compact ? 9.5 : 10) * unit, weight: .medium))
          .foregroundStyle(group.emphasized ? iconColor : Color.white.opacity(0.58))
      }
      Text(group.primary)
        .font(.system(size: (compact ? 11 : 11.5) * unit, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(primaryColor)
      if let secondary = group.secondary, !secondary.isEmpty {
        Text("·")
          .font(.system(size: (compact ? 10 : 10.5) * unit, weight: .regular))
          .foregroundStyle(Color.white.opacity(0.35))
        Text(secondary)
          .font(.system(size: (compact ? 10.5 : 11) * unit, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(Color.white.opacity(0.64))
      }
    }
  }

  /// 将常见标准画幅缩写为影院规格标签，非标准画幅保留原始尺寸。
  private static func compactResolution(_ raw: String) -> String {
    switch raw {
    case "7680 × 4320": "8K"
    case "3840 × 2160", "4096 × 2160": "4K"
    case "2560 × 1440": "1440p"
    case "1920 × 1080": "1080p"
    case "1280 × 720": "720p"
    default: raw
    }
  }

  /// 仅对真实高动态范围标记高光，标准 SDR / BT.1886 保持柔和中性样式。
  private static func isHighDynamicRange(_ raw: String) -> Bool {
    let upper = raw.uppercased()
    return upper.contains("HDR") || upper.contains("HLG") || upper.contains("DOLBY")
      || upper.contains("VISION") || upper.contains("VIVID") || upper.contains("PQ")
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
                choice("位置", "position", ["右上", "左上", "右下", "左下"])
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
