import MoviePilotCore
import SwiftUI

/// TV 连接与登录入口页：Liquid Glass 悬浮手机扫码配对面板 + 极简无框局域网自动发现实例列表。
struct TVConnectView: View {
  @EnvironmentObject private var session: TVSessionManager
  @EnvironmentObject private var prefs: TVPreferencesStore

  @State private var manualServer = ""
  @State private var manualUsername = ""
  @State private var manualPassword = ""
  @State private var showManualForm = false
  @FocusState private var manualConnectFocused: Bool

  var body: some View {
    ZStack {
      TVAmbientBackground()

      // 影院氛围柔光
      RadialGradient(
        colors: [prefs.accentColor.opacity(0.18), .clear],
        center: UnitPoint(x: 0.24, y: 0.48),
        startRadius: 40,
        endRadius: 680
      )
      .ignoresSafeArea()

      HStack(alignment: .center, spacing: 84) {
        // 左侧：Apple TV 光学 Liquid Glass 手机扫码配对卡
        qrPairingCard
          .frame(width: 560)

        // 右侧：局域网自动发现 + 手动输入入口
        VStack(alignment: .leading, spacing: 34) {
          VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
              TVBrandLogoMark(size: 46)
              Text("MoviePilot")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.92))
            }
            Text(L10n.text("连接你的家庭影院"))
              .font(.system(size: 54, weight: .bold))
              .foregroundStyle(.white)
            Text(L10n.text("使用手机扫描左侧二维码快速配对，或选择局域网内自动发现的服务实例。"))
              .font(.system(size: 22))
              .foregroundStyle(Color.white.opacity(0.66))
              .lineSpacing(4)
              .fixedSize(horizontal: false, vertical: true)
          }

