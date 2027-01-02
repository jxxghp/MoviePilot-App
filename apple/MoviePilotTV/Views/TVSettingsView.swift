import MoviePilotCore
import SwiftUI

/// TV 极简偏好设置页：Liquid Glass 分栏视图，保留「播放偏好」「外观主题」「账号与连接」「关于与缓存」4 组。
struct TVSettingsView: View {
  @AppStorage("nativeV2.playback.preferCompatibleSDR") private var preferCompatibleSDR = false
  @AppStorage("nativeV2.playback.dualLayer") private var dualLayer = false
  @AppStorage("nativeV2.playback.objectAudio") private var objectAudio = false

  /// 侧边栏可切换的设置分组。
  enum SettingsGroup: String, CaseIterable, Identifiable {
    case playback = "播放偏好"
    case appearance = "外观主题"
    case account = "账号与连接"
    case about = "关于与缓存"

    var id: String { rawValue }
    /// 本地化分组标题。
    var localizedTitle: String { L10n.text(rawValue) }
    var icon: String {
      switch self {
      case .playback: "play.fill"
      case .appearance: "paintpalette.fill"
      case .account: "person.crop.circle.fill"
      case .about: "info.circle.fill"
      }
    }
  }

  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var selectedGroup: SettingsGroup = .playback
  @State private var toastMessage: String?

