import SwiftUI

/// TV 极简偏好设置页：仅保留「播放偏好」「外观主题」「账号与连接」「关于与缓存」4 组，
/// 刻意剔除下载器、PT 站点、工作流、插件和后台管理等复杂设置。
struct TVSettingsView: View {
  enum SettingsGroup: String, CaseIterable, Identifiable {
    case playback = "播放偏好"
    case appearance = "外观主题"
    case account = "账号与连接"
    case about = "关于与缓存"

    var id: String { rawValue }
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
    HStack(alignment: .top, spacing: 54) {
      // 左侧导航菜单
      VStack(alignment: .leading, spacing: 14) {
        Text("偏好设置")
          .font(.system(size: 40, weight: .bold))
          .foregroundStyle(.white)
          .padding(.bottom, 12)

        ForEach(SettingsGroup.allCases) { group in
          Button {
            selectedGroup = group
          } label: {
            HStack(spacing: 16) {
              Image(systemName: group.icon)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 34)
              Text(group.rawValue)
                .font(.system(size: 24, weight: .semibold))
              Spacer()
            }
            .foregroundStyle(selectedGroup == group ? Color(hex: 0x0C0F16) : .white)
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background {
              RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(selectedGroup == group ? Color.white : Color.white.opacity(0.08))
            }
          }
          .buttonStyle(TVFocusCardStyle(cornerRadius: 18, focusScale: 1.03))
        }

        Spacer()
        Text("精简客厅模式 · 复杂管理请使用手机端或 Web 端")
          .font(.system(size: 16))
          .foregroundStyle(Color.white.opacity(0.42))
      }
      .frame(width: 390)