          // 局域网发现列表
          VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
              Text(L10n.text("局域网发现"))
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.84))
              if session.isScanningLAN {
                ProgressView().scaleEffect(0.75).tint(.white)
              }
              Spacer()
              Button {
                session.startLANDiscovery()
              } label: {
                Label(L10n.text("重新扫描"), systemImage: "arrow.clockwise")
                  .font(.system(size: 17, weight: .semibold))
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 20, verticalPadding: 9))
            }

            if session.discoveredInstances.isEmpty {
              HStack(spacing: 14) {
                Image(systemName: "dot.radiowaves.left.and.right")
                  .font(.system(size: 22))
                  .foregroundStyle(Color.white.opacity(0.42))
                Text(
                  session.isScanningLAN
                    ? L10n.text("正在探测局域网内的 MoviePilot 实例…")
                    : L10n.text("暂未发现局域网广播实例，可使用扫码或手动输入地址。")
                )
                .font(.system(size: 19))
                .foregroundStyle(Color.white.opacity(0.58))
              }
              .padding(24)
              .frame(maxWidth: .infinity, alignment: .leading)
              .tvLiquidGlass(cornerRadius: 22, tintOpacity: 0.05, rimOpacity: 0.16, shadowOpacity: 0.24)
            } else {
              ForEach(session.discoveredInstances.prefix(3)) { item in
                Button {
                  manualServer = item.url
                  showManualForm = true
                } label: {
                  HStack {
                    VStack(alignment: .leading, spacing: 6) {
                      HStack(spacing: 12) {
                        Circle()
                          .fill(Color(hex: 0x75E6A3))
                          .frame(width: 8, height: 8)
                        Text(item.name)
                          .font(.system(size: 23, weight: .semibold))
                        if let ms = item.latencyMs {
                          Text("\(ms) ms")
                            .font(.system(size: 15, weight: .medium, design: .monospaced))
                            .opacity(0.65)
                        }
                      }
                      Text(item.url)
                        .font(.system(size: 18, design: .monospaced))
                        .opacity(0.64)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                      .font(.system(size: 18, weight: .semibold))
                      .opacity(0.50)
                  }
                  .padding(.horizontal, 26)
                  .padding(.vertical, 20)
                }
                .buttonStyle(TVGlassRowButtonStyle(cornerRadius: 22, focusScale: 1.03))
              }
            }
          }

          HStack(spacing: 18) {
            Button {
              showManualForm = true
            } label: {
              Label(L10n.text("手动输入地址与账号"), systemImage: "keyboard")
            }
            .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 32, verticalPadding: 15))
            .focused($manualConnectFocused)

            if !session.accounts.isEmpty {
              Button {
                session.switchToAccount(session.accounts[0])
              } label: {
                Label("\(L10n.text("返回")) \(session.accounts[0].displayName)", systemImage: "person.crop.circle")
              }
              .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 26, verticalPadding: 15))
            }
          }

          if let err = session.loginError {
            TVBadge(text: err, systemImage: "exclamationmark.triangle.fill", tone: .danger)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 100)
      .padding(.vertical, 52)
    }
    .sheet(isPresented: $showManualForm) {
      manualLoginSheet
    }
    .onAppear {
      session.startLANDiscovery()
      session.startPairingServer()
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(80))
        manualConnectFocused = true
      }
    }
    .onDisappear {
      session.stopLANDiscovery()
      session.stopPairingServer()
    }
  }

  private var qrPairingCard: some View {
    VStack(spacing: 24) {
      HStack(spacing: 10) {
        Image(systemName: "qrcode.viewfinder")
          .font(.system(size: 24, weight: .semibold))
          .foregroundStyle(prefs.accentColor)
        Text(L10n.text("手机扫码快速配对"))
          .font(.system(size: 26, weight: .bold))
          .foregroundStyle(.white)
      }

      ZStack {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
          .fill(Color.white)
        if let qr = session.pairingQRImage {
          Image(uiImage: qr)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .padding(20)
        } else {
          ProgressView().tint(.black)
        }
      }
      .frame(width: 276, height: 276)
      .shadow(color: .black.opacity(0.42), radius: 26, y: 12)

      VStack(spacing: 8) {
        Text(session.pairingCode)
          .font(.system(size: 36, weight: .bold, design: .monospaced))
          .tracking(5)
          .foregroundStyle(.white)
        Text(session.pairingStatusMessage ?? L10n.text("等待手机扫码…"))
          .font(.system(size: 19))
          .foregroundStyle(Color.white.opacity(0.74))
        Text("\(TVFormatters.duration(seconds: session.pairingSecondsLeft)) 后自动刷新")
          .font(.system(size: 15))
          .foregroundStyle(Color.white.opacity(0.46))
          .monospacedDigit()
      }

      Button {
        session.startPairingServer()
      } label: {
        Label(L10n.text("刷新二维码"), systemImage: "arrow.triangle.2.circlepath")
          .font(.system(size: 18, weight: .semibold))
      }
      .buttonStyle(TVPillButtonStyle(variant: .glass, horizontalPadding: 24, verticalPadding: 11))
    }
    .padding(40)
    .tvLiquidGlass(cornerRadius: 34, tintOpacity: 0.08, rimOpacity: 0.24, shadowOpacity: 0.42)
  }

  private var manualLoginSheet: some View {
    ZStack {
      TVAmbientBackground()
      VStack(alignment: .leading, spacing: 26) {
        HStack {
          Text(L10n.text("手动连接 MoviePilot"))
            .font(.system(size: 40, weight: .bold))
            .foregroundStyle(.white)
          Spacer()
          Button(L10n.text("关闭")) { showManualForm = false }
            .buttonStyle(TVPillButtonStyle(variant: .glass))
        }

        VStack(alignment: .leading, spacing: 14) {
          Text(L10n.text("服务地址"))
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
            Toggle(L10n.text("信任自签名 HTTPS 证书"), isOn: $prefs.allowSelfSignedTLS)
              .font(.system(size: 19))
              .frame(maxWidth: 360)
          }
        }

        HStack(spacing: 24) {
          VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("用户名"))
              .font(.system(size: 20, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.75))
            TextField(L10n.text("用户名"), text: $manualUsername)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.system(size: 24))
          }
          VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("密码"))
              .font(.system(size: 20, weight: .medium))
              .foregroundStyle(Color.white.opacity(0.75))
            SecureField(L10n.text("密码"), text: $manualPassword)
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
              ProgressView().tint(.black)
            } else {
              Text(L10n.text("连接并登录"))
            }
          }
          .buttonStyle(TVPillButtonStyle(variant: .primary, horizontalPadding: 44, verticalPadding: 16))
          .disabled(session.isLoggingIn)
        }
        .padding(.top, 8)
      }
      .padding(64)
      .tvLiquidGlass(cornerRadius: 34, tintOpacity: 0.08, rimOpacity: 0.24, shadowOpacity: 0.44)
      .frame(maxWidth: 1120)
    }
  }
}
