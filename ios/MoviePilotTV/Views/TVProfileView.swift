import SwiftUI

/// 客厅多成员快速切换页，每位成员保留独立的 Keychain 令牌、继续观看与收藏。
struct TVProfileView: View {
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  private let avatarGradients: [[Color]] = [
    [Color(hex: 0x7C5CE6), Color(hex: 0xA78BFA)],
    [Color(hex: 0x3B82F6), Color(hex: 0x67E8F9)],
    [Color(hex: 0x10B981), Color(hex: 0x6EE7B7)],
    [Color(hex: 0xF59E0B), Color(hex: 0xFCD34D)],
  ]

  var body: some View {
    ZStack {
      TVAmbientBackground()
      VStack(spacing: 48) {
        VStack(spacing: 12) {
          Text("谁正在观看？")
            .font(.system(size: 56, weight: .bold))
            .foregroundStyle(.white)
          Text("切换成员以载入独立的观看进度、收藏与订阅列表")
            .font(.system(size: 24))
            .foregroundStyle(Color.white.opacity(0.65))
        }

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 48) {
            ForEach(Array(session.accounts.enumerated()), id: \.element.id) { idx, account in
              let grad = avatarGradients[idx % avatarGradients.count]
              let isActive = session.activeAccount?.id == account.id
              Button {
                session.switchToAccount(account)
              } label: {
                VStack(spacing: 20) {
                  ZStack {
                    Circle()
                      .fill(LinearGradient(colors: grad, startPoint: .topLeading, endPoint: .bottomTrailing))
                      .frame(width: 210, height: 210)
                    Text(account.initials)
                      .font(.system(size: 76, weight: .bold))
                      .foregroundStyle(.white)
                    if isActive {
                      Circle()
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 5)
                        .frame(width: 224, height: 224)
                    }
                  }
                  VStack(spacing: 6) {
                    Text(account.displayName)
                      .font(.system(size: 30, weight: .semibold))
                      .foregroundStyle(.white)
                    Text(account.serverName)
                      .font(.system(size: 19))
                      .foregroundStyle(Color.white.opacity(0.58))
                  }
                }
                .padding(24)
              }
              .buttonStyle(TVFocusCardStyle(cornerRadius: 32, focusScale: 1.08))
            }

            // 添加新账号 / 服务器
            Button {
              session.beginAddAccount()
            } label: {
              VStack(spacing: 20) {
                Circle()
                  .fill(Color.white.opacity(0.10))
                  .frame(width: 210, height: 210)
                  .overlay {
                    Image(systemName: "plus")
                      .font(.system(size: 64, weight: .light))
                      .foregroundStyle(.white)
                  }
                VStack(spacing: 6) {
                  Text("添加账号")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                  Text("扫码或手动连接")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.white.opacity(0.58))
                }
              }
              .padding(24)
            }
            .buttonStyle(TVFocusCardStyle(cornerRadius: 32, focusScale: 1.08))
          }
          .padding(.horizontal, 60)
          .padding(.vertical, 24)
        }

        if session.isAuthenticated {
          Button("返回影院") {
            session.closeProfileSwitcher()
          }
          .buttonStyle(TVPillButtonStyle(variant: .glass))
        }
      }
      .padding(80)
    }
  }
}