      // 右侧设置面板
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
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
        .padding(.bottom, 80)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 80)
    .padding(.top, 130)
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
      Text("播放与路由偏好")
        .font(.system(size: 28, weight: .bold))
        .foregroundStyle(.white)
      settingToggle(
        title: "媒体服务器直连优先",
        subtitle: "优先通过局域网或外网直连媒体服务器，不可达自动回退后台中转",
        isOn: $prefs.preferServerDirect
      )
      settingToggle(
        title: "STRM 直链播放",
        subtitle: "对无凭据 HTTP(S) STRM 媒体直接发起直链播放",
        isOn: $prefs.preferStrmDirect
      )
      settingToggle(
        title: "自动连播下一集",
        subtitle: "剧集片尾与多段分卷结束时自动衔接播放",
        isOn: $prefs.autoPlayNextEpisode
      )
      settingToggle(
        title: "优先简体中文字幕",
        subtitle: "起播自动匹配中文内封或外挂字幕",
        isOn: $prefs.preferChineseSubtitle
      )
      settingToggle(
        title: "默认开启弹幕",
        subtitle: "仅在后端已启用弹幕代理服务时生效",
        isOn: $prefs.danmakuEnabled
      )
      settingToggle(
        title: "高码率大缓冲策略",
        subtitle: "为 4K 原盘/REMUX 流提供更长预读窗口",
        isOn: $prefs.useLargeBuffer
      )
      settingToggle(
        title: "信任局域网自签名 HTTPS",
        subtitle: "适用于 NAS 或内网反向代理自签证书环境",
        isOn: $prefs.allowSelfSignedTLS
      )
    }
  }

  private var appearanceSection: some View {
    VStack(alignment: .leading, spacing: 26) {
      Text("背景色板（shared/design-tokens/palette.json 同源）")
        .font(.system(size: 24, weight: .semibold))
        .foregroundStyle(Color.white.opacity(0.85))
      HStack(spacing: 18) {
        ForEach(TVBackgroundPreset.allCases) { preset in
          Button {
            prefs.backgroundPreset = preset
            showToast("背景已切换为「\(preset.title)」")
          } label: {
            VStack(spacing: 12) {
              Circle()
                .fill(preset.swatch)
                .frame(width: 68, height: 68)
                .overlay {
                  Circle().strokeBorder(
                    prefs.backgroundPreset == preset ? .white : .white.opacity(0.25),
                    lineWidth: prefs.backgroundPreset == preset ? 3.5 : 1
                  )
                }
              Text(preset.title)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .tvGlassCard(cornerRadius: 20, opacity: prefs.backgroundPreset == preset ? 0.16 : 0.07)
          }
          .buttonStyle(TVFocusCardStyle(cornerRadius: 20, focusScale: 1.05))
        }
      }

      Text("强调色")
        .font(.system(size: 24, weight: .semibold))
        .foregroundStyle(Color.white.opacity(0.85))
        .padding(.top, 8)
      HStack(spacing: 18) {
        ForEach(TVAccentPreset.allCases) { accent in
          Button {
            prefs.accentPreset = accent
            showToast("强调色已切换为「\(accent.title)」")
          } label: {
            VStack(spacing: 12) {
              Circle()
                .fill(accent.color)
                .frame(width: 56, height: 56)
                .overlay {
                  if prefs.accentPreset == accent {
                    Image(systemName: "checkmark")
                      .font(.system(size: 22, weight: .bold))
                      .foregroundStyle(.white)
                  }
                }
              Text(accent.title)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .tvGlassCard(cornerRadius: 20, opacity: prefs.accentPreset == accent ? 0.16 : 0.07)
          }
          .buttonStyle(TVFocusCardStyle(cornerRadius: 20, focusScale: 1.05))
        }
      }
    }
  }

  private var accountSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      if let account = session.activeAccount {
        VStack(alignment: .leading, spacing: 10) {
          Text("当前连接实例")
            .font(.system(size: 19))
            .foregroundStyle(Color.white.opacity(0.55))
          Text(account.serverURL)
            .font(.system(size: 28, weight: .bold, design: .monospaced))
            .foregroundStyle(.white)
          HStack(spacing: 12) {
            TVBadge(text: "登录用户：\(account.displayName)", tone: .info)
            TVBadge(text: "Keychain 安全存储", tone: .success)
          }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tvGlassCard(cornerRadius: 22, opacity: 0.09)
      }

      Button {
        session.openProfileSwitcher()
      } label: {
        Label("切换家庭成员", systemImage: "person.2.fill")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 28, verticalPadding: 18))

      Button {
        session.beginAddAccount()
      } label: {
        Label("扫码配对新实例", systemImage: "qrcode")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 28, verticalPadding: 18))

      Button {
        session.signOutCurrent()
      } label: {
        Label("退出当前账号", systemImage: "rectangle.portrait.and.arrow.right")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(TVPillButtonStyle(variant: .destructive, horizontalPadding: 28, verticalPadding: 18))
    }
  }

  private var aboutSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.6"
      VStack(alignment: .leading, spacing: 14) {
        infoRow("应用名称", "MoviePilot for Apple TV")
        infoRow("版本号", version)
        infoRow("播放内核", "AetherEngine (tvOS Native)")
        infoRow("共享核心", "MoviePilotCore / API / Session")
        infoRow("字幕与弹幕", "ASS/PGS/SRT + 统一轨道防碰撞弹幕")
      }
      .padding(28)
      .frame(maxWidth: .infinity, alignment: .leading)
      .tvGlassCard(cornerRadius: 22, opacity: 0.09)

      Button {
        TVImageCache.shared.removeAll()
        showToast("已清理本地海报与封面缓存")
      } label: {
        Label("清理本地图片缓存", systemImage: "trash")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 28, verticalPadding: 18))
    }
  }

  private func settingToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
    Button {
      isOn.wrappedValue.toggle()
    } label: {
      HStack {
        VStack(alignment: .leading, spacing: 6) {
          Text(title)
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(.white)
          Text(subtitle)
            .font(.system(size: 18))
            .foregroundStyle(Color.white.opacity(0.62))
        }
        Spacer()
        TVBadge(
          text: isOn.wrappedValue ? "已开启" : "已关闭",
          tone: isOn.wrappedValue ? .success : .neutral
        )
      }
      .padding(.horizontal, 26)
      .padding(.vertical, 20)
      .tvGlassCard(cornerRadius: 20, opacity: 0.08)
    }
    .buttonStyle(TVFocusCardStyle(cornerRadius: 20, focusScale: 1.02))
  }

  private func infoRow(_ key: String, _ value: String) -> some View {
    HStack {
      Text(key)
        .font(.system(size: 21))
        .foregroundStyle(Color.white.opacity(0.60))
      Spacer()
      Text(value)
        .font(.system(size: 21, weight: .semibold))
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
