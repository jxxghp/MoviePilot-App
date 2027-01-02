import MoviePilotCore
import SwiftUI

/// 无边框圆形头像焦点样式（彻底去除矩形外框）：聚焦时圆盘悬浮放大并泛起柔和光学光晕。
private struct TVCircularAvatarStyle: ButtonStyle {
  var isActive: Bool = false

  func makeBody(configuration: Configuration) -> some View {
    Wrapper(configuration: configuration, isActive: isActive)
  }

  private struct Wrapper: View {
    let configuration: Configuration
    let isActive: Bool
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      configuration.label
        .scaleEffect(
          configuration.isPressed
            ? (reduceMotion ? 1.0 : 0.96)
            : (isFocused && !reduceMotion ? 1.12 : 1.0)
        )
        .shadow(
          color: Color.black.opacity(isFocused ? 0.62 : 0.34),
          radius: isFocused ? 36 : 16,
          y: isFocused ? 20 : 8
        )
        .overlay {
          if isFocused {
            Circle()
              .strokeBorder(
                LinearGradient(
                  colors: [Color.white.opacity(0.95), Color.white.opacity(0.35)],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                ),
                lineWidth: 3
              )
              .padding(-10)
          } else if isActive {
            Circle()
              .strokeBorder(Color.white.opacity(0.38), lineWidth: 2)
              .padding(-8)
          }
        }
        .animation(
          reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.26, dampingFraction: 0.80),
          value: isFocused
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
  }
}

/// 客厅多成员快速切换页：纯悬浮圆形头像（无矩形外框），每位成员独立保留 Keychain 令牌与观影状态。
struct TVProfileView: View {
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  private let avatarGradients: [[Color]] = [
    [Color(hex: 0x6E56CF), Color(hex: 0xA78BFA)],
    [Color(hex: 0x2563EB), Color(hex: 0x67E8F9)],
    [Color(hex: 0x059669), Color(hex: 0x6EE7B7)],
    [Color(hex: 0xD97706), Color(hex: 0xFCD34D)],
  ]

  var body: some View {
    ZStack {
      TVAmbientBackground()

      RadialGradient(
        colors: [prefs.accentColor.opacity(0.16), .clear],
        center: UnitPoint(x: 0.5, y: 0.38),
        startRadius: 40,
        endRadius: 680
      )
      .ignoresSafeArea()

      VStack(spacing: 56) {
        VStack(spacing: 12) {
          Text(L10n.text("谁正在观看？"))
            .font(.system(size: 56, weight: .bold))
            .foregroundStyle(.white)
          Text(L10n.text("选择成员以载入独立的观看进度、收藏与订阅列表"))
            .font(.system(size: 23))
            .foregroundStyle(Color.white.opacity(0.58))
        }

        Group {
          if session.accounts.count <= 4 {
            profileAvatarRow
              .padding(.vertical, 40)
          } else {
            ScrollView(.horizontal, showsIndicators: false) {
              profileAvatarRow
                .padding(.horizontal, 80)
                .padding(.vertical, 40)
            }
          }
        }
        .frame(maxWidth: .infinity)

        if session.isAuthenticated {
          Button(L10n.text("返回影院")) {
            session.closeProfileSwitcher()
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 34, verticalPadding: 14))
        }
      }
      .padding(.vertical, 70)
    }
  }

  private var profileAvatarRow: some View {
    HStack(spacing: 68) {
      ForEach(Array(session.accounts.enumerated()), id: \.element.id) { idx, account in
        let grad = avatarGradients[idx % avatarGradients.count]
        let isActive = session.activeAccount?.id == account.id
        ProfileAvatarItem(
          title: account.displayName,
          subtitle: account.serverName,
          isActive: isActive
        ) {
          session.switchToAccount(account)
        } content: {
          ZStack {
            Circle()
              .fill(
                LinearGradient(
                  colors: grad,
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                )
              )
            Circle()
              .fill(
                LinearGradient(
                  colors: [Color.white.opacity(0.24), .clear],
                  startPoint: .topLeading,
                  endPoint: .center
                )
              )
            Text(account.initials)
              .font(.system(size: 76, weight: .bold))
              .foregroundStyle(.white)
          }
        }
      }

      // 添加新账号（Liquid Glass 透明圆盘）
      ProfileAvatarItem(
        title: L10n.text("添加账号"),
        subtitle: L10n.text("扫码或局域网连接"),
        isActive: false
      ) {
        session.beginAddAccount()
      } content: {
        ZStack {
          Circle().fill(.ultraThinMaterial)
          Circle().fill(Color.white.opacity(0.08))
          Circle()
            .strokeBorder(
              LinearGradient(
                colors: [Color.white.opacity(0.32), Color.white.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: 0.75
            )
          Image(systemName: "plus")
            .font(.system(size: 58, weight: .light))
            .foregroundStyle(.white)
        }
      }
    }
  }
}

private struct ProfileAvatarItem<Content: View>: View {
  let title: String
  let subtitle: String
  let isActive: Bool
  let action: () -> Void
  @ViewBuilder let content: () -> Content

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(spacing: 24) {
      Button(action: action) {
        content()
          .frame(width: 214, height: 214)
      }
      .buttonStyle(TVCircularAvatarStyle(isActive: isActive))
      .focused($isFocused)

      VStack(spacing: 6) {
        Text(title)
          .font(.system(size: 28, weight: isFocused ? .bold : .semibold))
          .foregroundStyle(isFocused ? .white : Color.white.opacity(0.82))
        Text(subtitle)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(isFocused ? Color.white.opacity(0.76) : Color.white.opacity(0.46))
      }
      .offset(y: (isFocused && !reduceMotion) ? 10 : 0)
      .animation(
        reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: isFocused
      )
    }
  }
}
