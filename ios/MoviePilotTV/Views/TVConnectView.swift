import SwiftUI

/// TV 连接与登录入口页：左侧手机扫码配对（真实局域网临时配对服务），右侧局域网自动发现实例 + 手动输入登录。
struct TVConnectView: View {
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var manualServer = ""
  @State private var manualUsername = ""
  @State private var manualPassword = ""
  @State private var showManualForm = false

  var body: some View {
    ZStack {
      TVAmbientBackground()

      HStack(alignment: .center, spacing: 72) {
        // 左侧：手机扫码配对卡片
        qrPairingCard
          .frame(width: 580)

        // 右侧：局域网发现 + 手动输入入口
        VStack(alignment: .leading, spacing: 32) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
              TVBrandLogoMark(size: 56)
              Text("MoviePilot")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(.white)
            }
            Text("连接服务")
              .font(.system(size: 56, weight: .bold))
              .foregroundStyle(.white)
            Text("扫描左侧二维码或选择局域网发现的实例，即可快速进入家庭影院。")
              .font(.system(size: 23))
              .foregroundStyle(Color.white.opacity(0.72))
              .fixedSize(horizontal: false, vertical: true)
          }

          // 局域网发现列表
          VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
              Text("局域网发现")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
              if session.isScanningLAN {
                ProgressView()
                  .scaleEffect(0.7)
              }
              Spacer()
              Button {
                session.startLANDiscovery()
              } label: {
                Label("重新扫描", systemImage: "arrow.clockwise")
                  .font(.system(size: 18, weight: .medium))
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 10))
            }

            if session.discoveredInstances.isEmpty {
              HStack(spacing: 14) {
                Image(systemName: "network")
                  .foregroundStyle(Color.white.opacity(0.45))
                Text(session.isScanningLAN ? "正在探测局域网内的 MoviePilot 实例…" : "暂未发现广播实例，可扫码或手动输入地址。")
                  .font(.system(size: 20))
                  .foregroundStyle(Color.white.opacity(0.60))
              }
              .padding(24)
              .frame(maxWidth: .infinity, alignment: .leading)
              .tvGlassCard(cornerRadius: 20, opacity: 0.06)
            } else {
              ForEach(session.discoveredInstances.prefix(3)) { item in
                Button {
                  manualServer = item.url
                  showManualForm = true
                } label: {
                  HStack {
                    VStack(alignment: .leading, spacing: 6) {
                      HStack(spacing: 12) {
                        Text(item.name)
                          .font(.system(size: 24, weight: .semibold))
                          .foregroundStyle(.white)
                        if let ms = item.latencyMs {
                          TVBadge(text: "在线 · \(ms) ms", tone: .success)
                        } else {
                          TVBadge(text: "Bonjour", tone: .info)
                        }
                      }
                      Text(item.url)
                        .font(.system(size: 19, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.65))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                      .font(.system(size: 22, weight: .semibold))
                      .foregroundStyle(Color.white.opacity(0.65))
                  }
                  .padding(.horizontal, 26)
                  .padding(.vertical, 20)
                  .tvGlassCard(cornerRadius: 20, opacity: 0.09)
                }
                .buttonStyle(TVFocusCardStyle(cornerRadius: 20, focusScale: 1.03))
              }
            }
          }

          HStack(spacing: 18) {
            Button {
              showManualForm = true
            } label: {
              Label("手动输入地址与账号", systemImage: "keyboard")
            }
            .buttonStyle(TVPillButtonStyle(variant: .primary))

            if !session.accounts.isEmpty {
              Button {
                session.switchToAccount(session.accounts[0])
              } label: {
                Label("返回 \(session.accounts[0].displayName)", systemImage: "person.crop.circle")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass))
            }
          }

          if let err = session.loginError {
            TVBadge(text: err, systemImage: "exclamationmark.triangle.fill", tone: .danger)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 96)
      .padding(.vertical, 52)
    }
    .sheet(isPresented: $showManualForm) {
      manualLoginSheet
    }
    .onAppear {
      session.startLANDiscovery()
      session.startPairingServer()
    }
    .onDisappear {
      session.stopLANDiscovery()
      session.stopPairingServer()
    }
  }

  private var qrPairingCard: some View {
    VStack(spacing: 24) {
      HStack(spacing: 12) {
        Image(systemName: "qrcode.viewfinder")
          .font(.system(size: 28, weight: .semibold))
          .foregroundStyle(prefs.accentColor)
        Text("手机扫码快速配对")
          .font(.system(size: 28, weight: .bold))
          .foregroundStyle(.white)
      }

      ZStack {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
          .fill(Color.white)
        if let qr = session.pairingQRImage {
          Image(uiImage: qr)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .padding(22)
        } else {
          ProgressView()
            .tint(.black)
        }
      }
      .frame(width: 280, height: 280)
      .shadow(color: .black.opacity(0.4), radius: 24, y: 12)

      VStack(spacing: 8) {
        Text(session.pairingCode)
          .font(.system(size: 38, weight: .bold, design: .monospaced))
          .tracking(4)
          .foregroundStyle(.white)
        Text(session.pairingStatusMessage ?? "等待手机扫码…")
          .font(.system(size: 20))
          .foregroundStyle(Color.white.opacity(0.76))
        Text("\(TVFormatters.duration(seconds: session.pairingSecondsLeft)) 后自动刷新配对码")
          .font(.system(size: 16))
          .foregroundStyle(Color.white.opacity(0.48))
          .monospacedDigit()
      }

      Button {
        session.startPairingServer()
      } label: {
        Label("刷新二维码", systemImage: "arrow.triangle.2.circlepath")
          .font(.system(size: 19, weight: .medium))
      }
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 11))
    }
    .padding(36)
    .tvGlassCard(cornerRadius: 34, opacity: 0.10)
  }

  private var manualLoginSheet: some View {
    ZStack {
      TVAmbientBackground()
      VStack(alignment: .leading, spacing: 26) {
        HStack {
          Text("手动连接 MoviePilot")
            .font(.system(size: 40, weight: .bold))
            .foregroundStyle(.white)
          Spacer()
          Button("关闭") { showManualForm = false }
            .buttonStyle(TVPillButtonStyle(variant: .glass))
        }

        VStack(alignment: .leading, spacing: 14) {
          Text("服务地址")
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.75))
          TextField("http://192.168.1.20:3000", text: $manualServer)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.system(size: 24))
          HStack(spacing: 12) {
            Button("https://") {
              if !manualServer.hasPrefix("http") { manualServer = "https://" + manualServer }
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 8))
            Button("http://") {
              if !manualServer.hasPrefix("http") { manualServer = "http://" + manualServer }
            }
            .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 8))
            Toggle("信任自签名 HTTPS 证书", isOn: $prefs.allowSelfSignedTLS)
              .font(.system(size: 19))
              .frame(maxWidth: 360)
          }
        }

        HStack(spacing: 24) {
          VStack(alignment: .leading, spacing: 10) {
            Text("用户名")
              .font(.system(size: 20, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.75))
            TextField("用户名", text: $manualUsername)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.system(size: 24))
          }
          VStack(alignment: .leading, spacing: 10) {
            Text("密码")
              .font(.system(size: 20, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.75))
            SecureField("密码", text: $manualPassword)
              .font(.system(size: 24))
          }
        }

        if let err = session.loginError {
          TVBadge(text: err, systemImage: "exclamationmark.triangle.fill", tone: .danger)
        }

        HStack(spacing: 18) {
          Button {
            Task {
              let ok = await session.login(
                serverURL: manualServer,
                username: manualUsername,
                password: manualPassword
              )
              if ok { showManualForm = false }
            }
          } label: {
            if session.isLoggingIn {
              ProgressView()
                .tint(.black)
            } else {
              Text("连接并登录")
            }
          }
          .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 44, verticalPadding: 16))
          .disabled(session.isLoggingIn)
        }
        .padding(.top, 8)
      }
      .padding(80)
      .frame(maxWidth: 1120)
    }
  }
}
