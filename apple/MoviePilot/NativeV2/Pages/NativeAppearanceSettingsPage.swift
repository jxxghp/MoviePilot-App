import MoviePilotCore
import SwiftUI

/// 原生主题与外观设置页：支持深色/浅色/跟随系统主题切换、预设与自定义三色背景渐变过渡，以及强调前景色与可选自定义文字前景色。
@MainActor
struct NativeAppearanceSettingsPage: View {
  @ObservedObject private var appearance = NativeAppearanceStore.shared
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    ZStack {
      CinematicBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          themeModeSection
          backgroundGradientSection
          foregroundColorSection
          navigationBarSection
          resetSection
        }
        .frame(maxWidth: 760)
        .padding(.horizontal, CinematicStyle.margin)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
      .modifier(NativeSoftTopScrollEdge())
      .accessibilityIdentifier("native-appearance-scroll")
    }
    .navigationTitle(L10n.text("主题与外观"))
    .navigationBarTitleDisplayMode(.inline)
    .nativeTopNavigationBar()
  }

  /// 外观模式分区：深色、浅色与跟随系统，以及深色下的 OLED 纯黑开关。
  private var themeModeSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionHeader(L10n.text("外观主题"))
      HStack(spacing: 10) {
        ForEach(NativeAppearanceMode.allCases) { option in
          let selected = appearance.mode == option
          Button {
            withAnimation(.easeInOut(duration: 0.22)) {
              appearance.mode = option
            }
          } label: {
            CinematicPanel(padding: 12, cornerRadius: 20, style: .subtle) {
              VStack(spacing: 8) {
                Image(systemName: option.symbol)
                  .font(.title3.weight(.semibold))
                  .foregroundStyle(selected ? appearance.accentColor : .primary.opacity(0.74))
                Text(L10n.text(option.title))
                  .font(.subheadline.weight(selected ? .semibold : .medium))
                  .foregroundStyle(.primary)
              }
              .frame(maxWidth: .infinity, minHeight: 56)
            }
            .overlay {
              if selected {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                  .strokeBorder(appearance.accentColor, lineWidth: 1.8)
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(selected ? .isSelected : [])
          .accessibilityIdentifier("native-appearance-mode-\(option.rawValue)")
        }
      }

      if appearance.mode != .light {
        CinematicPanel(padding: 14, cornerRadius: 20, style: .subtle) {
          Toggle(isOn: $appearance.pureBlackDark) {
            VStack(alignment: .leading, spacing: 2) {
              Text(L10n.text("OLED 纯黑模式"))
                .font(.subheadline.weight(.medium))
              Text(L10n.text("深色画布切换纯黑 #000000，极致对比与省电"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
          }
          .tint(appearance.accentColor)
          .accessibilityIdentifier("native-appearance-pure-black")
        }
      }
    }
  }

  /// 背景过渡颜色分区：6 款预设多段渐变；开启 OLED 纯黑模式时提示深色下背景预设暂不生效。
  private var backgroundGradientSection: some View {
    let oledOverridesDarkBackground = appearance.mode != .light && appearance.pureBlackDark
    return VStack(alignment: .leading, spacing: 10) {
      sectionHeader(L10n.text("背景过渡颜色"))
      if oledOverridesDarkBackground {
        HStack(spacing: 8) {
          Image(systemName: "info.circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(NativeTheme.warning)
          Text(
            appearance.mode == .dark
              ? L10n.text("已开启 OLED 纯黑模式，当前深色画布固定纯黑，背景过渡预设暂不生效。")
              : L10n.text("已开启 OLED 纯黑模式，深色外观下背景预设不生效（浅色外观仍正常生效）。")
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(NativeTheme.warning.opacity(colorScheme == .dark ? 0.12 : 0.10))
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NativeTheme.warning.opacity(0.28), lineWidth: 0.6)
            }
        }
        .accessibilityIdentifier("native-appearance-oled-bg-notice")
      }
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3),
        spacing: 10
      ) {
        ForEach(NativeBackgroundPreset.allCases.filter { $0 != .custom }) { preset in
          let selected = appearance.backgroundPreset == preset
          Button {
            withAnimation(.easeInOut(duration: 0.22)) {
              appearance.backgroundPreset = preset
            }
          } label: {
            VStack(spacing: 7) {
              ZStack(alignment: .topTrailing) {
                LinearGradient(
                  stops: previewStops(for: preset),
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                )
                .frame(height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                      selected ? appearance.accentColor : .primary.opacity(0.16),
                      lineWidth: selected ? 2.2 : 0.7)
                }
                if selected {
                  Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(
                      NativeTheme.onAccentForeground(
                        for: appearance.accentColor, colorScheme: colorScheme),
                      appearance.accentColor
                    )
                    .padding(5)
                }
              }
              Text(L10n.text(preset.title))
                .font(.caption.weight(selected ? .semibold : .medium))
                .foregroundStyle(.primary.opacity(selected ? 0.98 : 0.74))
                .lineLimit(1)
            }
          }
          .buttonStyle(.plain)
          .opacity(oledOverridesDarkBackground && colorScheme == .dark ? 0.52 : 1.0)
          .accessibilityAddTraits(selected ? .isSelected : [])
          .accessibilityIdentifier("native-appearance-bg-\(preset.rawValue)")
        }
      }
    }
  }

  /// 前景色分区：预设主题强调色（图标、开关、高亮控件）。
  private var foregroundColorSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionHeader(L10n.text("前景色"))
      CinematicPanel(padding: 14) {
        VStack(alignment: .leading, spacing: 14) {
          Text(L10n.text("强调前景色"))
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary.opacity(0.82))

          HStack(spacing: 4) {
            ForEach(NativeAccentPreset.allCases.filter { $0 != .custom }) { preset in
              let selected = appearance.accentPreset == preset
              let onAccent = NativeTheme.onAccentForeground(
                for: preset.color, colorScheme: colorScheme)
              Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                  appearance.accentPreset = preset
                }
              } label: {
                ZStack {
                  Circle()
                    .fill(preset.color)
                    .frame(width: 34, height: 34)
                  if selected {
                    Circle()
                      .strokeBorder(onAccent, lineWidth: 2.2)
                      .frame(width: 28, height: 28)
                    Image(systemName: "checkmark")
                      .font(.caption2.weight(.bold))
                      .foregroundStyle(onAccent)
                  }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel(L10n.text(preset.title))
              .accessibilityAddTraits(selected ? .isSelected : [])
              .accessibilityIdentifier("native-appearance-accent-\(preset.rawValue)")
            }
            Spacer(minLength: 0)
          }
        }
      }
    }
  }

  /// 底部导航栏行为分区：主页面始终保持展开，二级页面可按需开启滚动自动折叠。
  private var navigationBarSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionHeader(L10n.text("底部导航栏"))
      CinematicPanel(padding: 14, cornerRadius: 20, style: .subtle) {
        Toggle(isOn: $appearance.collapseBottomNavOnSubpageScroll) {
          VStack(alignment: .leading, spacing: 2) {
            Text(L10n.text("二级页面滚动折叠底栏"))
              .font(.subheadline.weight(.medium))
            Text(L10n.text("主页面始终展开；开启后仅二级页面向下浏览时折叠导航栏"))
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
        }
        .tint(appearance.accentColor)
        .accessibilityIdentifier("native-appearance-subpage-collapse-tabbar")
      }
    }
  }

  /// 一键恢复默认外观按钮。
  private var resetSection: some View {
    Button {
      withAnimation(.easeInOut(duration: 0.22)) {
        appearance.resetToDefaults()
      }
    } label: {
      CinematicPanel(padding: 14) {
        HStack {
          Spacer()
          Label(L10n.text("恢复默认外观"), systemImage: "arrow.counterclockwise")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(appearance.accentColor)
          Spacer()
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("native-appearance-reset")
  }

  private func sectionHeader(_ title: String) -> some View {
    Text(title)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(.primary.opacity(0.72))
      .padding(.horizontal, 2)
  }

  private func previewStops(for preset: NativeBackgroundPreset) -> [Gradient.Stop] {
    let colors = colorScheme == .light ? preset.lightStops : preset.darkStops
    return [
      .init(color: colors[0], location: 0),
      .init(color: colors[1], location: 0.33),
      .init(color: colors[2], location: 0.70),
      .init(color: colors[3], location: 1),
    ]
  }
}