  var body: some View {
    ZStack {
      TVAmbientBackground()

      HStack(alignment: .top, spacing: 56) {
        // 左侧一体化 Liquid Glass 导航面板
        VStack(alignment: .leading, spacing: 12) {
          Text(L10n.text("偏好设置"))
            .font(.system(size: 36, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

          ForEach(SettingsGroup.allCases) { group in
            Button {
              selectedGroup = group
            } label: {
              HStack(spacing: 16) {
                Image(systemName: group.icon)
                  .font(.system(size: 20, weight: .semibold))
                  .frame(width: 28)
                Text(group.localizedTitle)
                  .font(.system(size: 22, weight: .semibold))
                Spacer()
              }
              .padding(.horizontal, 22)
              .padding(.vertical, 17)
            }
            .buttonStyle(
              TVGlassRowButtonStyle(
                cornerRadius: 18,
                isSelected: selectedGroup == group,
                focusScale: 1.03
              )
            )
          }

          Spacer()

          Text(L10n.text("客厅精简模式 · 复杂管理请使用手机端或 Web 端"))
            .font(.system(size: 16))
            .foregroundStyle(Color.white.opacity(0.68))
            .padding(.horizontal, 12)
        }
        .padding(24)
        .frame(width: 400)
        .tvLiquidGlass(cornerRadius: 30, tintOpacity: 0.06, rimOpacity: 0.20, shadowOpacity: 0.30)

        // 右侧无边框设置内容区
        ScrollView(.vertical, showsIndicators: false) {
          VStack(alignment: .leading, spacing: 16) {
            switch selectedGroup {
            case .playback:
              playbackSection
            case .appearance:
              appearanceSection
            case .account:
              accountSection
            case .about:
              aboutSection
            }
          }
          .padding(.horizontal, 28)
          .padding(.top, 14)
          .padding(.bottom, 96)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 84)
      .padding(.top, 134)
      .padding(.bottom, 40)
    }
    .overlay(alignment: .bottom) {
      if let toastMessage {
        TVToastBanner(message: toastMessage)
          .padding(.bottom, 48)
          .transition(.opacity)
      }
    }
  }

  private var playbackSection: some View {
    Group {
      Text(L10n.text("播放与路由偏好"))
        .font(.system(size: 26, weight: .bold))
        .foregroundStyle(Color.white.opacity(0.94))
        .padding(.bottom, 6)

      settingToggle(
        title: L10n.text("媒体服务器直连优先"),
        subtitle: L10n.text("优先通过局域网或外网直连媒体服务器，不可达自动回退后台中转"),
        isOn: $prefs.preferServerDirect
      )
      settingToggle(
        title: L10n.text("STRM 直链播放"),
        subtitle: L10n.text("对无凭据 HTTP(S) STRM 媒体直接发起直链播放"),
        isOn: $prefs.preferStrmDirect
      )
      settingToggle(
        title: L10n.text("自动连播下一集"),
        subtitle: L10n.text("剧集片尾与多段分卷结束时自动衔接播放"),
        isOn: $prefs.autoPlayNextEpisode
      )
      settingToggle(
        title: L10n.text("优先简体中文字幕"),
        subtitle: L10n.text("起播自动匹配中文内封或外挂字幕"),
        isOn: $prefs.preferChineseSubtitle
      )
      settingToggle(
        title: L10n.text("默认开启弹幕"),
        subtitle: L10n.text("仅在后端已启用弹幕代理服务时生效"),
        isOn: $prefs.danmakuEnabled
      )
      settingToggle(
        title: L10n.text("高码率大缓冲策略"),
        subtitle: L10n.text("为 4K 原盘 / REMUX 流提供更长预读窗口"),
        isOn: $prefs.useLargeBuffer
      )
      settingToggle(
        title: L10n.text("信任局域网自签名 HTTPS"),
        subtitle: L10n.text("适用于 NAS 或内网反向代理自签证书环境"),
        isOn: $prefs.allowSelfSignedTLS
      )
      settingToggle(
        title: L10n.text("优先兼容版本"),
        subtitle: L10n.text("有多个版本时优先 1080p 及以下 SDR，手动选版优先"),
        isOn: $preferCompatibleSDR
      )
      #if !AETHER_ENGINE_LEGACY
        settingToggle(
          title: L10n.text("杜比视界双层合成"),
          subtitle: L10n.text("尝试增强层重建，解码负载较高，下次播放生效"),
          isOn: $dualLayer
        )
        settingToggle(
          title: L10n.text("对象音频渲染"),
          subtitle: L10n.text("尝试将支持的对象音轨渲染为多声道，实际输出取决于音频设备"),
          isOn: $objectAudio
        )
      #endif
      settingToggle(
        title: L10n.text("强制软件解码"),
        subtitle: L10n.text("硬解异常（如 10-bit H.264 / VC-1 / 黑屏无画）时强制走软件解码兜底"),
        isOn: $prefs.forceSoftwareDecoding
      )
    }
  }

  private var appearanceSection: some View {
    VStack(alignment: .leading, spacing: 26) {
      Text(L10n.text("影院背景氛围"))
        .font(.system(size: 26, weight: .bold))
        .foregroundStyle(Color.white.opacity(0.94))

      HStack(spacing: 18) {
        ForEach(TVBackgroundPreset.allCases) { preset in
          let selected = prefs.backgroundPreset == preset
          Button {
            prefs.backgroundPreset = preset
            showToast("背景已切换为「\(preset.title)」")
          } label: {
            VStack(spacing: 14) {
              Circle()
                .fill(preset.swatch)
                .frame(width: 64, height: 64)
                .overlay {
                  if selected {
                    Image(systemName: "checkmark")
                      .font(.system(size: 22, weight: .bold))
                      .foregroundStyle(.white)
                  } else {
                    Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                  }
                }
              Text(preset.title)
                .font(.system(size: 18, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
          }
          .buttonStyle(
            TVGlassRowButtonStyle(cornerRadius: 22, isSelected: selected, focusScale: 1.05)
          )
        }
      }

      Text(L10n.text("强调色"))
        .font(.system(size: 26, weight: .bold))
        .foregroundStyle(Color.white.opacity(0.94))
        .padding(.top, 10)

      HStack(spacing: 18) {
        ForEach(TVAccentPreset.allCases) { accent in
          let selected = prefs.accentPreset == accent
          Button {
            prefs.accentPreset = accent
            showToast("强调色已切换为「\(accent.title)」")
          } label: {
            VStack(spacing: 14) {
              Circle()
                .fill(accent.color)
                .frame(width: 54, height: 54)
                .overlay {
                  if selected {
                    Image(systemName: "checkmark")
                      .font(.system(size: 20, weight: .bold))
                      .foregroundStyle(.white)
                  }
                }
              Text(accent.title)
                .font(.system(size: 18, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
          }
          .buttonStyle(
            TVGlassRowButtonStyle(cornerRadius: 22, isSelected: selected, focusScale: 1.05)
          )
        }
      }
    }
  }

  private var accountSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      if let account = session.activeAccount {
        VStack(alignment: .leading, spacing: 12) {
          Text(L10n.text("当前连接实例"))
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.68))
          Text(account.serverURL)
            .font(.system(size: 28, weight: .bold, design: .monospaced))
            .foregroundStyle(.white)
          HStack(spacing: 14) {
            HStack(spacing: 6) {
              Circle().fill(Color(hex: 0x75E6A3)).frame(width: 8, height: 8)
              Text("\(L10n.text("用户"))：\(account.displayName)")
            }
            Text("·").foregroundStyle(Color.white.opacity(0.32))
            Text(L10n.text("Keychain 安全存储"))
          }
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(Color.white.opacity(0.72))
        }
        .padding(30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tvLiquidGlass(cornerRadius: 24, tintOpacity: 0.08, rimOpacity: 0.22, shadowOpacity: 0.26)
      }

      actionRow(title: L10n.text("切换家庭成员"), icon: "person.2.fill") {
        session.openProfileSwitcher()
      }

      actionRow(title: L10n.text("扫码配对新实例"), icon: "qrcode") {
        session.beginAddAccount()
      }

      Button {
        session.signOutCurrent()
      } label: {
        HStack(spacing: 14) {
          Image(systemName: "rectangle.portrait.and.arrow.right")
            .font(.system(size: 20, weight: .semibold))
          Text(L10n.text("退出当前账号"))
            .font(.system(size: 22, weight: .semibold))
          Spacer()
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
      }
      .buttonStyle(
        TVPillButtonStyle(variant: .destructive, horizontalPadding: 0, verticalPadding: 0))
    }
  }

  private var aboutSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.6"
      VStack(alignment: .leading, spacing: 18) {
        infoRow(L10n.text("应用名称"), "MoviePilot for Apple TV")
        Divider().overlay(Color.white.opacity(0.08))
        infoRow(L10n.text("版本号"), version)
        Divider().overlay(Color.white.opacity(0.08))
        infoRow(L10n.text("播放内核"), "AetherEngine (tvOS Native)")
        Divider().overlay(Color.white.opacity(0.08))
        infoRow(L10n.text("共享核心"), "MoviePilotCore / API / Session")
        Divider().overlay(Color.white.opacity(0.08))
        infoRow(L10n.text("字幕与弹幕"), L10n.text("ASS / PGS / SRT + 统一轨道防碰撞弹幕"))
      }
      .padding(30)
      .frame(maxWidth: .infinity, alignment: .leading)
      .tvLiquidGlass(cornerRadius: 24, tintOpacity: 0.07, rimOpacity: 0.20, shadowOpacity: 0.26)

      actionRow(title: L10n.text("清理本地图片缓存"), icon: "trash") {
        TVImageCache.shared.removeAll()
        showToast(L10n.text("已清理本地海报与封面缓存"))
      }
    }
  }

  private func actionRow(title: String, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 14) {
        Image(systemName: icon)
          .font(.system(size: 20, weight: .semibold))
          .frame(width: 28)
        Text(title)
          .font(.system(size: 22, weight: .semibold))
        Spacer()
        Image(systemName: "chevron.right")
          .font(.system(size: 16, weight: .semibold))
          .opacity(0.45)
      }
      .padding(.horizontal, 26)
      .padding(.vertical, 20)
    }
    .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 20, focusScale: 1.02))
  }

  private func settingToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
    Button {
      withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
        isOn.wrappedValue.toggle()
      }
    } label: {
      HStack(spacing: 24) {
        VStack(alignment: .leading, spacing: 6) {
          Text(title)
            .font(.system(size: 22, weight: .semibold))
          Text(subtitle)
            .font(.system(size: 17))
            .opacity(0.72)
        }
        Spacer()
        HStack(spacing: 14) {
          Text(isOn.wrappedValue ? L10n.text("已开启") : L10n.text("已关闭"))
            .font(.system(size: 17, weight: .semibold))
            .opacity(isOn.wrappedValue ? 0.96 : 0.68)

          ZStack(alignment: isOn.wrappedValue ? .trailing : .leading) {
            Capsule()
              .fill(isOn.wrappedValue ? Color(hex: 0x35C76E) : Color.gray.opacity(0.45))
              .frame(width: 58, height: 32)
              .overlay {
                Capsule()
                  .strokeBorder(
                    Color.white.opacity(isOn.wrappedValue ? 0.35 : 0.22),
                    lineWidth: 1
                  )
              }
            Circle()
              .fill(Color.white)
              .frame(width: 24, height: 24)
              .shadow(color: Color.black.opacity(0.28), radius: 4, y: 2)
              .padding(4)
          }
          .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isOn.wrappedValue)
        }
      }
      .padding(.horizontal, 26)
      .padding(.vertical, 20)
    }
    .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 20, focusScale: 1.02))
  }

  private func infoRow(_ key: String, _ value: String) -> some View {
    HStack {
      Text(key)
        .font(.system(size: 20))
        .foregroundStyle(Color.white.opacity(0.70))
      Spacer()
      Text(value)
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(.white)
    }
  }

  private func showToast(_ text: String) {
    withAnimation { toastMessage = text }
    Task {
      try? await Task.sleep(for: .seconds(1.8))
      withAnimation {
        if toastMessage == text { toastMessage = nil }
      }
    }
  }
}
